// controllers/player_controller.dart
import 'dart:async';
import 'dart:io' show Platform;
import 'package:audio_service/audio_service.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import '../services/activity_log.dart';
import '../services/audio_handler.dart';
import '../services/autoplay_orchestrator.dart';
import '../services/library_service.dart';
import '../services/listening_history_service.dart';
import '../services/loading_watchdog.dart';
import '../services/quality_prefs.dart';
import '../services/recommendation_service.dart';
import '../services/thumb_util.dart';
import '../shared/media_domain.dart';
import '../ui/app_theme.dart';
import '../ui/notices/playback_error.dart';

class ProgressBarState {
  final Duration current;
  final Duration buffered;
  final Duration total;
  const ProgressBarState({
    required this.current,
    required this.buffered,
    required this.total,
  });
}

enum PlayButtonState { paused, playing, loading }

class PlayerController extends GetxController {
  final AudioHandler audioHandler;
  PlayerController({required this.audioHandler});

  final currentSong        = Rxn<MediaItem>();
  final buttonState        = Rx<PlayButtonState>(PlayButtonState.paused);
  final progressBarState   = Rx<ProgressBarState>(
    const ProgressBarState(
      current: Duration.zero, buffered: Duration.zero, total: Duration.zero,
    ),
  );
  final errorMessage       = RxnString();
  final isLoopEnabled      = false.obs;
  final isShuffleEnabled   = false.obs;
  /// Normalized streaming-quality preference (1.0 = highest … 0.0 = data
  /// saver). Mapped onto each track's available formats at playback time.
  final qualityPref        = 1.0.obs;
  final isCurrentSongLiked = false.obs;
  final searchHistory      = <LibraryTrack>[].obs;
  final volume             = 100.0.obs;

  /// True on desktop platforms, where the in-app volume slider is shown and
  /// hardware-keyboard volume shortcuts are meaningful. On Android/iOS there
  /// is no volume UI, so the user volume must never be read from or written
  /// to Hive — otherwise a hardware keyboard/D-pad ArrowDown could silently
  /// lower playback volume forever with no in-app way to raise it back.
  final bool _isDesktop =
      Platform.isLinux || Platform.isWindows || Platform.isMacOS;

  /// Sleep timer: when set, the time at which playback auto-pauses (null = off).
  final sleepTimerEnd      = Rxn<DateTime>();
  Timer? _sleepTimer;

  /// Debounces the Hive write in [setVolume] — bound directly to
  /// Slider.onChanged, a single drag can fire 100+ times, so only the
  /// settled value is persisted. The audioHandler push and volume.value
  /// update stay synchronous; only the disk write is delayed.
  Timer? _volumeSaveTimer;

  /// Watermark-driven queue refill. Created in onInit, stopped in onClose.
  late final AutoplayOrchestrator _autoplay;

  late final _watchdog = LoadingWatchdog(() {
    ActivityLog.add('Still loading');
    showPlaybackError(
        'Your connection may be slow, or YouTube may not be answering.',
        title: 'This is taking a while',
        onRetry: retryCurrent);
  });

