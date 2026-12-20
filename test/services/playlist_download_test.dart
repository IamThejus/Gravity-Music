import 'dart:io';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:saragama/controllers/playlist_download_controller.dart';
import 'package:saragama/models/hm_streaming_data.dart';
import 'package:saragama/services/download_source.dart';
import 'package:saragama/services/library_service.dart';
import 'package:saragama/services/playlist_download_service.dart';
import 'package:saragama/services/stream_service.dart';
import 'package:saragama/services/track_rematch_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  final saved = <String>{};
  final tried = <String>[];

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('gm_pd');
    Hive.init(dir.path);
    await Hive.openBox('DownloadsBox');
    await Hive.openBox('LibraryBox');
    saved.clear();
    tried.clear();
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  PlaylistDownloadController controller(bool Function(String id) works,
          {String error = 'Network error'}) =>
      PlaylistDownloadController(
        isReady: saved.contains,
        fetch: (track) async {
          final id = track.videoId;
          tried.add(id);
          if (!works(id)) throw Exception(error);
          saved.add(id);
          return id;
        },
      );

  LibraryTrack song(String id) => LibraryTrack(
      videoId: id, title: 'Song', artist: 'A', thumbnail: '', duration: '');

  LocalPlaylist playlist(int songs) => LocalPlaylist(
        id: 'p',
        name: 'Mine',
        createdAt: DateTime(2026),
        tracks: [for (var i = 0; i < songs; i++) song('s$i')],
      );

  void saveToLibrary(LocalPlaylist pl) =>
      LibraryService.replacePlaylists([pl]);

  test('a song that fails once is tried again', () async {
    final c = controller((id) => id != 's1' || tried.contains('s2'));
    await c.download(playlist(4));
    expect(saved, hasLength(4));
    expect(c.isDownloaded('p'), isTrue);
    expect(c.isDownloading('p'), isFalse);
    expect(PlaylistDownloadService.unfinished(), isEmpty);
  });

  test('a song that never works does not block the rest, or resume forever',
      () async {
    final c = controller((id) => id != 's1');
    await c.download(playlist(4));
    expect(saved, {'s0', 's2', 's3'});
    expect(c.isDownloaded('p'), isFalse);
    expect(PlaylistDownloadService.unfinished(), isEmpty);
  });

  // Reported: "failed after 34%" - the app had been swiped away.
  test('closing the app halfway resumes with only the missing songs',
      () async {
    saveToLibrary(playlist(4));
    PlaylistDownloadService.registerPlaylist(
        'p', 'Mine', ['s0', 's1', 's2', 's3']);
    saved.addAll(['s0', 's1']); // what the last session managed

    final c = controller((_) => true);
    await c.resumeUnfinished();
    expect(tried, ['s2', 's3']);
    expect(c.isDownloaded('p'), isTrue);
    expect(PlaylistDownloadService.unfinished(), isEmpty);
  });

  test('a playlist deleted in the meantime is not resumed', () async {
    PlaylistDownloadService.registerPlaylist('p', 'Mine', ['s0']);
    await controller((_) => true).resumeUnfinished();
    expect(tried, isEmpty);
    expect(PlaylistDownloadService.unfinished(), isEmpty);
  });

  test('a run of unavailable songs does not stop the ones after it', () async {
    final c = controller((id) => int.parse(id.substring(1)) >= 10,
        error: 'This track is unavailable');
    await c.download(playlist(20));
    expect(saved, hasLength(10));
    expect(PlaylistDownloadService.unfinished(), isEmpty);
  });

  test('losing the connection stops early and carries on next time', () async {
    saveToLibrary(playlist(50));
    await controller((id) => id == 's0').download(playlist(50));
    expect(tried, hasLength(6), reason: 'not 49 doomed attempts');
    expect(PlaylistDownloadService.unfinished(), ['p']);

    await controller((_) => true).resumeUnfinished();
    expect(saved, hasLength(50));
  });

  // Reported: stopped at 63 of 107 after leaving the app, and stayed there.
  test('a download cut off in the background carries on when the app returns',
      () async {
    saveToLibrary(playlist(20));
    var online = false;
    final c = controller((id) => online || id == 's0');
    c.didChangeAppLifecycleState(AppLifecycleState.paused);
    await c.download(playlist(20));
    expect(saved, {'s0'});

    online = true;
    c.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await Future.delayed(const Duration(milliseconds: 2300));
    expect(saved, hasLength(20));
    expect(c.isDownloaded('p'), isTrue);
  });

  test('coming back during a download forgives the earlier failures',
      () async {
    late PlaylistDownloadController c;
    c = controller((id) {
      if (id == 's3') {
        c.didChangeAppLifecycleState(AppLifecycleState.resumed);
      }
      return tried.length > 7; // seven failures, three before the return
    });
    await c.download(playlist(12));
    expect(saved, hasLength(12));
  });

  group('songs YouTube no longer serves', () {
    HMStreamingData stream(String status) => HMStreamingData(
          playable: status == 'OK',
          statusMSG: status,
          lastStatus: status == 'OK' ? '' : status,
          formats: [
            if (status == 'OK')
              Audio(
                  itag: 140,
                  audioCodec: Codec.mp4a,
                  bitrate: 128000,
                  duration: 0,
                  loudnessDb: 0,
                  url: 'https://example.com/a',
                  size: 1),
          ],
        );
    RematchResult found() => RematchResult(
        videoId: 'new',
        title: 'Song',
        thumbnail: 't',
        duration: '3:00',
        stream: stream('OK'));

    test('are replaced in the library and the downloaded playlist', () async {
      saveToLibrary(playlist(3));
      PlaylistDownloadService.registerPlaylist(
          'p', 'Mine', ['s0', 's1', 's2']);

      final source = await findDownloadSource(song('s1'),
          resolve: (_) async => stream('UNPLAYABLE'),
          rematch: (_) async => found());

      expect(source.track.videoId, 'new');
      expect(source.track.title, 'Song');
      expect(source.audio.url, 'https://example.com/a');
      expect(LibraryService.getPlaylists().single.tracks.map((t) => t.videoId),
          ['s0', 'new', 's2']);
      expect(
          (Hive.box('DownloadsBox').get('pdplaylists') as Map)['p']['videoIds'],
          ['s0', 'new', 's2']);
    });

    test('count as downloaded once the replacement is saved', () async {
      final c = PlaylistDownloadController(
        isReady: saved.contains,
        fetch: (t) async {
          final id = t.videoId == 's1' ? 'new' : t.videoId;
          saved.add(id);
          return id;
        },
      );
      await c.download(playlist(3));
      expect(saved, {'s0', 'new', 's2'});
      expect(c.isDownloaded('p'), isTrue);
    });

    test('are not replaced because of a login or network problem', () async {
      var searched = false;
      await expectLater(
        findDownloadSource(song('s1'),
            resolve: (_) async => stream('LOGIN_REQUIRED'),
            rematch: (_) async {
              searched = true;
              return found();
            }),
        throwsException,
      );
      expect(searched, isFalse);
    });

    test('fail when there is no replacement', () async {
      await expectLater(
        findDownloadSource(song('s1'),
            resolve: (_) async => stream('UNPLAYABLE'),
            rematch: (_) async => null),
        throwsException,
      );
    });
  });
}
