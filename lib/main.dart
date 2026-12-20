// main.dart
import 'dart:io' show File, Platform;

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:audio_service_mpris/audio_service_mpris.dart';
import 'services/app_paths.dart';
import 'services/cloud/auth_service.dart';
import 'services/cloud/sync_service.dart';
import 'controllers/download_controller.dart';
import 'controllers/audio_effects_controller.dart';
import 'controllers/import_controller.dart';
import 'controllers/lyrics_controller.dart';
import 'controllers/player_controller.dart';
import 'controllers/playlist_download_controller.dart';
import 'controllers/status_controller.dart';
import 'controllers/update_controller.dart';
import 'podcast/controllers/podcast_library_controller.dart';
import 'podcast/controllers/podcast_mode_controller.dart';
import 'podcast/controllers/podcast_player_controller.dart';
import 'podcast/services/podcast_prefs.dart';
import 'shared/media_domain.dart';
import 'services/activity_log.dart';
import 'services/audio_handler.dart';
import 'services/battery_optimization.dart';
import 'services/heartbeat_service.dart';
import 'services/notification_service.dart';
import 'ui/app_theme.dart';
import 'ui/notices/notification_prompt.dart';
import 'ui/shell/app_shortcuts.dart';
import 'ui/shell/root_shell.dart';
import 'ui/theme/dynamic_color_controller.dart';
import 'ui/theme/motion.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // ── Desktop playback backend ──────────────────────────────────────────────
  // just_audio has no native Linux/Windows implementation; media_kit (libmpv)
  // provides one. Self-guards by platform (no-op on Android/iOS), but the
  // explicit guard keeps intent clear. Must run before any AudioPlayer is
  // constructed (i.e. before initAudioService()).
  if (Platform.isLinux || Platform.isWindows) {
    // media_kit runs libmpv with `cache-on-disk=yes` hardcoded, whose on-disk
    // cache lives in $XDG_CACHE_HOME/mpv (~/.cache/mpv). The embedded libmpv
    // does NOT create that directory itself (unlike the mpv CLI), so when it's
    // missing mpv logs "Failed to create file cache" and the subsequent
    // seek(0) fails — which breaks skip/auto-advance/loop. Pre-create it.
    ensureMpvCacheDir();
    JustAudioMediaKit.ensureInitialized();
  }

  // ── Linux MPRIS system integration ────────────────────────────────────────
  // Registers audio_service's Linux platform (media keys, lock screen, system
  // media widget). Synchronous, and MUST be called before AudioService.init().
  // canControl must be true or the per-action flags are forced false.
  if (Platform.isLinux) {
    AudioServiceMpris.init(
      dBusName: 'gravity_music',
      identity: 'Gravity Music',
      // Links MPRIS to the installed .desktop entry so system media widgets
      // show the app icon/name. Matches the GTK application-id and the
      // installed desktop file basename (com.example.saraharmony.desktop).
      desktopEntry: 'com.example.saraharmony',
      canControl: true,
      canPlay: true,
      canPause: true,
      canGoNext: true,
      canGoPrevious: true,
    );
  }

  // ── Hive init (same boxes as HarmonyMusic) ────────────────────────────────
  // Hive.initFlutter() resolves its path via getApplicationDocumentsDirectory(),
  // which throws on Linux desktop (xdg-user-dir). Init explicitly from the
  // platform-correct base dir instead — on mobile this is the documents dir,
  // identical to initFlutter()'s behaviour.
  final dataDir = (await appDataDirectory()).path;
  ActivityLog.persistTo(File('$dataDir/activity_log.json'));
  Hive.init(dataDir);
  // Open boxes in parallel — they're independent, so awaiting them one at a
  // time just serialises disk IO on the cold-start critical path.
  await Future.wait([
    Hive.openBox('AppPrefs'),
    Hive.openBox('SongsUrlCache'),
    Hive.openBox('LibraryBox'),
    Hive.openBox('CacheBox'),
    Hive.openBox('DownloadsBox'),
    Hive.openBox('ListeningHistory'),
    // ── Podcast Mode (additive) ──
    // Three NEW boxes, opened alongside the existing ones. Nothing here reads
    // or writes the music boxes above, so an install that never opens Podcast
    // Mode simply has three empty boxes and behaves exactly as before.
    Hive.openBox('PodcastBox'),      // following, saved, downloads, prefs, mode
    Hive.openBox('PodcastHistory'),  // per-episode progress + per-show stats
    Hive.openBox('PodcastCache'),    // TTL'd show pages / discover feed
  ]);

  // ── Register audio handler (same as HarmonyMusic) ─────────────────────────
  final audioHandler = await initAudioService();

  // ── Register PlayerController as GetX dependency ──────────────────────────
  Get.put(PlayerController(audioHandler: audioHandler));
  final lyricsController = Get.put(LyricsController());

  // Equalizer + mono state and persistence. Registered after the audio handler
  // so the first apply has a player to talk to where one already exists.
  final audioEffectsController = Get.put(AudioEffectsController());

  // Drives the artwork → accent/base color theming used across the UI.
  Get.put(DynamicColorController());

  // Offline downloads (file persistence + reactive progress/list).
  Get.put(DownloadController());

  // Background playlist import (non-blocking; renders placeholder tiles in
  // the Library while imports resolve).
  Get.put(ImportController());

  // Background playlist offline downloads (separate from the per-track
  // Downloads tab; drives the tile download badges).
  Get.put(PlaylistDownloadController());

  // Anonymous "listening now" heartbeat for the website stats. Sends only a
  // random UUID + platform + app version, and only while music is actively
  // playing (observes PlayerController.buttonState — no extra listeners).
  Get.put(HeartbeatService());

  // In-app updater (GitHub Releases). Registered here so Settings can find it;
  // the actual startup check runs post-first-frame below.
  Get.put(UpdateController());

  // Service messages from the maintainer (docs/status.json), shown on Home.
  Get.put(StatusController());

  // ── Podcast Mode ──────────────────────────────────────────────────────────
  // Registered eagerly (not lazily) for two reasons: RootShell reads the mode
  // on its FIRST frame, and PodcastPlayerController must be subscribed to the
  // audio handler before any episode can start — including one restored from
  // a previous session. All three are cheap: they read a few Hive keys and
  // attach stream listeners. Nothing music-side is aware of them.
  Get.put(PodcastModeController());
  Get.put(PodcastPlayerController(audioHandler: audioHandler));
  Get.put(PodcastLibraryController());