  @override
  void onInit() {
    _loadSearchHistory();

    audioHandler.mediaItem.listen((item) {
      if (item?.id != currentSong.value?.id) {
        _watchdog.cancel();
        if (item != null && buttonState.value == PlayButtonState.loading) {
          _watchdog.loading();
        }
      }
      currentSong.value = item;
      if (item != null) {
        isCurrentSongLiked.value = LibraryService.isLiked(item.id);
        // Podcast Mode shares this audio handler (there is only one per app),
        // so episodes flow through this listener too. They must NOT be folded
        // into music state: recording one would put it in the play counts
        // behind "Made For You", and saving one into the session would restore
        // an episode into the music queue on the next launch. Podcast Mode
        // keeps its own history and its own resume position. Music items never
        // carry the marker, so nothing below changes for music.
        if (!isPodcastItem(item)) {
          _saveSession();
          // Feed the listening-history store that powers the local "Made For
          // You" mixes (play counts + first/last played).
          ListeningHistoryService.record(item);
        }
      }
    });

    audioHandler.playbackState.listen((pbState) {
      final p = pbState.processingState;
      final PlayButtonState newButtonState;
      if (p == AudioProcessingState.loading ||
          p == AudioProcessingState.buffering) {
        newButtonState = PlayButtonState.loading;
      } else if (!pbState.playing) {
        newButtonState = PlayButtonState.paused;
      } else {
        newButtonState = PlayButtonState.playing;
      }
      buttonState.value = newButtonState;
      switch (newButtonState) {
        case PlayButtonState.loading:
          // The player also reports "loading" before anything was ever chosen.
          if (currentSong.value != null) _watchdog.loading();
        case PlayButtonState.paused:
          _watchdog.paused();
        case PlayButtonState.playing:
          _watchdog.cancel();
      }
    });

    AudioService.position.listen((pos) {
      final duration = currentSong.value?.duration ?? Duration.zero;
      final buffered = audioHandler.playbackState.value.bufferedPosition;
      progressBarState.value = ProgressBarState(
        current: pos, buffered: buffered, total: duration,
      );
    });

    qualityPref.value = readQualityPref();

    // The handler restores both modes itself; without this the buttons show
    // off while it shuffles or repeats.
    isLoopEnabled.value = Hive.box('AppPrefs').get('loopMode') == true;
    isShuffleEnabled.value = Hive.box('AppPrefs').get('shuffleMode') == true;

    // Restore the saved slider position and push it to the engine, so
    // playback starts at the user's level instead of always 100%. Desktop
    // only — non-desktop platforms have no volume UI and must stay at the
    // 100.0 default (see _isDesktop).
    if (_isDesktop) {
      final savedVolume = Hive.box('AppPrefs').get('userVolume');
      if (savedVolume is num) setVolume(savedVolume.toDouble());
    }

    // Watermark-driven autoplay refill. Started AFTER the queue listeners
    // above so its own queue listener sees the same events. The callback
    // routes through addToQueue so QueueManager bookkeeping stays in sync.
    _autoplay = AutoplayOrchestrator(
      audioHandler: audioHandler,
      onTracksReady: (tracks) async {
        for (final t in tracks) {
          await addToQueue(t.videoId,
              title: t.title,
              artist: t.artist,
              thumbnail: t.thumbnail,
              duration: t.durationValue);
        }
      },
    );
    _autoplay.start();

    Future.delayed(const Duration(milliseconds: 500), _restoreSession);

    super.onInit();
  }

  @override
  void onClose() {
    _autoplay.stop();
    _sleepTimer?.cancel();
    _volumeSaveTimer?.cancel();
    _watchdog.cancel();
    super.onClose();
  }

  // ── Playback controls ─────────────────────────────────────────────────────

  void play()  => audioHandler.play();
  void pause() => audioHandler.pause();
  void next()  => audioHandler.skipToNext();
  void prev()  => audioHandler.skipToPrevious();
  void seek(Duration pos) => audioHandler.seek(pos);

  /// The track that "next"/"previous" WOULD play, without changing anything —
  /// used to preview the neighbouring artwork (Now Playing swipe carousel).
  MediaItem? peekNext() => audioHandler is MyAudioHandler
      ? (audioHandler as MyAudioHandler).peekNextItem()
      : null;
  MediaItem? peekPrev() => audioHandler is MyAudioHandler
      ? (audioHandler as MyAudioHandler).peekPrevItem()
      : null;

  void toggleLoop() {
    isLoopEnabled.value = !isLoopEnabled.value;
    audioHandler.setRepeatMode(
      isLoopEnabled.value
          ? AudioServiceRepeatMode.one
          : AudioServiceRepeatMode.none,
    );
  }

  void toggleShuffle() {
    isShuffleEnabled.value = !isShuffleEnabled.value;
    audioHandler.setShuffleMode(
      isShuffleEnabled.value
          ? AudioServiceShuffleMode.all
          : AudioServiceShuffleMode.none,
    );
  }

  /// Called by the audio handler when it resets shuffle internally — e.g.
  /// playAllFrom / playShuffled replace the queue with ordered (or one-shot
  /// pre-shuffled) playback and turn the engine's shuffle mode off. Without
  /// this the UI toggle would stay lit while the engine plays in order.
  void syncShuffleDisabled() {
    if (!isShuffleEnabled.value) return;
    isShuffleEnabled.value = false;
  }

  /// Quality options for the currently-playing track, labelled by tier and
  /// annotated with bitrate + codec. Empty when nothing is loaded or the song
  /// hasn't resolved a stream yet (e.g. offline-only with no cached formats).
  List<QualityOption> currentQualityOptions() {
    final song = currentSong.value;
    if (song == null) return const [];
    return qualityOptionsFor(cachedFormatsFor(song.id), qualityPref.value);
  }

