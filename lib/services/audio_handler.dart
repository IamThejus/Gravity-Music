// audio_handler.dart
// MyAudioHandler is the audio_service-facing layer:
//   - BaseAudioHandler + GetxServiceMixin (notification / lockscreen contract)
//   - queue / mediaItem / playbackState BehaviorSubjects
//   - customAction command bus (UI talks to playback only through here)
//   - URL resolution via checkNGetUrl() + isolate-backed YouTube fetching
//
// The actual player (AudioPlayer + ConcatenatingAudioSource), the
// PlaybackPhase state machine, the audio-source factory, loudness
// normalization, and the auto-advance trigger live in PlaybackEngine.
// The queue's permutation/shuffle/loop logic lives in QueueManager.
// Predictive recommendation refill lives in AutoplayOrchestrator
// (wired from PlayerController).

import 'dart:async';
import 'dart:isolate';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:just_audio/just_audio.dart';

import '../models/hm_streaming_data.dart';
import '../services/activity_log.dart';
import '../services/background_task.dart';
import '../services/download_service.dart';
import '../services/playlist_download_service.dart';
import '../podcast/services/podcast_download_service.dart';
import '../services/library_service.dart';
import '../services/playback_engine.dart';
import '../services/playback_retry_guard.dart';
import '../services/quality_prefs.dart';
import '../services/queue_manager.dart';
import '../services/stream_service.dart';
import '../services/thumb_util.dart';
import '../services/track_rematch_service.dart';
import '../controllers/player_controller.dart';
import '../shared/media_domain.dart';
import '../ui/ui_helpers.dart';
import '../util/log.dart';

Future<AudioHandler> initAudioService() async {
  return AudioService.init(
    builder: () => MyAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.ytplayer.audio',
      androidNotificationChannelName: 'Gravity Music',
      // Monochrome status-bar icon (res/drawable/ic_stat_music.xml). Without
      // this, audio_service falls back to the full-color launcher icon, which
      // Android flattens to a solid white square in the notification.
      androidNotificationIcon: 'drawable/ic_stat_music',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
    ),
  );
}

// ── Helpers ────────────────────────────────────────────────────────────────

/// Check if a stream URL has expired (30-minute safety buffer).
/// Mirrors HarmonyMusic's isExpired() util.
bool _isUrlExpired(String url) {
  final match = RegExp(r'expire=(\d+)').firstMatch(url);
  if (match != null) {
    final epoch = int.parse(match.group(1)!);
    return DateTime.now().millisecondsSinceEpoch ~/ 1000 + 1800 >= epoch;
  }
  return true; // assume expired if no expiry found
}

// ── MyAudioHandler ─────────────────────────────────────────────────────────

class MyAudioHandler extends BaseAudioHandler with GetxServiceMixin {
  dynamic currentIndex;
  String? currentSongUrl;

  /// Playback mode flag (loop ONE track on natural end). Orthogonal to the
  /// queue-loop flag (which lives on QueueManager). Persisted in Hive.
  bool loopModeEnabled = false;

  // ── Queue state ───────────────────────────────────────────────────────
  // Owned by QueueManager. Backward-compat getters for any historical
  // call site that reads these as instance fields on MyAudioHandler.
  final _queueMgr = QueueManager();
  bool get shuffleModeEnabled => _queueMgr.shuffleEnabled;
  bool get queueLoopModeEnabled => _queueMgr.queueLoopEnabled;

  /// Ids of the pending user-queued songs (the "Next in queue" section), for
  /// UI sectioning and session persistence.
  List<String> get userQueuedIds => _queueMgr.userQueuedIds;
  bool isUserQueued(String id) => _queueMgr.isUserQueued(id);

  /// The item that skipToNext / skipToPrevious would play, without any side
  /// effects — used to preview neighbouring artwork. Null at the queue edges.
  MediaItem? peekNextItem() {
    final idx = _queueMgr.peekNextIndex(queue.value, currentIndex);
    return (idx != null && idx >= 0 && idx < queue.value.length)
        ? queue.value[idx]
        : null;
  }

  MediaItem? peekPrevItem() {
    final idx = _queueMgr.peekPrevIndex(queue.value, currentIndex);
    return (idx != null && idx >= 0 && idx < queue.value.length)
        ? queue.value[idx]
        : null;
  }

  // ── Playback engine ───────────────────────────────────────────────────
  // Owns the AudioPlayer, the ConcatenatingAudioSource, the PlaybackPhase
  // state machine, the auto-advance listener, and the source factory.
  late final PlaybackEngine _engine;

  /// Backward-compat re-exports of engine state. UI / external readers can
  /// keep using these field names; they delegate to the engine now.
  PlaybackPhase get phase => _engine.phase;
  bool get isSongLoading => _engine.isSongLoading;

  MyAudioHandler() {
    _engine = PlaybackEngine(
      onTrackEnded: _triggerNext,
      // Hive boxes are opened in main.dart before AudioService.init().
      bufferSize: BufferSize.fromPref(Hive.box('AppPrefs').get('bufferSize')),
    );
    _engine.init();

    _notifyAboutPlaybackEvents();
    _listenForDurationChanges();

    final prefs = Hive.box('AppPrefs');
    loopModeEnabled = prefs.get('loopMode') ?? false;
    _queueMgr.shuffleEnabled = prefs.get('shuffleMode') ?? false;
    _queueMgr.queueLoopEnabled = prefs.get('queueLoopMode') ?? false;
    // Safe here: _engine.init() (above) has already constructed the player.
    _engine.setNormalizationEnabled(prefs.get('loudnessNormalization') ?? false);
  }

  // ── Playback event broadcasting ────────────────────────────────────────────
  // Bridges the AudioPlayer's PlaybackEvent stream into audio_service's
  // playbackState subject. The notification + lockscreen controls render
  // off this subject, so we must keep it current.

  /// Stops the error recovery below from replaying a failing track forever.
  final _retryGuard = PlaybackRetryGuard();