// Listen to song changes and auto-fetch lyrics
ever(Get.find<PlayerController>().currentSong, (song) {
  // Skipped for podcast episodes: lyrics are a music feature, and looking one
  // up for an episode is a guaranteed-miss network call that would also leave
  // podcast metadata sitting in the music lyrics controller.
  if (song != null && !isPodcastItem(song)) {
    lyricsController.fetchLyrics(
      trackId:      song.id,
      title:        song.title,
      artist:       song.artist ?? '',
      thumbnailUrl: song.artUri?.toString(),
    );
  }
});

// Both backends keep their equalizer settings across tracks, but neither's
// underlying platform player exists yet at the points where we'd like to
// apply them, so the settings have nowhere to land. On desktop,
// PlaybackEngine.init() never calls setAudioSource, so just_audio's native
// platform (and MediaKitPlayer with it) is only created by the FIRST
// loadCurrent() — and audio_handler.dart's mediaItem.add(song) (which drives
// the hook below) runs BEFORE that loadCurrent() call on both the normal
// play path and restoreSession. So on cold start this hook alone finds no
// player and reapply() is a no-op for track 1. The player can also be torn
// down and recreated mid-session (e.g. AudioPlayer.stop() during
// playback-error recovery), silently dropping the chain again. Android has
// the same shape of problem for a different reason: just_audio can't report
// the device equalizer's bands until the effect activates with the platform
// player, so a pre-playback apply times out and defers. The second worker
// below (on buttonState reaching `playing`) re-asserts once playback has
// actually started, i.e. once the player is guaranteed to exist — between
// the two hooks the settings always land. Reapplying is idempotent and
// cheap, so firing on every track change AND every play is fine.
ever(Get.find<PlayerController>().currentSong,
    (_) => audioEffectsController.reapply());
ever(Get.find<PlayerController>().buttonState, (state) {
  if (state == PlayButtonState.playing) audioEffectsController.reapply();
});