  /// Short label for the current selection, for the settings row trailing text.
  String currentQualityLabel() {
    for (final o in currentQualityOptions()) {
      if (o.selected) return o.label;
    }
    final p = qualityPref.value;
    return p >= 0.99 ? 'High' : (p <= 0.01 ? 'Data saver' : 'Medium');
  }

  /// Apply a new quality tier: persist it and reload the current track in place
  /// (per the user's "apply immediately" choice) so the switch is audible now.
  void setQuality(double pref) {
    qualityPref.value = pref;
    writeQualityPref(pref);
    audioHandler.customAction('reloadCurrentQuality');
  }

  void clearQueue() => audioHandler.customAction('clearQueue');

  /// Dismiss the player: stops playback and clears the whole session so the
  /// mini-player disappears (the user swiped it away to reclaim screen space).
  /// Playback resumes only when they start something new. Also drops the saved
  /// session and any sleep timer so nothing restores it later.
  void dismissPlayer() {
    // Hide the mini-player this frame (the MiniPlayer's AnimatedSwitcher then
    // animates it out). The audio_handler action below also emits a null
    // mediaItem, which re-sets this to null — idempotent.
    currentSong.value = null;
    _sleepTimer?.cancel();
    sleepTimerEnd.value = null;
    audioHandler.customAction('dismissPlayer');
    Hive.box('AppPrefs').delete('session');
  }

  // ── Volume ────────────────────────────────────────────────────────────────

  void setVolume(double v) {
    // Double literal bounds — num.clamp returns whichever limit it hits, so
    // int bounds here would hand RxDouble.value an int and crash it.
    volume.value = v.clamp(0.0, 100.0);
    audioHandler.customAction('setVolume', {'value': volume.value.round()});

    // Persist so the level survives a restart (it used to reset to 100%).
    // Desktop only — see _isDesktop. Debounced: this is bound directly to
    // Slider.onChanged, so a single drag can fire 100+ times/sec; only the
    // settled value needs to reach disk.
    if (!_isDesktop) return;
    _volumeSaveTimer?.cancel();
    _volumeSaveTimer = Timer(const Duration(milliseconds: 400), () {
      Hive.box('AppPrefs').put('userVolume', volume.value);
    });
  }

  // ── Sleep timer ───────────────────────────────────────────────────────────

  void setSleepTimer(Duration d) {
    _sleepTimer?.cancel();
    sleepTimerEnd.value = DateTime.now().add(d);
    _sleepTimer = Timer(d, () {
      pause();
      sleepTimerEnd.value = null;
      _sleepTimer = null;
    });
  }