  void _notifyAboutPlaybackEvents() {
    _engine.player.playbackEventStream.listen(
      (PlaybackEvent event) {
        final playing = _engine.player.playing;
        playbackState.add(playbackState.value.copyWith(
          controls: [
            MediaControl.skipToPrevious,
            playing ? MediaControl.pause : MediaControl.play,
            MediaControl.skipToNext,
          ],
          systemActions: const {MediaAction.seek},
          androidCompactActionIndices: const [0, 1, 2],
          processingState: isSongLoading
              ? AudioProcessingState.loading
              : {
                  ProcessingState.idle: AudioProcessingState.idle,
                  ProcessingState.loading: AudioProcessingState.loading,
                  ProcessingState.buffering: AudioProcessingState.buffering,
                  ProcessingState.ready: AudioProcessingState.ready,
                  ProcessingState.completed: AudioProcessingState.completed,
                }[_engine.player.processingState]!,
          playing: playing,
          updatePosition: _engine.player.position,
          bufferedPosition: _engine.player.bufferedPosition,
          speed: _engine.player.speed,
          queueIndex: currentIndex,
        ));
      },
      onError: (Object e, StackTrace st) async {
        logD('handler', 'playbackEvent error — ${e.runtimeType}: $e '
            '(index=$currentIndex)');
        ActivityLog.add('Player error: ${ActivityLog.describe(e)}');
        final idx = currentIndex;
        if (idx is! int || idx < 0 || idx >= queue.value.length) return;

        // Give up after a few tries instead of buffering forever.
        if (!_retryGuard.shouldRetry(queue.value[idx].id)) {
          logD('handler', 'giving up on ${queue.value[idx].id}');
          ActivityLog.add('Gave up on this song');
          const message = "This song won't play right now. "
              'Try again in a moment.';
          // stop(), as in the recovery below: clearing the source of a player
          // that has just errored never completes. Keeping the source also
          // lets the play button retry, with a fresh set of attempts.
          _resumeAt = _engine.player.position;
          await _engine.player.stop();
          currentSongUrl = null;
          _engine.setPhase(PlaybackPhase.error, reason: 'retries exhausted');
          Get.find<PlayerController>().notifyError(message);
          playbackState.add(playbackState.value.copyWith(
            processingState: AudioProcessingState.error,
            playing: false,
            errorMessage: message,
          ));
          return;
        }

        // Re-fetch a fresh URL (same recovery as HarmonyMusic)
        ActivityLog.add('Retrying the song');
        // `playing` is what the user asked for, and an error leaves it alone.
        // False here means the song restored at launch went bad before anyone
        // pressed play: get it ready again, but don't start the music.
        final wasPlaying = _engine.player.playing;
        final position = _engine.player.position;
        final startAt =
            wasPlaying || position > Duration.zero ? position : _resumeAt;
        await _engine.player.stop();
        customAction('playByIndex', {
          'index': idx,
          'newUrl': true,
          'startAt': startAt,
          'autoplay': wasPlaying,
        });
      },
    );
  }

  // The auto-advance trigger lives on the engine. When the engine detects
  // the current source is within 200ms of duration during active playback,
  // it transitions phase to 'ended' and invokes this callback. We then
  // decide whether to loop the current source or advance the queue.
  Future<void> _triggerNext() async {
    if (loopModeEnabled) {
      await _engine.player.seek(Duration.zero);
      if (!_engine.player.playing) _engine.player.play();
      _engine.setPhase(PlaybackPhase.playing, reason: 'loop replay');
      return;
    }
    await skipToNext();
    // Phase is advanced inside playByIndex when the new source is ready,
    // or set to 'ready' by skipToNext's exhausted-queue branch.
  }

  void _listenForDurationChanges() {
    _engine.player.durationStream.listen((duration) async {
      final currQueue = queue.value;
      if (currentIndex == null || currQueue.isEmpty || duration == null) return;
      final currentSong = currQueue[currentIndex];
      if (currentSong.duration == null || currentIndex == 0) {
        mediaItem.add(currentSong.copyWith(duration: duration));
      }
    });
  }

  // ── Queue management ───────────────────────────────────────────────────────

  @override
  Future<void> addQueueItems(List<MediaItem> mediaItems) async {
    // Dedup against the current queue. Two recommendation paths
    // (playWithRecommendations and AutoplayOrchestrator) can race on the
    // same seed and both try to append the same list — without this
    // filter, songs end up repeated in identical order. Also filters
    // dupes within the incoming batch itself.
    final existingIds = queue.value.map((m) => m.id).toSet();
    final filtered = <MediaItem>[];
    for (final item in mediaItems) {
      if (existingIds.add(item.id)) filtered.add(item);
    }
    if (filtered.isEmpty) return;
    final newQueue = queue.value..addAll(filtered);
    queue.add(newQueue);
    _queueMgr.onItemsAdded(filtered);
  }

  @override
  Future<void> addQueueItem(MediaItem item) async {
    // Silently skip if this track is already queued. See addQueueItems
    // comment for the race this prevents.
    if (queue.value.any((m) => m.id == item.id)) return;
    _queueMgr.onItemsAdded([item]);
    final newQueue = queue.value..add(item);
    queue.add(newQueue);
    // The current song had nothing after it to prepare until now.
    if (currentSongUrl != null && peekNextItem()?.id == item.id) {
      _prefetchNext();
    }
  }

  @override
  Future<void> removeQueueItem(MediaItem item) async {
    _queueMgr.onItemRemoved(item.id);
    final currQueue = queue.value;
    final currSong = mediaItem.value;
    final idx = currQueue.indexOf(item);
    if (currentIndex > idx) currentIndex -= 1;
    currQueue.remove(item);
    queue.add(currQueue);
    mediaItem.add(currSong);
  }

  @override
  Future<void> updateQueue(List<MediaItem> items) async {
    final newQueue = queue.value..replaceRange(0, queue.value.length, items);
    queue.add(newQueue);
  }

  // ── Playback controls ─────────────────────────────────────────────────────

  @override
  Future<void> play() async {
    if (currentSongUrl == null) {
      if (currentIndex is! int) return; // nothing has been loaded yet
      await customAction(
          'playByIndex', {'index': currentIndex, 'startAt': _resumeAt});
      return;
    }
    await _engine.player.play();
    _engine.setPhase(PlaybackPhase.playing, reason: 'user play');
  }

  @override
  Future<void> pause() async {
    await _engine.player.pause();
    // Only transition if we were actually playing — pause from non-playing
    // states (loading, ended) is a no-op for phase.
    if (_engine.phase == PlaybackPhase.playing) {
      _engine.setPhase(PlaybackPhase.ready, reason: 'user pause');
    }
  }

  @override
  Future<void> seek(Duration position) => _engine.player.seek(position);

