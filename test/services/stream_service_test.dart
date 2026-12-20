// The resolver against a fake YouTube: which session and client it ends up on.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saragama/services/stream_service.dart';

/// Hands out sessions s1, s2, … and answers /player and media per session.
class _FakeYouTube {
  _FakeYouTube({
    this.blocked = const {},
    this.botChecked = const {},
    this.visionStatus,
    this.visionReason,
    this.producerWorks = true,
  });

  /// Sessions whose URLs resolve "OK" but 403.
  final Set<String> blocked;

  /// Sessions answered "confirm you're not a bot".
  final Set<String> botChecked;
  final String? visionStatus;
  final String? visionReason;
  final bool producerWorks;

  int sessions = 0;
  final players = <String>[];
  final mediaRanges = <String?>[];

  http.Client get client => MockClient((req) async {
        http.Response json(Object o) => http.Response(jsonEncode(o), 200);

        if (req.url.path == '/sw.js_data') {
          sessions++;
          final inner = List<dynamic>.filled(14, null)..[13] = 's$sessions';
          return http.Response(
              ")]}'${jsonEncode([
                    [
                      null,
                      null,
                      [
                        [inner]
                      ]
                    ]
                  ])}",
              200);
        }

        if (req.url.path.endsWith('/player')) {
          final c = (jsonDecode(req.body) as Map)['context']['client'] as Map;
          final name = c['clientName'] as String;
          final session = c['visitorData'] as String?;
          players.add('$name/$session');
          Map refuse(String s, String r) => {
                'playabilityStatus': {'status': s, 'reason': r}
              };
          if (name == 'IOS_PRODUCER') {
            if (!producerWorks) return json(refuse('UNPLAYABLE', 'nope'));
            return json({
              'playabilityStatus': {'status': 'OK'},
              'streamingData': {
                'formats': [
                  {
                    'itag': 18,
                    'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                    'bitrate': 338324,
                    'approxDurationMs': '263267',
                    'url': 'https://media.test/ok',
                  }
                ]
              },
            });
          }
          if (visionStatus != null) {
            return json(refuse(visionStatus!, visionReason ?? ''));
          }
          if (botChecked.contains(session)) {
            return json(refuse(
                'LOGIN_REQUIRED', 'Sign in to confirm you are not a bot'));
          }
          final path = blocked.contains(session) ? 'blocked' : 'ok';
          return json({
            'playabilityStatus': {'status': 'OK'},
            'streamingData': {
              'adaptiveFormats': [
                {
                  'itag': 251,
                  'mimeType': 'audio/webm; codecs="opus"',
                  'bitrate': 130000,
                  'contentLength': '4000000',
                  'loudnessDb': 2.5,
                  'url': 'https://media.test/$path',
                }
              ]
            },
          });
        }

        mediaRanges.add(req.headers['Range']);
        return http.Response('', req.url.path == '/blocked' ? 403 : 206);
      });
}

void main() {
  test('a good cached session is used as is', () async {
    final yt = _FakeYouTube();
    final r = await StreamProvider.fetch('v',
        visitorData: 'cached', client: yt.client);
    expect(r.playable, isTrue);
    expect(r.visitorData, 'cached');
    expect(r.audioFormats!.single.loudnessDb, 2.5);
    expect(yt.players, ['VISIONOS/cached']);
    expect(yt.sessions, 0);
  });

  test('the check asks for the whole file, as the player does', () async {
    final yt = _FakeYouTube();
    await StreamProvider.fetch('v', visitorData: 'cached', client: yt.client);
    expect(yt.mediaRanges, ['bytes=0-']);
  });

  test('a cached session whose URLs 403 is replaced', () async {
    final yt = _FakeYouTube(blocked: {'cached', 's1'});
    final r = await StreamProvider.fetch('v',
        visitorData: 'cached', client: yt.client);
    expect(r.playable, isTrue);
    expect(r.visitorData, 's2', reason: 'the caller caches this one');
    expect(r.audioFormats!.single.itag, 251);
  });

  test('the steps are recorded for reports, without IDs or links', () async {
    final yt = _FakeYouTube(blocked: {'cached'});
    final r = await StreamProvider.fetch('secretVideo',
        visitorData: 'cached', client: yt.client);
    final steps = (r.hmStreamingData['trace'] as List).join(' | ');
    expect(steps, contains('403'));
    expect(steps, contains('new session'));
    expect(steps, isNot(contains('secretVideo')));
    expect(steps, isNot(contains('http')));
    expect(steps, isNot(contains('cached')));
  });

  test('a bot-checked session is replaced', () async {
    final yt = _FakeYouTube(botChecked: {'cached'});
    final r = await StreamProvider.fetch('v',
        visitorData: 'cached', client: yt.client);
    expect(r.playable, isTrue);
    expect(r.visitorData, 's1');
  });

  test('when every session is refused, the backup client plays it', () async {
    final yt = _FakeYouTube(blocked: {'cached', 's1', 's2', 's3', 's4'});
    final r = await StreamProvider.fetch('v',
        visitorData: 'cached', client: yt.client);
    expect(r.playable, isTrue);
    final a = r.audioFormats!.single;
    expect(a.itag, 18);
    expect(a.audioCodec, Codec.mp4a);
    expect(a.bitrate, 96000, reason: "not the video's bitrate");
    expect(yt.sessions, 2, reason: 'session retries are bounded');
  });

  test('an age-restricted video does not burn a good session', () async {
    final yt = _FakeYouTube(
        visionStatus: 'LOGIN_REQUIRED', visionReason: 'Sign in to confirm your age');
    final r = await StreamProvider.fetch('v',
        visitorData: 'cached', client: yt.client);
    expect(yt.sessions, 0);
    expect(r.visitorData, 'cached');
    expect(r.audioFormats!.single.itag, 18);
  });

  // Reported: "asking this device to sign in, try again shortly", forever.
  test('an age-restricted video is reported as such, not as a session problem',
      () async {
    final yt = _FakeYouTube(
        visionStatus: 'LOGIN_REQUIRED',
        visionReason: 'Sign in to confirm your age',
        producerWorks: false);
    final r = await StreamProvider.fetch('v',
        visitorData: 'cached', client: yt.client);
    expect(r.playable, isFalse);
    expect(r.lastStatus, StreamProvider.ageRestricted);
    expect(r.statusMSG, contains('needs a YouTube sign-in'));
    expect(yt.sessions, 0);
    expect(r.trace, contains('Main source: AGE_RESTRICTED'));
  });

  test('UNPLAYABLE is reported so the track can be repaired', () async {
    final yt = _FakeYouTube(visionStatus: 'UNPLAYABLE', producerWorks: false);
    final r = await StreamProvider.fetch('v',
        visitorData: 'cached', client: yt.client);
    expect(r.playable, isFalse);
    expect(r.lastStatus, 'UNPLAYABLE');
    expect(yt.sessions, 0);
  });

  test('downloads ask for a range, or YouTube slows them to a crawl', () {
    final r = audioDownloadRequest('https://x.googlevideo.com/a?b=1');
    expect(r.headers['Range'], 'bytes=0-');
    expect(r.url.toString(), 'https://x.googlevideo.com/a?b=1');
  });

  test('resolved entries are marked verified for the URL cache', () async {
    final r = await StreamProvider.fetch('v',
        visitorData: 'cached', client: _FakeYouTube().client);
    expect(r.hmStreamingData['verified'], isTrue);
  });
}