// Steps for the activity log attached to reports: states only, never which
// song (see services/activity_log.dart).
ever(Get.find<PlayerController>().currentSong, (song) {
  if (song != null) {
    ActivityLog.add(isPodcastItem(song) ? 'Episode selected' : 'Song selected');
  }
});
ever(Get.find<PlayerController>().buttonState, (state) {
  ActivityLog.add(switch (state) {
    PlayButtonState.loading => 'Loading',
    PlayButtonState.playing => 'Playing',
    PlayButtonState.paused => 'Not playing',
  });
});
final presentError = FlutterError.onError;
FlutterError.onError = (details) {
  ActivityLog.add('App error: ${details.exception.runtimeType}');
  presentError?.call(details);
};

  runApp(const YTPlayerApp());

  // Post-first-frame startup work — everything here is kept OFF the cold-start
  // critical path so the UI paints as soon as possible.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    // One-time prompt (Android) to exempt the app from battery optimization,
    // so Doze doesn't freeze the process / cut network and stall background
    // playback while the screen is off. The system dialog appears over a
    // rendered UI.
    // Read first: the prompt marks itself as shown. A new install gets one
    // question on its first launch; the notification one waits for the next.
    final firstLaunch = !BatteryOptimization.wasPrompted;
    BatteryOptimization.maybePrompt();

    // Optional cloud sync (Supabase). Initialised AFTER the first frame so the
    // network/disk cost of Supabase.initialize() (including a possible token
    // refresh for signed-in users) never delays cold start. The app is fully
    // usable offline meanwhile. SyncService must be registered only AFTER init
    // completes — it early-returns if Supabase isn't ready — and the Library
    // account row already guards on Get.isRegistered<SyncService>().
    if (cloudSyncConfigured) {
      AuthService.init().then((_) {
        if (!Get.isRegistered<SyncService>()) Get.put(SyncService());
      });
    }

    // Silent GitHub update check (Android only). Non-blocking; shows the update
    // dialog at most once per launch if a newer, non-skipped version exists.
    final updates = Get.find<UpdateController>();
    NotificationService.takeLaunchAction().then((action) => action == 'update'
        ? updates.openFromNotification()
        : updates.checkOnStartup());
    NotificationService.onTapped((action) {
      if (action == 'update') updates.openFromNotification();
      if (action == 'status') {
        // Podcast Mode's home has no message card.
        Get.find<PodcastModeController>().switchTo(AppMode.music);
        StatusController.to.openFromNotification();
      }
    });
    NotificationService.configure();

    Get.find<StatusController>().start();

    // After the restored song has had the connection to itself.
    Future.delayed(const Duration(seconds: 5),
        Get.find<PlaylistDownloadController>().resumeUnfinished);
    if (!firstLaunch) maybeAskForNotifications();
  });
}

class YTPlayerApp extends StatelessWidget {
  const YTPlayerApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.canvas,
      brightness: Brightness.dark,
    ).copyWith(
      surface: AppColors.canvas,
      // Stock Material widgets (dialogs, TextButtons, text fields, progress
      // indicators, snackbar actions) read these. Seeding from the canvas
      // alone left them a default lavender that's off the v2 palette.
      primary: AppColors.accent,
      onPrimary: AppColors.onAccent,
      secondary: AppColors.accent,
      onSecondary: AppColors.onAccent,
      surfaceContainerHigh: AppColors.card,
      surfaceContainerHighest: AppColors.surfaceSelected,
    );

    return GetMaterialApp(
      title: 'Gravity Music',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: scheme,
        scaffoldBackgroundColor: AppColors.canvas,
        textTheme: GoogleFonts.interTextTheme(ThemeData.dark().textTheme),
        sliderTheme: const SliderThemeData(
          trackShape: RoundedRectSliderTrackShape(),
        ),
        // Replace the stock platform (Android zoom) page transition with a
        // calm fade-through so all navigation shares one continuous language.
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: {
            TargetPlatform.android: FadeThroughPageTransitionsBuilder(),
            TargetPlatform.iOS: FadeThroughPageTransitionsBuilder(),
            TargetPlatform.fuchsia: FadeThroughPageTransitionsBuilder(),
            TargetPlatform.linux: FadeThroughPageTransitionsBuilder(),
            TargetPlatform.macOS: FadeThroughPageTransitionsBuilder(),
            TargetPlatform.windows: FadeThroughPageTransitionsBuilder(),
          },
        ),
        useMaterial3: true,
      ),
      // Mounts the global keyboard shortcuts ABOVE the root Navigator, so they
      // resolve on every route — including pushed full-screen ones (Now
      // Playing, Album/Mix detail). Previously they lived inside DesktopShell,
      // below the Navigator, and never fired on a pushed route.
      builder: (context, child) =>
          AppShortcuts(child: child ?? const SizedBox.shrink()),
      home: const RootShell(),
    );
  }
}