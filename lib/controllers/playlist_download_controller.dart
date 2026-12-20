// controllers/playlist_download_controller.dart
//
// Reactive layer over PlaylistDownloadService. Drives the background download
// of a whole playlist and exposes:
//   • progress      — playlistId → 0..1 while actively downloading (per-song
//                      granularity: completed tracks / total).
//   • downloadedIds — playlists that are fully available offline.
//
// Downloads run in the background; the user can keep listening/navigating. The
// Library tile badge and the playlist-detail action both observe this.

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' show ClientException;

import '../services/activity_log.dart';
import '../services/library_service.dart';
import '../services/playlist_download_service.dart';
import '../ui/app_theme.dart';

class PlaylistDownloadController extends GetxController
    with WidgetsBindingObserver {
  /// [fetch] and [isReady] are replaced in tests only.
  PlaylistDownloadController({
    Future<String> Function(LibraryTrack track)? fetch,
    bool Function(String videoId)? isReady,
  })  : _fetch = fetch ?? PlaylistDownloadService.downloadTrack,
        _isReady = isReady ?? PlaylistDownloadService.isResolvable;

  /// Saves a song and returns the videoId it was saved under.
  final Future<String> Function(LibraryTrack track) _fetch;
  final bool Function(String videoId) _isReady;

  static const _giveUpAfter = 5;

  /// playlistId → 0..1 while a playlist download is in flight.
  final progress = <String, double>{}.obs;

  /// Playlists that are fully downloaded for offline play.
  final downloadedIds = <String>{}.obs;

  @override
  void onInit() {
    super.onInit();
    WidgetsBinding.instance.addObserver(this);
    _refreshDownloadedSet();
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    super.onClose();
  }

  /// Android cuts an app's internet seconds after it leaves the screen, so a
  /// download usually stops there. Carry on as soon as the app is back.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _inBackground = state == AppLifecycleState.paused;
    if (state != AppLifecycleState.resumed) return;
    _returns++;
    // Give the connection a moment to come back.
    Timer(const Duration(seconds: 2), resumeUnfinished);
  }

  bool _inBackground = false;

  /// Times the app came back to the screen. See [_run].
  int _returns = 0;
  bool _resuming = false;

  void _refreshDownloadedSet() {
    downloadedIds.assignAll(
      PlaylistDownloadService.registeredIds()
          .where(PlaylistDownloadService.isFullyDownloaded),
    );
  }

  bool isDownloading(String playlistId) => progress.containsKey(playlistId);
  bool isDownloaded(String playlistId) => downloadedIds.contains(playlistId);
  double progressFor(String playlistId) => progress[playlistId] ?? 0.0;

  /// Start (or resume) a background download of [pl]. Returns immediately if a
  /// download for this playlist is already running.
  Future<void> download(LocalPlaylist pl) => _download(pl, resumed: false);

  Future<void> _download(LocalPlaylist pl, {required bool resumed}) async {
    if (isDownloading(pl.id) || pl.tracks.isEmpty) return;
    PlaylistDownloadService.registerPlaylist(
        pl.id, pl.name, pl.tracks.map((t) => t.videoId).toList());
    await _run(pl.id, pl.name, pl.tracks, resumed: resumed);
  }

  /// Carry on with downloads that were cut short: the app was closed (swiping
  /// it away ends the download too) or lost its connection in the background.
  Future<void> resumeUnfinished() async {
    if (_resuming) return;
    _resuming = true;
    try {
      for (final id in PlaylistDownloadService.unfinished()) {
        final pl =
            LibraryService.getPlaylists().firstWhereOrNull((p) => p.id == id);
        if (pl == null || pl.tracks.isEmpty) {
          PlaylistDownloadService.markFinished(id); // deleted or emptied since
        } else {
          await _download(pl, resumed: true);
        }
      }
    } finally {
      _resuming = false;
    }
  }

  Future<void> _run(String id, String name, List<LibraryTrack> tracks,
      {required bool resumed}) async {
    downloadedIds.remove(id);
    ActivityLog.add('Playlist download started');

    final ids = [for (final t in tracks) t.videoId];
    final total = ids.length;
    int ready() => ids.where(_isReady).length;
    void report() => progress[id] = ready() / total;

    report();
    final before = ready();
    var returns = _returns;
    var offline = false;
    try {
      // Twice: a song can fail on a momentary hiccup, or because Android
      // paused the app halfway through it.
      for (var pass = 0; pass < 2 && !offline; pass++) {
        var failedInARow = 0;
        for (var i = 0; i < total; i++) {
          if (_isReady(ids[i])) continue;
          try {
            ids[i] = await _fetch(tracks[i]);
            failedInARow = 0;
          } catch (e) {
            ActivityLog.add(
                'Playlist song failed: ${ActivityLog.describe(e)}');
            // No connection: stop, and stay unfinished so it carries on next
            // time. Songs that are merely unavailable don't count, or a run
            // of them would block everything after it. Nor do failures from
            // before the app came back to the screen.
            if (returns != _returns) {
              returns = _returns;
              failedInARow = 0;
            }
            failedInARow = _isConnectionError(e) ? failedInARow + 1 : 0;
            if (failedInARow >= _giveUpAfter) {
              offline = true;
              break;
            }
          }
          report();
        }
      }
    } finally {
      progress.remove(id);
      final saved = ready();
      final complete = saved == total;
      if (complete || !offline) PlaylistDownloadService.markFinished(id);
      if (complete) downloadedIds.add(id);
      ActivityLog.add(complete
          ? 'Playlist download finished'
          : 'Playlist download incomplete: $saved of $total');
      // Nothing to say when it will carry on by itself (stopped because the
      // app is off the screen), or when resuming got nowhere: without a
      // connection that would pop up every time the app is opened.
      final silent = offline && (_inBackground || (resumed && saved == before));
      if (!silent) {
        _notify(
          complete ? 'Playlist downloaded' : 'Download incomplete',
          complete
              ? '“$name” is available offline'
              : offline
                  ? '$saved of $total songs saved. Check your connection, then '
                      'tap download to continue'
                  : '$saved of $total songs saved. The rest couldn’t be '
                      'downloaded right now',
        );
      }
    }
  }

  static bool _isConnectionError(Object e) =>
      e is IOException ||
      e is TimeoutException ||
      e is ClientException ||
      '$e'.contains('Network error'); // StreamProvider's own wording

  void _notify(String title, String message) {
    if (Get.context == null) return;
    Get.snackbar(title, message,
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: AppColors.card,
        colorText: AppColors.white,
        duration: const Duration(seconds: 3));
  }

  /// Remove a playlist's offline copy (files + registry).
  Future<void> removeDownload(LocalPlaylist pl) async {
    await PlaylistDownloadService.removePlaylist(pl.id);
    downloadedIds.remove(pl.id);
  }
}