  @override
  Future<void> stop() async {
    await _engine.player.stop();
    _engine.setPhase(PlaybackPhase.idle, reason: 'user stop');
    return super.stop();
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= queue.value.length) return;
    await customAction('playByIndex', {'index': index});
  }

  @override
  Future<void> skipToNext() async {
    final index = _getNextSongIndex();
    if (index != currentIndex) {
      // Don't await a rewind of the old song first (clearForReload resets the
      // position): while it is stalled on a bad connection that never
      // finishes, so Next did nothing, and when it did finish the index could
      // belong to a queue replaced since.
      await customAction(
          'playByIndex', {'index': index, 'skipRefused': true});
      return;
    }
    // Queue exhausted. Behavior depends on what triggered the skip:
    //   - phase == ended: song ended naturally, queue is out of tracks.
    //     Pause and reset to start so the user can replay.
    //   - otherwise: user pressed "next" mid-playback with no next track.
    //     Do nothing — keep playing. Restarting the current song is a
    //     confusing default ("I asked for forward, you went backward").
    if (_engine.phase == PlaybackPhase.ended) {
      await _engine.player.pause();
      await _engine.player.seek(Duration.zero);
      _engine.setPhase(PlaybackPhase.ready,
          reason: 'queue exhausted at end of song');
    }
  }

  // How far into the current track "previous" restarts it instead of going
  // back a song. Standard music-player behavior (Spotify/Apple use ~3s).
  static const _prevRestartThresholdMs = 3000;

  @override
  Future<void> skipToPrevious() async {
    // If we're past the threshold, restart the current song rather than
    // jumping back. Await the seek so the position/progress bar is actually
    // at zero before we return (an un-awaited seek can flash the old time).
    if (_engine.player.position.inMilliseconds > _prevRestartThresholdMs) {
      await _engine.player.seek(Duration.zero);
      return;
    }
    final index = _getPrevSongIndex();
    if (index != currentIndex) {
      await customAction('playByIndex', {'index': index});
    } else {
      await _engine.player.seek(Duration.zero);
    }
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode mode) async {
    loopModeEnabled = mode != AudioServiceRepeatMode.none;
    Hive.box('AppPrefs').put('loopMode', loopModeEnabled);
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode mode) async {
    if (mode == AudioServiceShuffleMode.none) {
      _queueMgr.disableShuffle();
    } else {
      _queueMgr.enableShuffle(queue.value, currentIndex);
    }
    Hive.box('AppPrefs').put('shuffleMode', _queueMgr.shuffleEnabled);
  }

  // ── Index helpers ─────────────────────────────────────────────────────────

  // Navigation delegates to QueueManager. QueueManager returns null when
  // the queue is exhausted; we preserve the legacy "return currentIndex
  // on exhaustion" contract here because skipToNext/skipToPrevious rely
  // on the index==currentIndex check to detect that case.
  int _getNextSongIndex() {
    return _queueMgr.nextIndex(queue.value, currentIndex) ?? currentIndex;
  }

  int _getPrevSongIndex() {
    return _queueMgr.prevIndex(queue.value, currentIndex) ?? currentIndex;
  }

  // ── Prefetch next song URL ────────────────────────────────────────────────
  // Called as a song starts so the next one's URL is already in Hive cache when
  // the user skips or the song ends — zero loading delay. Doing it early also
  // matters with the screen off, where Android may cut the app's connection in
  // the gap between two songs.

  // Resolution failures are usually YouTube pushing back on this IP, not a
  // problem with one specific track. Prefetching straight through a failure is
  // what turns a single bad resolve into a rate-limit spiral: every skip fires
  // another round of requests. Pause speculative work for a while instead —
  // on-demand playback still resolves normally.
  static const _prefetchCooldown = Duration(minutes: 2);
  DateTime? _prefetchPausedUntil;

  void _prefetchNext() {
    try {
      final pausedUntil = _prefetchPausedUntil;
      if (pausedUntil != null && DateTime.now().isBefore(pausedUntil)) {
        logD('url', 'prefetch skipped — cooling down after a failure');
        return;
      }
      final q = queue.value;
      // Shuffle-aware peek (non-mutating) so we warm the cache for the song
      // that will ACTUALLY play next, not just currentIndex + 1.
      final nextIdx = _queueMgr.peekNextIndex(q, currentIndex);
      if (nextIdx == null || nextIdx < 0 || nextIdx >= q.length) return;
      // Fire and forget — just warms the cache.
      unawaited(_warmCache(q[nextIdx].id));
    } catch (_) {}
  }

  Future<void> _warmCache(String videoId) async {
    try {
      ActivityLog.add('Preparing the next song');
      final data = await checkNGetUrl(videoId);
      // A refusal of this one video is no reason to stop preparing others.
      if (!data.playable &&
          !TrackRematchService.shouldRematch(data.lastStatus)) {
        _pausePrefetch();
      }
    } catch (_) {
      _pausePrefetch();
    }
  }

  void _pausePrefetch() {
    _prefetchPausedUntil = DateTime.now().add(_prefetchCooldown);
  }

  // ── Repairing an unplayable saved track ──────────────────────────────────

  /// Try to find and adopt a working replacement for a track YouTube refuses.
  ///
  /// Only reached when the resolver reported a refusal of the video itself
  /// (see TrackRematchService.shouldRematch): an import's fuzzy match that
  /// landed on a video that can't be served, or an age-restricted or private
  /// one. Not for a network or rate-limit problem.
  ///
  /// Returns the replacement item together with its ALREADY-RESOLVED stream,
  /// so the caller plays it without a second round-trip. Null when nothing
  /// suitable was found, in which case the caller falls through to its normal
  /// error handling.
  ///
  /// The swap is persisted through LibraryService, whose save path fires
  /// onChanged — so for a signed-in user the corrected id reaches Supabase via
  /// the existing debounced full-state push. No remote write happens here.
  Future<({MediaItem item, HMStreamingData stream})?> _repairUnplayable(
      MediaItem song) async {
    final result = await TrackRematchService.find(
      title: song.title,
      artist: song.artist ?? '',
      badVideoId: song.id,
      resolve: (id) => checkNGetUrl(id),
    );
    if (result == null) return null;

    // 0 rewritten is normal and not a failure: the track may be playing from
    // search, radio, or a generated mix rather than from a saved playlist.
    // The in-memory swap below still applies for this session.
    final rewritten = LibraryService.replaceVideoId(
      song.id,
      result.videoId,
      thumbnail: result.thumbnail,
      duration: result.duration,
    );
    logD('rematch',
        '${song.id} -> ${result.videoId}: $rewritten library entries updated');

    // The old extras carry a stream URL belonging to the id we just replaced.
    final extras = Map<String, dynamic>.from(song.extras ?? const {});
    extras.remove('url');

    // Must go through ThumbUtil at the `art` tier, exactly as _mediaItem()
    // does for every other track: artUri feeds the notification/lockscreen,
    // and the stored thumbnail is only tile-sized.
    final art = result.thumbnail.isEmpty
        ? null
        : Uri.tryParse(ThumbUtil.get(result.thumbnail, ThumbnailSize.art));
    final item = art == null
        ? song.copyWith(id: result.videoId, extras: extras)
        : song.copyWith(id: result.videoId, artUri: art, extras: extras);

    return (item: item, stream: result.stream);
  }

  /// Number of the latest request to play something. A song that finishes
  /// resolving after the user has moved on must not be loaded as well: on a
  /// slow connection that put two songs in the player.
  int _request = 0;

  int _newRequest() {
    _resumeAt = Duration.zero;
    return ++_request;
  }

  /// Refused songs skipped since one last played, so a queue full of them
  /// can't be raced through.
  int _skippedInARow = 0;
  static const _maxSkippedInARow = 5;

  /// Where to start when the song could not be loaded and the user presses
  /// play later.
  Duration _resumeAt = Duration.zero;

  /// Resolve [song], the current one. When YouTube refuses the video itself
  /// (an import's wrong guess, age-restricted, private) another version is
  /// looked for, and adopted in the queue. Never throws.
  Future<({MediaItem item, HMStreamingData stream})> _resolveOrRepair(
      MediaItem song, int request,
      {bool newUrl = false}) async {
    HMStreamingData stream;
    try {
      stream = await checkNGetUrl(song.id, generateNewUrl: newUrl);
      if (stream.playable ||
          request != _request ||
          !TrackRematchService.shouldRematch(stream.lastStatus) ||
          isPodcastItem(song)) {
        return (item: song, stream: stream);
      }
      final repaired = await _repairUnplayable(song);
      if (repaired == null || request != _request) {
        return (item: song, stream: stream);
      }
      ActivityLog.add('Replaced an unavailable song');
      final q = queue.value;
      if (currentIndex >= 0 && currentIndex < q.length) {
        q[currentIndex] = repaired.item;
        queue.add(q);
      }
      mediaItem.add(repaired.item);
      return repaired;
    } catch (e) {
      logD('url', 'resolve failed — ${e.runtimeType}: $e');
      ActivityLog.add('Could not get the song: ${ActivityLog.describe(e)}');
      return (
        item: song,
        stream: HMStreamingData(
            playable: false,
            statusMSG: 'Playback source unavailable — try again'),
      );
    }
  }

  /// Show that the current song won't play. The state has to be broadcast too:
  /// no further playbackEvent fires, so the UI would stay on its spinner.
  /// [quiet] is for the song restored at launch, which nobody asked for yet.
  void _failed(HMStreamingData stream,
      {required String reason, bool quiet = false}) {
    currentSongUrl = null;
    _engine.setPhase(PlaybackPhase.error, reason: reason);
    if (quiet) {
      ActivityLog.add('Could not load the last song');
    } else {
      Get.find<PlayerController>().notifyError(stream.statusMSG,
          canRetry: !TrackRematchService.shouldRematch(stream.lastStatus));
    }
    playbackState.add(playbackState.value.copyWith(
      processingState: AudioProcessingState.error,
      playing: false,
      errorMessage: stream.statusMSG,
    ));
  }

  // ── URL resolution — mirrors HarmonyMusic's checkNGetUrl() ───────────────
  // Priority: cached file → downloaded file → cached URL → fresh Isolate fetch

  Future<HMStreamingData> checkNGetUrl(String videoId,
      {bool generateNewUrl = false}) async {
    logD('url', 'checkNGetUrl($videoId) start');
    final urlCacheBox = Hive.box('SongsUrlCache');
    final qualityPref = readQualityPref();

    // 0. Offline download — highest priority. If the track is downloaded,
    //    play straight off disk and never touch the network.
    final offlineUrl = DownloadService.playbackUrlFor(videoId);
    if (offlineUrl != null) {
      ActivityLog.add('Using a download');
      return HMStreamingData(
        playable: true,
        statusMSG: 'OK',
        formats: [
          Audio(
            itag: 140,
            audioCodec: Codec.mp4a,
            bitrate: 0,
            duration: 0,
            loudnessDb: DownloadService.loudnessFor(videoId),
            url: offlineUrl,
            size: 0,
          ),
        ],
      );
    }

    // 0b. Playlist offline download — same offline-first benefit, but stored
    //     separately so it never shows up in the Downloads tab.
    final playlistOfflineUrl = PlaylistDownloadService.playbackUrlFor(videoId);
    if (playlistOfflineUrl != null) {
      ActivityLog.add('Using a download');
      return HMStreamingData(
        playable: true,
        statusMSG: 'OK',
        formats: [
          Audio(
            itag: 140,
            audioCodec: Codec.mp4a,
            bitrate: 0,
            duration: 0,
            loudnessDb: PlaylistDownloadService.loudnessFor(videoId),
            url: playlistOfflineUrl,
            size: 0,
          ),
        ],
      );
    }

    // 0c. Podcast offline download — same offline-first path as 0/0b, but
    //     kept in the podcast store so episodes never appear in the music
    //     Downloads tab and clearing one store never deletes the other.
    final podcastOfflineUrl = PodcastDownloadService.playbackUrlFor(videoId);
    if (podcastOfflineUrl != null) {
      ActivityLog.add('Using a download');
      return HMStreamingData(
        playable: true,
        statusMSG: 'OK',
        formats: [
          Audio(
            itag: 140,
            audioCodec: Codec.mp4a,
            bitrate: 0,
            duration: 0,
            loudnessDb: PodcastDownloadService.loudnessFor(videoId),
            url: podcastOfflineUrl,
            size: 0,
          ),
        ],
      );
    }

    // 1. Check if URL is cached and still valid
    if (urlCacheBox.containsKey(videoId) && !generateNewUrl) {
      final cached = urlCacheBox.get(videoId);
      // 'verified' = the URL was checked when it was resolved. Entries from
      // versions before that check may be links YouTube refuses to serve.
      if (cached is Map &&
          cached['verified'] == true &&
          !_isUrlExpired(_cachedUrl(cached))) {
        final data = HMStreamingData.fromJson(Map<String, dynamic>.from(cached));
        data.setQualityPref(qualityPref);
        ActivityLog.add('Using a saved link');
        return data;
      }
    }

    // 2. Fetch fresh from YouTube in a background Isolate (same as HarmonyMusic)
    logD('url', 'checkNGetUrl($videoId): cache miss — fetching in isolate '
        '(newUrl=$generateNewUrl)');
    final token = RootIsolateToken.instance!;
    // Reuse the anonymous youtubei session id across tracks: without it YouTube
    // answers LOGIN_REQUIRED for many videos, and re-fetching it per track is a
    // wasted round-trip. See StreamProvider.fetch().
    final prefs = Hive.box('AppPrefs');
    final cachedVisitor = prefs.get('ytVisitorData') as String?;
    final Map<String, dynamic> json;
    try {
      json = await Isolate.run(
          () => getStreamInfo(videoId, token, cachedVisitor));
    } catch (e, st) {
      logD('url', 'checkNGetUrl($videoId): ISOLATE THREW — ${e.runtimeType}: $e');
      logD('url', st.toString());
      rethrow;
    }
    // Not cached with the result below: it describes this attempt only.
    for (final step in (json.remove('trace') as List?) ?? const []) {
      ActivityLog.add('$step');
    }
    final data = HMStreamingData.fromJson(json);
    final url = data.audio?.url ?? '';
    logD('url', 'checkNGetUrl($videoId): playable=${data.playable} '
        'status="${data.statusMSG}" hasUrl=${url.isNotEmpty}');

    final visitor = json['visitorData'] as String?;
    if (visitor != null && visitor != cachedVisitor) {
      prefs.put('ytVisitorData', visitor);
    }

    if (data.playable) {
      urlCacheBox.put(videoId, json);
    }

    data.setQualityPref(qualityPref);
    return data;
  }

  /// Pull any stream URL out of a cached entry to run the expiry check against.
  /// Handles both the current `formats` list shape and the legacy low/high one.
  String _cachedUrl(Map cached) {
    final formats = cached['formats'];
    if (formats is List && formats.isNotEmpty) {
      return (formats.first as Map?)?['url'] ?? '';
    }
    return cached['highQualityAudio']?['url'] ??
        cached['lowQualityAudio']?['url'] ??
        '';
  }

  // ── Android Auto browsing ──────────────────────────────────────────────────
  // audio_service already runs a MediaBrowserService (the AudioService declared
  // in AndroidManifest extends MediaBrowserServiceCompat) and exposes it to
  // Android Auto via the MediaBrowserService intent-filter + the car meta-data
  // in the manifest. So Android Auto support is purely a matter of answering the
  // browse tree here — there is NO second player and NO second service. A song
  // tapped in the car routes through the same customAction('playAllFrom') the
  // in-app UI uses, so the queue / engine / playbackState are identical and the
  // phone and car stay in sync automatically (it's one ExoPlayer).
  //
  // Tree (mirrors the app's Library → Playlists):
  //   root           → [ "Playlists" ]
  //   playlists      → one browsable node per LocalPlaylist
  //   playlist/<id>  → one playable node per track
  static const _rootId = 'root';
  static const _playlistsId = 'playlists';
  static const _playlistPrefix = 'playlist/';
  static const _songPrefix = 'song/';

  LocalPlaylist? _playlistById(String id) {
    for (final p in LibraryService.getPlaylists()) {
      if (p.id == id) return p;
    }
    return null;
  }

  @override
  Future<List<MediaItem>> getChildren(String parentMediaId,
      [Map<String, dynamic>? options]) async {
    // Top level: a single "Playlists" folder (mirrors the in-app structure).
    if (parentMediaId == _rootId) {
      return [
        const MediaItem(id: _playlistsId, title: 'Playlists', playable: false),
      ];
    }

    // The "Playlists" folder: one browsable node per saved playlist.
    if (parentMediaId == _playlistsId) {
      return LibraryService.getPlaylists()
          .map((p) => MediaItem(
                id: '$_playlistPrefix${p.id}',
                title: p.name,
                playable: false,
                artUri: p.thumbnailUrl.isNotEmpty
                    ? Uri.tryParse(
                        ThumbUtil.get(p.thumbnailUrl, ThumbnailSize.card))
                    : null,
              ))
          .toList();
    }

    // A specific playlist: its tracks, each playable.
    if (parentMediaId.startsWith(_playlistPrefix)) {
      final id = parentMediaId.substring(_playlistPrefix.length);
      final playlist = _playlistById(id);
      if (playlist == null) return [];
      return playlist.tracks
          .map((t) => MediaItem(
                // Encode the playlist context so playFromMediaId can rebuild the
                // queue from the right playlist (queue items themselves still use
                // the bare videoId via toMediaItem()).
                id: '$_songPrefix$id/${t.videoId}',
                title: prettyTitle(t.title),
                artist: t.artist,
                duration:
                    t.durationValue == Duration.zero ? null : t.durationValue,
                artUri: t.thumbnail.isNotEmpty
                    ? Uri.tryParse(
                        ThumbUtil.get(t.thumbnail, ThumbnailSize.art))
                    : null,
                playable: true,
              ))
          .toList();
    }

    return const [];
  }

  @override
  Future<MediaItem?> getMediaItem(String mediaId) async {
    if (mediaId == _playlistsId) {
      return const MediaItem(
          id: _playlistsId, title: 'Playlists', playable: false);
    }
    if (mediaId.startsWith(_playlistPrefix)) {
      final p = _playlistById(mediaId.substring(_playlistPrefix.length));
      if (p != null) {
        return MediaItem(id: mediaId, title: p.name, playable: false);
      }
    }
    return null;
  }

  @override
  Future<void> playFromMediaId(String mediaId,
      [Map<String, dynamic>? extras]) async {
    // Only song nodes are playable: 'song/<playlistId>/<videoId>'.
    if (!mediaId.startsWith(_songPrefix)) return;
    final rest = mediaId.substring(_songPrefix.length);
    final sep = rest.indexOf('/');
    if (sep == -1) return;
    final playlistId = rest.substring(0, sep);
    final videoId = rest.substring(sep + 1);

    final playlist = _playlistById(playlistId);
    if (playlist == null || playlist.tracks.isEmpty) return;

    final items = playlist.tracks.map((t) => t.toMediaItem()).toList();
    var startIndex =
        playlist.tracks.indexWhere((t) => t.videoId == videoId);
    if (startIndex < 0) startIndex = 0;

    // Exact same path the in-app "play this playlist from this track" uses —
    // one queue, one engine, one playbackState shared with the phone UI.
    await customAction(
        'playAllFrom', {'items': items, 'startIndex': startIndex});
  }

  // ── customAction — internal command bus ───────────────────────────────────
  // All complex operations go through here (mirrors HarmonyMusic's pattern).

  @override
  Future<void> customAction(String name,
      [Map<String, dynamic>? extras]) async {
    switch (name) {

      // ── Play a song by queue index ──────────────────────────────────────
      case 'playByIndex':
        final songIndex = extras!['index'] as int;
        // Checked before it is stored: a bad currentIndex leaves Next and
        // auto-advance dead until another queue is started.
        if (songIndex < 0 || songIndex >= queue.value.length) break;
        currentIndex = songIndex;
        final request = _newRequest();
        // A retry of a song that stalled partway carries on from there.
        final startAt = extras['startAt'] as Duration? ??
            (extras['reset'] == true && currentSongUrl != null
                ? _engine.player.position
                : Duration.zero);
        final isNewUrl = extras['newUrl'] ?? false;
        final autoplay = extras['autoplay'] != false;
        if (!autoplay) _resumeAt = startAt;
        final song = queue.value[currentIndex];

        // A song became current — drop any user-queued items now behind it
        // (played or skipped past), keeping the user section == pending run.
        _queueMgr.pruneConsumed(queue.value, currentIndex);

        // Set phase BEFORE teardown awaits. _playList.clear() emits
        // ProcessingState.completed (just_audio treats an emptied
        // ConcatenatingAudioSource as "all consumed"). If we set phase
        // after, the canonical track-end listener fires on that spurious
        // completed and causes a double-advance.
        _engine.setPhase(PlaybackPhase.loading, reason: 'playByIndex start');

        // ── Stop current playback IMMEDIATELY so old song never bleeds ──
        // Pause + clear BEFORE the async URL fetch. Without this,
        // just_audio keeps playing the old source while we await
        // checkNGetUrl(), causing the old song to bleed briefly.
        // A song that hangs needs stop(): clearing its source may never finish.
        await (extras['reset'] == true
            ? _engine.player.stop()
            : _engine.player.pause());
        await _engine.clearForReload();
        currentSongUrl = null;
        playbackState.add(playbackState.value.copyWith(
          processingState: AudioProcessingState.loading,
          playing: false,
        ));
        mediaItem.add(song);

        // Fetch URL (cached or fresh) — now happens with player fully stopped
        final found = await _resolveOrRepair(song, request, newUrl: isNewUrl);
        // Guard: user may have skipped again while we were fetching
        if (request != _request) return;
        final track = found.item;
        final streamInfo = found.stream;

        if (!streamInfo.playable) {
          // Reached by Next or by the previous song ending: keep the music
          // going instead of stopping on a song that can never play.
          if (extras['skipRefused'] == true &&
              _skippedInARow < _maxSkippedInARow &&
              TrackRematchService.shouldRematch(streamInfo.lastStatus)) {
            final next = _getNextSongIndex();
            if (next != currentIndex) {
              _skippedInARow++;
              ActivityLog.add('Skipped a song YouTube refuses');
              Get.find<PlayerController>().notifySkipped(prettyTitle(song.title));
              await customAction(
                  'playByIndex', {'index': next, 'skipRefused': true});
              return;
            }
          }
          _failed(streamInfo,
              reason: 'playByIndex unplayable', quiet: !autoplay);
          return;
        }
        _skippedInARow = 0;

        currentSongUrl = track.extras!['url'] = streamInfo.audio!.url;
        await _engine.loadCurrent(_engine.createSource(track));
        if (request != _request) return;
        if (startAt > Duration.zero) {
          unawaited(_engine.player.seek(startAt).catchError((_) {}));
        }

        _engine.setPhase(PlaybackPhase.ready,
            reason: 'playByIndex source ready');
        playbackState
            .add(playbackState.value.copyWith(queueIndex: currentIndex));

        // Unconditional: the engine stores loudness even when normalization
        // is off, so toggling it mid-track applies the right gain at once.
        _engine.applyLoudness(streamInfo.audio!.loudnessDb);

        // Before play(), whose future only completes when the song ends or is
        // paused: after it, "the next song" was fetched once it was needed.
        _prefetchNext();
        if (!autoplay) {
          playbackState.add(playbackState.value
              .copyWith(processingState: AudioProcessingState.ready));
          break;
        }
        await _engine.player.play();
        if (request != _request) return;
        _engine.setPhase(PlaybackPhase.playing,
            reason: 'playByIndex playing');
        break;

      // ── Load a single song and play immediately ─────────────────────────
      case 'setSourceNPlay':
        var song = extras!['mediaItem'] as MediaItem;
        final request = _newRequest();
        _engine.setPhase(PlaybackPhase.loading,
            reason: 'setSourceNPlay start');
        currentIndex = 0;
        await _engine.clearForReload();
        currentSongUrl = null;
        mediaItem.add(song);
        queue.add([song]);
        _queueMgr.resetUserQueue(); // fresh single-song playback
        _queueMgr.onQueueReplaced([song], 0);

        final found = await _resolveOrRepair(song, request);
        if (request != _request) return;
        song = found.item;
        final streamInfo = found.stream;

        if (!streamInfo.playable) {
          _failed(streamInfo, reason: 'setSourceNPlay unplayable');
          return;
        }

        currentSongUrl = song.extras!['url'] = streamInfo.audio!.url;
        await _engine.loadCurrent(_engine.createSource(song));
        if (request != _request) return;
        _engine.setPhase(PlaybackPhase.ready,
            reason: 'setSourceNPlay source ready');

        // Unconditional: the engine stores loudness even when normalization
        // is off, so toggling it mid-track applies the right gain at once.
        _engine.applyLoudness(streamInfo.audio!.loudnessDb);

        _prefetchNext();
        await _engine.player.play();
        if (request != _request) return;
        _engine.setPhase(PlaybackPhase.playing,
            reason: 'setSourceNPlay playing');
        break;

      // ── Reorder queue ───────────────────────────────────────────────────
      case 'reorderQueue':
        final oldIndex = extras!['oldIndex'] as int;
        int newIndex = extras['newIndex'] as int;
        if (oldIndex < newIndex) newIndex--;
        final q = queue.value;
        final current = q[currentIndex];
        final item = q.removeAt(oldIndex);
        q.insert(newIndex, item);
        currentIndex = q.indexOf(current);
        queue.add(q);
        mediaItem.add(current);
        break;

      // ── Insert next in queue ────────────────────────────────────────────
      case 'addPlayNextItem':
        final song = extras!['mediaItem'] as MediaItem;
        final q = queue.value;
        q.insert(currentIndex + 1, song);
        queue.add(q);
        _queueMgr.onItemInsertedAfterCurrent(song.id);
        break;

      // ── User queue: "Add to queue" / "Play next" ────────────────────────
      // Both add to the USER SECTION, which always plays right after the
      // current song and ahead of the context/autoplay tail (and is exempt
      // from shuffle — see QueueManager). "Add to queue" appends to the end of
      // that section; "Play next" (playNext:true) inserts at its front.
      case 'addToUserQueue':
        final song = extras!['mediaItem'] as MediaItem;
        final playNext = extras['playNext'] == true;
        final q = queue.value;
        // If it's already pending in the user section, pull its stale copy so
        // the re-add moves it (matches QueueManager.onUserEnqueued's remove+add).
        if (_queueMgr.isUserQueued(song.id)) {
          final existing = q.indexWhere((m) => m.id == song.id);
          if (existing > currentIndex) q.removeAt(existing);
        }
        final pos = playNext
            ? (currentIndex + 1).clamp(0, q.length)
            : _queueMgr.userQueueInsertIndex(q, currentIndex);
        q.insert(pos, song);
        queue.add(q);
        _queueMgr.onUserEnqueued(song.id, front: playNext);
        break;

      // ── Clear all but current ───────────────────────────────────────────
      case 'clearQueue':
        customAction('reorderQueue',
            {'oldIndex': currentIndex, 'newIndex': 0});
        final q = queue.value;
        q.removeRange(1, q.length);
        queue.add(q);
        _queueMgr.onClearedExceptCurrent(q.first.id);
        _queueMgr.resetUserQueue();
        break;

      // ── Dismiss the player entirely ─────────────────────────────────────
      // Stops playback and tears the whole session down: empties the queue and
      // nulls the current media item so the mini-player disappears and the
      // screen reclaims the space. Playback resumes only when the user starts
      // something new. (PlayerController also clears the saved session so this
      // survives a restart.)
      case 'dismissPlayer':
        _newRequest(); // a song still loading must not start after this
        // pause() not stop() — see playAllFrom for why stop() bleeds the last
        // position into the next track. clearForReload() empties the source so
        // playback is silenced while the player stays alive (resetting the
        // timeline to 0 when the user next plays something).
        await _engine.player.pause();
        await _engine.clearForReload();
        _engine.setPhase(PlaybackPhase.idle, reason: 'dismissPlayer');
        currentSongUrl = null;
        currentIndex = 0;
        queue.add([]);
        _queueMgr.resetUserQueue();
        mediaItem.add(null);
        playbackState.add(playbackState.value.copyWith(
          processingState: AudioProcessingState.idle,
          playing: false,
        ));
        break;

      // ── Toggle loudness normalisation ───────────────────────────────────
      case 'toggleLoudnessNormalization':
        // Disabling reapplies the USER's volume; it must not jump to 100%.
        _engine.setNormalizationEnabled(extras!['enable'] as bool);
        Hive.box('AppPrefs').put(
            'loudnessNormalization', _engine.loudnessNormalizationEnabled);
        break;

      // ── Toggle queue loop ───────────────────────────────────────────────
      case 'toggleQueueLoop':
        _queueMgr.queueLoopEnabled = extras!['enable'] as bool;
        Hive.box('AppPrefs').put('queueLoopMode', _queueMgr.queueLoopEnabled);
        break;

      // ── Set volume (0–100) ──────────────────────────────────────────────
      case 'setVolume':
        // Slider is 0..100; the engine folds in the normalization gain.
        _engine.setUserVolume((extras!['value'] as num).toDouble());
        break;

      // ── Set playback rate ───────────────────────────────────────────────
      // Added for Podcast Mode, which offers 0.75×–2× (music has no speed UI
      // and never sends this). Purely additive: with no caller the engine
      // stays at just_audio's 1.0 default, so music playback is unchanged.
      // The podcast player resets this to 1.0 whenever a non-podcast item
      // becomes current, so a fast episode can't leave music playing fast.
      case 'setSpeed':
        final rate = (extras!['value'] as num).toDouble().clamp(0.25, 3.0);
        await _engine.player.setSpeed(rate);
        break;

      // ── Reload current track at the newly-selected quality ──────────────
      // Re-resolves the current song's URL against the updated qualityPref and
      // swaps the source in place, restoring playback position so the switch
      // feels seamless. No-op when nothing is loaded.
      case 'reloadCurrentQuality':
        if (currentIndex < 0 || currentIndex >= queue.value.length) break;
        final item = queue.value[currentIndex];
        final request = _newRequest();
        final wasPlaying = _engine.player.playing;
        final pos = _engine.player.position;

        await _engine.player.pause();
        await _engine.clearForReload();

        final streamInfo =
            await checkNGetUrl(item.id, generateNewUrl: true);

        // Guard: user may have skipped while we were fetching.
        if (request != _request) break;
        if (!streamInfo.playable || streamInfo.audio == null) {
          _engine.setPhase(PlaybackPhase.error,
              reason: 'reloadCurrentQuality unplayable');
          break;
        }

        currentSongUrl = item.extras!['url'] = streamInfo.audio!.url;
        await _engine.loadCurrent(_engine.createSource(item));
        await _engine.player.seek(pos);
        // Unconditional: the engine stores loudness even when normalization
        // is off, so toggling it mid-track applies the right gain at once.
        _engine.applyLoudness(streamInfo.audio!.loudnessDb);
        if (wasPlaying) await _engine.player.play();
        break;

      // ── Restore saved session on app start ─────────────────────────────
      case 'restoreSession':
        final items = extras!['items'] as List<MediaItem>;
        final restoreIndex = extras['index'] as int;
        final posMs = extras['positionMs'] as int? ?? 0;
        if (items.isEmpty) break;
        final request = _newRequest();
        _resumeAt = Duration(milliseconds: posMs);

        // Rebuild queue without playing yet
        queue.add(items);
        currentIndex = restoreIndex;
        // Restore the user section (ids still ahead of the restore point).
        final restoredUserIds =
            (extras['userQueue'] as List?)?.cast<String>() ?? const <String>[];
        _queueMgr.restoreUserQueue(restoredUserIds);
        _queueMgr.pruneConsumed(items, restoreIndex);
        _queueMgr.onQueueReplaced(items, restoreIndex);
        mediaItem.add(items[restoreIndex]);

        _engine.setPhase(PlaybackPhase.loading,
            reason: 'restoreSession start');
        playbackState.add(playbackState.value.copyWith(
          processingState: AudioProcessingState.loading,
        ));

        final restored = await _resolveOrRepair(items[restoreIndex], request);
        if (request != _request) return; // the user already chose something
        final restoreStream = restored.stream;
        if (!restoreStream.playable) {
          _failed(restoreStream,
              reason: 'restoreSession unplayable', quiet: true);
          break;
        }

        currentSongUrl =
            restored.item.extras!['url'] = restoreStream.audio!.url;
        await _engine.clearForReload();
        await _engine.loadCurrent(_engine.createSource(restored.item));
        if (request != _request) return;
        _engine.setPhase(PlaybackPhase.ready,
            reason: 'restoreSession source ready');
        playbackState.add(playbackState.value.copyWith(
          queueIndex: restoreIndex,
          processingState: AudioProcessingState.ready,
        ));
        // Seek to saved position but don't auto-play — user resumes manually
        await _engine.player.seek(Duration(milliseconds: posMs));
        _prefetchNext();
        break;

      // ── Replace queue with given items and play from index ─────────────
      case 'playAllFrom':
        final rawItems = extras!['items'] as List;
        final items = rawItems.cast<MediaItem>();
        if (items.isEmpty) break;
        final request = _newRequest();

        var startIndex = extras['startIndex'] as int? ?? 0;
        if (startIndex < 0 || startIndex >= items.length) {
          startIndex = 0;
        }

        // Set phase BEFORE teardown awaits (see playByIndex for rationale).
        _engine.setPhase(PlaybackPhase.loading,
            reason: 'playAllFrom start');

        // Reset queue state for ordered playback (clears shuffle, etc.)
        _queueMgr.reset();
        Hive.box('AppPrefs').put('shuffleMode', false);
        Get.find<PlayerController>().syncShuffleDisabled();

        // Pause (NOT stop) before clearing the source. stop() releases the
        // platform player and retains the last position; the subsequent
        // play() then resumes the NEW track from the OLD track's position
        // (or, if it overruns the shorter track, somewhere mid/ahead). pause()
        // keeps the player alive so clear()+add() resets the timeline to 0 —
        // the same pattern playByIndex/setSourceNPlay use without the bug.
        await _engine.player.pause();
        await _engine.clearForReload();
        currentSongUrl = null;

        queue.add(items);
        currentIndex = startIndex;
        var currentItem = items[startIndex];
        mediaItem.add(currentItem);
        playbackState.add(playbackState.value.copyWith(
          processingState: AudioProcessingState.loading,
          playing: false,
        ));

        final found = await _resolveOrRepair(currentItem, request);
        if (request != _request) return;
        currentItem = found.item;
        final streamInfo = found.stream;

        if (!streamInfo.playable) {
          _failed(streamInfo, reason: 'playAllFrom unplayable');
          break;
        }

        currentSongUrl = currentItem.extras!['url'] = streamInfo.audio!.url;
        await _engine.loadCurrent(_engine.createSource(currentItem));
        if (request != _request) return;

        _engine.setPhase(PlaybackPhase.ready,
            reason: 'playAllFrom source ready');
        playbackState.add(playbackState.value.copyWith(
          queueIndex: currentIndex,
          processingState: AudioProcessingState.ready,
        ));

        // Unconditional: the engine stores loudness even when normalization
        // is off, so toggling it mid-track applies the right gain at once.
        _engine.applyLoudness(streamInfo.audio!.loudnessDb);

        _prefetchNext();
        await _engine.player.play();
        if (request != _request) return;
        _engine.setPhase(PlaybackPhase.playing,
            reason: 'playAllFrom playing');
        break;

      // ── Replace queue with shuffled items and play ─────────────────────
      case 'playShuffled':
        final rawShuffleItems = extras!['items'] as List;
        final shuffleItems = rawShuffleItems.cast<MediaItem>();
        if (shuffleItems.isEmpty) break;
        final request = _newRequest();

        // Set phase BEFORE teardown awaits (see playByIndex for rationale).
        _engine.setPhase(PlaybackPhase.loading,
            reason: 'playShuffled start');

        // This is a one-shot shuffled queue; do not enable global shuffle mode.
        _queueMgr.reset();
        Hive.box('AppPrefs').put('shuffleMode', false);
        Get.find<PlayerController>().syncShuffleDisabled();

        // pause() not stop() — see playAllFrom for why stop() bleeds the
        // previous track's seek position into the new one.
        await _engine.player.pause();
        await _engine.clearForReload();
        currentSongUrl = null;

        queue.add(shuffleItems);
        currentIndex = 0;
        var firstItem = shuffleItems.first;
        mediaItem.add(firstItem);
        playbackState.add(playbackState.value.copyWith(
          processingState: AudioProcessingState.loading,
          playing: false,
        ));

        final found = await _resolveOrRepair(firstItem, request);
        if (request != _request) return;
        firstItem = found.item;
        final shuffleStream = found.stream;

        if (!shuffleStream.playable) {
          _failed(shuffleStream, reason: 'playShuffled unplayable');
          break;
        }

        currentSongUrl = firstItem.extras!['url'] = shuffleStream.audio!.url;
        await _engine.loadCurrent(_engine.createSource(firstItem));
        if (request != _request) return;

        _engine.setPhase(PlaybackPhase.ready,
            reason: 'playShuffled source ready');
        playbackState.add(playbackState.value.copyWith(
          queueIndex: currentIndex,
          processingState: AudioProcessingState.ready,
        ));

        // Unconditional: the engine stores loudness even when normalization
        // is off, so toggling it mid-track applies the right gain at once.
        _engine.applyLoudness(shuffleStream.audio!.loudnessDb);

        _prefetchNext();
        await _engine.player.play();
        if (request != _request) return;
        _engine.setPhase(PlaybackPhase.playing,
            reason: 'playShuffled playing');
        break;

      // ── Dispose ─────────────────────────────────────────────────────────
      case 'dispose':
        await _engine.dispose();
        super.stop();
        break;

      default:
        break;
    }
  }
}