  void cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    sleepTimerEnd.value = null;
  }

  // ── Core play methods ─────────────────────────────────────────────────────

  /// Build the MediaItem the audio handler expects (hi-res art for the
  /// notification; `extras.url` filled in lazily at play time).
  MediaItem _mediaItemFor(
    String videoId, {
    String? title,
    String? artist,
    String? thumbnail,
    Duration? duration,
  }) =>
      MediaItem(
        id: videoId,
        title: title ?? videoId,
        artist: artist,
        artUri: _hiResArt(thumbnail),
        duration: duration,
        extras: {'url': ''},
      );

  Future<void> playVideoId(
    String videoId, {
    String? title,
    String? artist,
    String? thumbnail,
    Duration? duration,
  }) async {
    errorMessage.value = null;
    await audioHandler.customAction('setSourceNPlay', {
      'mediaItem': _mediaItemFor(videoId,
          title: title, artist: artist, thumbnail: thumbnail, duration: duration)
    });
  }

  /// Append to the AUTOPLAY tail (end of the queue). Used by the recommendation
  /// engine (playWithRecommendations + AutoplayOrchestrator) — NOT the user's
  /// "Add to queue" action, which is [addToUserQueue].
  Future<void> addToQueue(
    String videoId, {
    String? title,
    String? artist,
    String? thumbnail,
    Duration? duration,
  }) async {
    await audioHandler.addQueueItem(_mediaItemFor(videoId,
        title: title, artist: artist, thumbnail: thumbnail, duration: duration));
  }

  /// User action "Add to queue": append to the end of the user queue — plays
  /// after the current song and any already-queued songs, ahead of the rest of
  /// the context/autoplay queue. Never interrupts the current track.
  Future<void> addToUserQueue(
    String videoId, {
    String? title,
    String? artist,
    String? thumbnail,
    Duration? duration,
  }) async {
    await audioHandler.customAction('addToUserQueue', {
      'mediaItem': _mediaItemFor(videoId,
          title: title, artist: artist, thumbnail: thumbnail, duration: duration)
    });
  }

  /// User action "Play next": insert at the FRONT of the user queue so it plays
  /// immediately after the current song. Never interrupts the current track.
  Future<void> playNext(
    String videoId, {
    String? title,
    String? artist,
    String? thumbnail,
    Duration? duration,
  }) async {
    await audioHandler.customAction('addToUserQueue', {
      'mediaItem': _mediaItemFor(videoId,
          title: title, artist: artist, thumbnail: thumbnail, duration: duration),
      'playNext': true,
    });
  }

  Future<void> playWithRecommendations(
    String videoId, {
    String? title,
    String? artist,
    String? thumbnail,
    Duration? duration,
  }) async {
    // Kick off rec fetch BEFORE awaiting URL resolution so the queue
    // populates in parallel with playback start, not serially after it.
    // Without this, the queue stays at length 1 for as long as the URL
    // fetch takes — meaning "next" early in playback finds no next song
    // and seek-zero-pauses the current track (user-visible: replay).
    final recsFuture = RecommendationService.getRecommendations(videoId);

    await playVideoId(videoId,
        title: title, artist: artist, thumbnail: thumbnail, duration: duration);

    recsFuture.then((recs) {
      // If the user already navigated away to a different song, don't
      // pollute the new queue with stale recommendations.
      if (currentSong.value?.id != videoId) return;
      for (final r in recs) {
        addToQueue(r.videoId,
            title: r.title,
            artist: r.artist,
            thumbnail: r.thumbnail,
            duration: r.durationValue);
      }
    });
  }

  Future<void> playAllMedia(List<MediaItem> items, {int startIndex = 0}) async {
    if (items.isEmpty) return;
    final clampedIndex = startIndex.clamp(0, items.length - 1);
    await audioHandler.customAction('playAllFrom', {
      'items': items,
      'startIndex': clampedIndex,
    });
  }

  Future<void> playShuffledMedia(List<MediaItem> items) async {
    if (items.isEmpty) return;
    // Randomize once before queue creation. The audio handler's
    // 'playShuffled' action plays this list in the given order and leaves
    // queue-level shuffle mode off, so later recommendation appends are
    // never reshuffled.
    final shuffled = List<MediaItem>.from(items)..shuffle();
    await audioHandler.customAction('playShuffled', {'items': shuffled});
  }

  // ── Like / Unlike ─────────────────────────────────────────────────────────

  void toggleLike() {
    final song = currentSong.value;
    if (song == null) return;
    final track = LibraryTrack(
      videoId: song.id,
      title: song.title,
      artist: song.artist ?? '',
      thumbnail: song.artUri?.toString() ?? '',
      duration: song.duration != null ? _fmtDuration(song.duration!) : '',
    );
    LibraryService.toggleLike(track);
    isCurrentSongLiked.value = LibraryService.isLiked(song.id);
  }

  // ── Search History ────────────────────────────────────────────────────────

  void addToSearchHistory(LibraryTrack track) {
    final list = List<LibraryTrack>.from(searchHistory);
    list.removeWhere((t) => t.videoId == track.videoId);
    list.insert(0, track);
    if (list.length > 10) list.removeLast();
    searchHistory.assignAll(list);
    _saveSearchHistory();
  }

  void clearSearchHistory() {
    searchHistory.clear();
    _saveSearchHistory();
  }

  void _loadSearchHistory() {
    final raw = Hive.box('AppPrefs').get('searchHistory', defaultValue: []) as List;
    searchHistory.assignAll(
      raw.map((e) => LibraryTrack.fromMap(Map.from(e))).toList(),
    );
  }

  void _saveSearchHistory() {
    Hive.box('AppPrefs').put(
      'searchHistory',
      searchHistory.map((t) => t.toMap()).toList(),
    );
  }

  // ── Session Save / Restore ────────────────────────────────────────────────

  void _saveSession() {
    try {
      final q   = audioHandler.queue.value;
      final handler = audioHandler;
      // Not playbackState.queueIndex: that is still empty while a session is
      // being restored, which saved the first song as the current one.
      final idx = handler is MyAudioHandler && handler.currentIndex is int
          ? handler.currentIndex as int
          : handler.playbackState.value.queueIndex ?? 0;
      final pos = progressBarState.value.current.inMilliseconds;
      if (q.isEmpty) return;
      // Persist the user-queue section so the Current → User → Context →
      // Autoplay ordering (and correct future inserts) survives a restart.
      final userQueue = audioHandler is MyAudioHandler
          ? (audioHandler as MyAudioHandler).userQueuedIds
          : const <String>[];
      Hive.box('AppPrefs').put('session', {
        'queue': q.map((m) => {
          'id':       m.id,
          'title':    m.title,
          'artist':   m.artist ?? '',
          'artUri':   m.artUri?.toString() ?? '',
          'duration': m.duration?.inMilliseconds ?? 0,
        }).toList(),
        'index': idx,
        'position': pos,
        'userQueue': userQueue,
      });
    } catch (_) {}
  }

  Future<void> _restoreSession() async {
    try {
      // The app was closed on a podcast episode: Podcast Mode restores that
      // instead. Without this, both restores race for the one shared engine
      // and the last MUSIC queue wins, replacing the episode the user was in.
      // The music session stays saved on disk, untouched, for next time.
      if (LastPlaybackDomain.isPodcast) return;
      final saved = Hive.box('AppPrefs').get('session');
      if (saved == null || saved is! Map) return;
      final rawQueue = saved['queue'] as List? ?? [];
      if (rawQueue.isEmpty) return;
      final items = rawQueue.map<MediaItem>((m) => MediaItem(
        id: m['id'] ?? '',
        title: m['title'] ?? '',
        artist: m['artist'],
        artUri: (m['artUri'] as String).isNotEmpty
            ? Uri.tryParse(m['artUri'])
            : null,
        duration: Duration(milliseconds: m['duration'] as int? ?? 0),
        extras: {'url': ''},
      )).where((m) => m.id.isNotEmpty).toList();

      if (items.isEmpty) return;

      final index = (saved['index'] as int? ?? 0).clamp(0, items.length - 1);
      final posMs = saved['position'] as int? ?? 0;
      final userQueue =
          (saved['userQueue'] as List?)?.cast<String>() ?? const <String>[];

      await audioHandler.customAction('restoreSession', {
        'items': items,
        'index': index,
        'positionMs': posMs,
        'userQueue': userQueue,
      });
    } catch (_) {}
  }

  /// [canRetry] is false when YouTube refuses the song itself.
  void notifyError(String msg, {bool canRetry = true}) {
    errorMessage.value = msg;
    // Surface the failure to the user — otherwise an unplayable song just
    // stops with no explanation. (e.g. YouTube reports the source video as
    // unavailable / removed / region-locked.)
    final text = msg.trim().isEmpty ? 'Try again in a moment.' : msg;
    ActivityLog.add('Showed an error: $text');
    showPlaybackError(text,
        title: canRetry
            ? "This song won't play right now"
            : "This song can't be played",
        onRetry: canRetry ? retryCurrent : null);
  }

  /// The queue moved past a song YouTube refuses.
  void notifySkipped(String title) {
    if (Get.context == null) return;
    Get.snackbar('Skipped a song', "YouTube won't let Gravity play “$title”",
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: AppColors.card,
        colorText: AppColors.white,
        duration: const Duration(seconds: 3));
  }

  /// Play the current song again, from the same point, with a freshly resolved
  /// link.
  void retryCurrent() {
    final handler = audioHandler;
    if (handler is! MyAudioHandler) return;
    final index = handler.currentIndex;
    if (index is! int || index < 0 || index >= handler.queue.value.length) {
      return;
    }
    ActivityLog.add('Tapped Try again');
    handler.customAction('playByIndex', {
      'index': index,
      'newUrl': true,
      'reset': true,
    });
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  /// Upgrades a (typically 96px) thumbnail URL to a high-res artwork URL for
  /// the MediaItem's artUri, which drives the media notification / lockscreen
  /// art. Display surfaces (mini-player, lists) downsize this again via
  /// ThumbUtil, so the larger URL costs nothing extra where small art is shown.
  Uri? _hiResArt(String? thumbnail) {
    if (thumbnail == null || thumbnail.isEmpty) return null;
    return Uri.tryParse(ThumbUtil.get(thumbnail, ThumbnailSize.art));
  }

  String _fmtDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}