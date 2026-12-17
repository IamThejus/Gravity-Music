// services/download_source.dart
//
// Finds the audio to save for a track, shared by single and playlist
// downloads. Like playback (MyAudioHandler._repairUnplayable), it replaces a
// saved videoId YouTube no longer serves with a working match. Without that,
// such songs could only be downloaded after being played once, and every
// playlist containing one ended as "Download incomplete".

import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:hive/hive.dart';

import '../models/hm_streaming_data.dart';
import 'activity_log.dart';
import 'background_task.dart';
import 'library_service.dart';
import 'playlist_download_service.dart';
import 'stream_service.dart';
import 'track_rematch_service.dart';

typedef DownloadSource = ({LibraryTrack track, Audio audio});

Future<HMStreamingData> _resolve(String videoId) async {
  final token = RootIsolateToken.instance!;
  // Shared with playback (checkNGetUrl): saves a request per song.
  final prefs = Hive.box('AppPrefs');
  final cached = prefs.get('ytVisitorData') as String?;
  final json = await Isolate.run(() => getStreamInfo(videoId, token, cached));
  final visitor = json['visitorData'] as String?;
  if (visitor != null && visitor != cached) {
    prefs.put('ytVisitorData', visitor);
  }
  final data = HMStreamingData.fromJson(json);
  if (!data.playable) {
    for (final step in (json['trace'] as List?) ?? const []) {
      ActivityLog.add('$step');
    }
  }
  return data;
}

/// The returned track carries the replacement videoId when one was needed; the
/// library has then been updated to match. Throws when nothing can be served.
/// [resolve], [rematch] and [replace] are for tests.
Future<DownloadSource> findDownloadSource(
  LibraryTrack track, {
  Future<HMStreamingData> Function(String videoId) resolve = _resolve,
  Future<RematchResult?> Function(LibraryTrack track)? rematch,
  void Function(String oldId, RematchResult found)? replace,
}) async {
  final data = await resolve(track.videoId);
  final audio = data.audio;
  if (data.playable && audio != null) return (track: track, audio: audio);

  if (TrackRematchService.shouldRematch(data.lastStatus)) {
    final found = rematch != null
        ? await rematch(track)
        : await TrackRematchService.find(
            title: track.title,
            artist: track.artist,
            badVideoId: track.videoId,
            resolve: resolve,
          );
    final foundAudio = found?.stream.audio;
    if (found != null && foundAudio != null) {
      ActivityLog.add('Replaced an unavailable song');
      (replace ?? _replaceInLibrary)(track.videoId, found);
      return (
        track: track.copyWith(
          videoId: found.videoId,
          thumbnail: found.thumbnail.isEmpty ? null : found.thumbnail,
          duration: found.duration.isEmpty ? null : found.duration,
        ),
        audio: foundAudio,
      );
    }
  }
  throw Exception(
      data.statusMSG.isEmpty ? 'Stream unavailable' : data.statusMSG);
}

void _replaceInLibrary(String oldId, RematchResult found) {
  LibraryService.replaceVideoId(oldId, found.videoId,
      thumbnail: found.thumbnail, duration: found.duration);
  PlaylistDownloadService.replaceVideoId(oldId, found.videoId);
}
