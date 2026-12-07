// ui/widgets/mini_player.dart
//
// Persistent floating glass mini-player (v2 design). A 64px neutral glass card
// 8px above the floating nav: 48px art, then title + artist left-aligned right
// next to it, play/pause + next on the right, and a 2px coral progress line
// inside the bottom edge. Tapping expands to NowPlayingScreen via a
// shared-element Hero on the artwork. Drives the existing PlayerController.
//
// Motion notes:
//   • The bar fades + slides in/out when playback starts/stops (AnimatedSwitcher).
//   • Artwork and title cross-fade on track change (keyed AnimatedSwitchers).
//   • The progress line interpolates between position ticks (TweenAnimationBuilder)
//     so it glides instead of stepping.
//   • Rebuilds are isolated: the outer Obx watches only the song, a nested Obx
//     watches only progress, and the transport button watches only buttonState —
//     so a position tick repaints a 2px line, not the whole bar.

import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/player_controller.dart';
import '../../services/thumb_util.dart';
import '../app_theme.dart';
import '../now_playing/now_playing_screen.dart';
import '../shell/floating_nav_bar.dart' show kDockInset;
import '../theme/glass.dart';
import '../theme/motion.dart';
import '../ui_helpers.dart';

/// Wraps a pushed full-screen route's body with the floating mini-player
/// docked at the bottom. The root dock (RootShell) is covered by pushed
/// routes, so detail screens (playlist, liked, downloads, mixes) re-dock one
/// here for continuity. Content should reserve ~96px of bottom padding.
class ScreenWithMiniPlayer extends StatefulWidget {
  final Widget child;

  /// Shrink [child] so it ends above the mini-player instead of scrolling
  /// underneath it.
  ///
  /// Needed by screens with a reorderable list: SliverReorderableList starts
  /// auto-scrolling only when the dragged row nears the edge of its
  /// *Scrollable*, and by default that edge is the bottom of the screen — so a
  /// row could be dragged down behind the mini-player and get stuck there
  /// instead of scrolling the list. Reserving the space moves the scroll
  /// viewport's edge up to the top of the mini-player, so auto-scroll kicks in
  /// exactly where the row would otherwise disappear.
  ///
  /// Screens that opt in must NOT also append a trailing spacer sliver, or the
  /// gap is counted twice.
  final bool reserveSpace;

  const ScreenWithMiniPlayer({
    super.key,
    required this.child,
    this.reserveSpace = false,
  });

  @override
  State<ScreenWithMiniPlayer> createState() => _ScreenWithMiniPlayerState();
}

class _ScreenWithMiniPlayerState extends State<ScreenWithMiniPlayer> {
  final GlobalKey _dockKey = GlobalKey();

  /// Live height of the mini-player, including its safe-area padding. Measured
  /// rather than hardcoded because the bar animates in and out (and is absent
  /// entirely when nothing is playing), so any constant would be wrong most of
  /// the time.
  double _dockHeight = 0;

  void _measure() {
    if (!widget.reserveSpace) return;
    final h = _dockKey.currentContext?.size?.height ?? 0;
    if ((h - _dockHeight).abs() > 0.5 && mounted) {
      setState(() => _dockHeight = h);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.reserveSpace) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    }
    return Stack(
      children: [
        widget.reserveSpace
            ? Padding(
                padding: EdgeInsets.only(bottom: _dockHeight),
                child: widget.child,
              )
            : widget.child,
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          // The bar resizes as it animates in/out; SizeChangedLayoutNotifier
          // tells us each time so the reserved space tracks it.
          child: NotificationListener<SizeChangedLayoutNotification>(
            onNotification: (_) {
              WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
              return false;
            },
            child: SizeChangedLayoutNotifier(
              child: SafeArea(
                key: _dockKey,
                top: false,
                child: const Padding(
                  padding: EdgeInsets.only(bottom: kDockInset),
                  child: MiniPlayer(),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PlayerController>();

    return AnimatedSwitcher(
      duration: AppMotion.standard,
      switchInCurve: AppMotion.standardCurve,
      switchOutCurve: AppMotion.standardCurve,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SizeTransition(
          sizeFactor: anim,
          axisAlignment: -1,
          child: child,
        ),
      ),
      // Outer Obx watches ONLY the song, so track ticks don't rebuild this.
      child: Obx(() {
        final song = pc.currentSong.value;
        if (song == null) return const SizedBox.shrink(key: ValueKey('mp-empty'));
        return KeyedSubtree(
          key: const ValueKey('mp-bar'),
          child: _Bar(pc: pc, song: song),
        );
      }),
    );
  }
}

class _Bar extends StatefulWidget {
  final PlayerController pc;
  final MediaItem song;
  const _Bar({required this.pc, required this.song});

  @override
  State<_Bar> createState() => _BarState();
}

class _BarState extends State<_Bar> with SingleTickerProviderStateMixin {
  // Live horizontal offset while the user swipes the bar right to dismiss it.
  // A ValueNotifier (not setState) so each drag frame only repaints the
  // Transform/Opacity layer — the glass bar underneath is built once and reused
  // (setState here would re-blur the BackdropFilter ~60×/sec).
  final ValueNotifier<double> _dragX = ValueNotifier(0);
  late final AnimationController _slide = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 260));

  @override
  void dispose() {
    _slide.dispose();
    _dragX.dispose();
    super.dispose();
  }

  void _onDragUpdate(DragUpdateDetails d) {
    _dragX.value = (_dragX.value + d.delta.dx).clamp(0.0, double.infinity);
  }

  void _onDragEnd(DragEndDetails d) {
    final width = context.size?.width ?? MediaQuery.sizeOf(context).width;
    final velocity = d.primaryVelocity ?? 0;
    // Commit the dismissal when dragged a third of the way across or flung to
    // the right; otherwise spring the bar back to rest.
    if (_dragX.value > width * 0.33 || velocity > 700) {
      _animate(_dragX.value, width + 48, then: widget.pc.dismissPlayer);
    } else {
      _animate(_dragX.value, 0);
    }
  }

  void _animate(double from, double to, {VoidCallback? then}) {
    _slide.reset();
    final tween = Tween(begin: from, end: to)
        .animate(CurvedAnimation(parent: _slide, curve: Curves.easeOutCubic));
    void tick() => _dragX.value = tween.value;
    tween.addListener(tick);
    _slide.forward().whenComplete(() {
      tween.removeListener(tick);
      then?.call();
    });
  }

  @override
  Widget build(BuildContext context) {
    final pc = widget.pc;
    final song = widget.song;
    final art = sizedThumb(song.artUri?.toString(), ThumbnailSize.micro);
    final width = MediaQuery.sizeOf(context).width;

    return ValueListenableBuilder<double>(
      valueListenable: _dragX,
      builder: (context, dx, child) {
        // Fade the bar out as it slides away; fully opaque at rest.
        final opacity = (1.0 - (dx / width)).clamp(0.0, 1.0);
        return Transform.translate(
          offset: Offset(dx, 0),
          child: Opacity(opacity: opacity, child: child),
        );
      },
      child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: kDockInset),
      child: GestureDetector(
        onTap: () => _openNowPlaying(context),
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) < -100) _openNowPlaying(context);
        },
        // Swipe right: the bar follows the finger, then slides off-screen and
        // tears down the session (stops playback, clears the queue) so the
        // screen reclaims the space. A short drag springs back.
        onHorizontalDragStart: (_) => _slide.stop(),
        onHorizontalDragUpdate: _onDragUpdate,
        onHorizontalDragEnd: _onDragEnd,
        // Neutral glass — the artwork colour is for background glows only.
        child: GlassContainer(
              radius: AppRadius.card,
              blur: 30,
              shadow: kGlassShadow,
              child: SizedBox(
                height: 64,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Row(
                      children: [
                        const SizedBox(width: 8),
                        Hero(
                          tag: kNowPlayingArtTag,
                          // Straight-line rect tween: the artwork scales up
                          // directly instead of the default arc swoop, which
                          // reads cleaner and faster on a vertical expansion.
                          createRectTween: (begin, end) =>
                              RectTween(begin: begin, end: end),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(AppRadius.md),
                            child: AnimatedSwitcher(
                              duration: AppMotion.brisk,
                              switchInCurve: AppMotion.standardCurve,
                              child: art.isEmpty
                                  ? Container(
                                      key: const ValueKey('mp-art-ph'),
                                      width: 48,
                                      height: 48,
                                      color: AppColors.card,
                                      child: const Icon(Icons.music_note_rounded,
                                          size: 20,
                                          color: AppColors.textTertiary))
                                  : CachedNetworkImage(
                                      key: ValueKey(art),
                                      imageUrl: art,
                                      width: 48,
                                      height: 48,
                                      memCacheWidth:
                                          (48 * MediaQuery.devicePixelRatioOf(context))
                                              .round(),
                                      memCacheHeight:
                                          (48 * MediaQuery.devicePixelRatioOf(context))
                                              .round(),
                                      fit: BoxFit.cover),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: AppMotion.brisk,
                            switchInCurve: AppMotion.standardCurve,
                            // The default layoutBuilder CENTRES its Stack, so
                            // the shrink-wrapped title column floated to the
                            // middle of the bar instead of sitting next to the
                            // art. Pin it left.
                            layoutBuilder: (current, previous) => Stack(
                              alignment: Alignment.centerLeft,
                              children: [
                                ...previous,
                                if (current != null) current,
                              ],
                            ),
                            transitionBuilder: (child, anim) => FadeTransition(
                              opacity: anim,
                              child: SlideTransition(
                                position: Tween(
                                        begin: const Offset(0, 0.25),
                                        end: Offset.zero)
                                    .animate(anim),
                                child: child,
                              ),
                            ),
                            child: Column(
                              key: ValueKey(song.id),
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(prettyTitle(song.title),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppText.trackTitle(size: 15)),
                                const SizedBox(height: 2),
                                Text(prettyTitle(song.artist ?? ''),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppText.subtitle(size: 13)),
                              ],
                            ),
                          ),
                        ),
                        _MiniButton(
                          builder: () {
                            final state = pc.buttonState.value;
                            if (state == PlayButtonState.loading) {
                              return const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              );
                            }
                            return Icon(
                              state == PlayButtonState.playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              key: ValueKey(state),
                              color: Colors.white,
                              size: 28,
                            );
                          },
                          onTap: () => pc.buttonState.value ==
                                  PlayButtonState.playing
                              ? pc.pause()
                              : pc.play(),
                        ),
                        _MiniButton(
                          builder: () => const Icon(Icons.skip_next_rounded,
                              key: ValueKey('next'),
                              color: Colors.white,
                              size: 26),
                          onTap: pc.next,
                        ),
                        const SizedBox(width: 4),
                      ],
                    ),
                    // Progress line — same gliding 2px line, but painted via a
                    // CustomPaint inside its own RepaintBoundary. The glide
                    // still ticks every frame during playback, yet each frame
                    // is now a trivial rect paint in an isolated layer: no
                    // FractionallySizedBox relayout, and crucially it no longer
                    // dirties the GlassContainer's BackdropFilter (which would
                    // otherwise re-blur the backdrop ~33×/sec while "idle").
                    const Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: _MiniProgress(),
                    ),
                  ],
                ),
              ),
            ),
      ),
      ),
    );
  }

  void _openNowPlaying(BuildContext context) {
    AppHaptics.light();
    Navigator.of(context).push(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 400),
      reverseTransitionDuration: AppMotion.standard,
      pageBuilder: (_, __, ___) => const NowPlayingScreen(),
      transitionsBuilder: (_, anim, __, child) {
        // Decelerate (no overshoot) rise; the artwork itself morphs via the
        // shared Hero, so the whole thing reads as one object expanding fast
        // off the line and settling softly — Apple-Music style.
        final curved = CurvedAnimation(parent: anim, curve: AppMotion.decelerate);
        return FadeTransition(
          opacity: CurvedAnimation(parent: anim, curve: AppMotion.standardCurve),
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.06), end: Offset.zero)
                .animate(curved),
            child: child,
          ),
        );
      },
    ));
  }
}

/// The 2px progress line glued to the bottom of the mini-player glass.
/// Self-contained (const) and isolated in a RepaintBoundary so its per-frame
/// glide never re-rasters the BackdropFilter above it. Paints a single rect —
/// no FractionallySizedBox relayout.
class _MiniProgress extends StatelessWidget {
  const _MiniProgress();

  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PlayerController>();
    return RepaintBoundary(
      child: Obx(() {
        final bar = pc.progressBarState.value;
        final progress = bar.total.inMilliseconds > 0
            ? (bar.current.inMilliseconds / bar.total.inMilliseconds)
                .clamp(0.0, 1.0)
            : 0.0;
        const color = AppColors.accent;
        return TweenAnimationBuilder<double>(
          tween: Tween(end: progress),
          duration: const Duration(milliseconds: 600),
          curve: Curves.linear,
          builder: (_, value, __) => CustomPaint(
            painter: _ProgressLinePainter(value, color),
            child: const SizedBox(height: 2, width: double.infinity),
          ),
        );
      }),
    );
  }
}

class _ProgressLinePainter extends CustomPainter {
  final double value;
  final Color color;
  const _ProgressLinePainter(this.value, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    if (value <= 0) return;
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width * value, size.height),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_ProgressLinePainter old) =>
      old.value != value || old.color != color;
}

/// Obx-wrapped tap target for the mini-player transport buttons.
class _MiniButton extends StatelessWidget {
  final Widget Function() builder;
  final VoidCallback onTap;
  const _MiniButton({required this.builder, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        AppHaptics.light();
        onTap();
      },
      child: Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        child: Obx(() {
          // Touch buttonState so the icon rebuilds on play/pause.
          Get.find<PlayerController>().buttonState.value;
          return AnimatedSwitcher(
            duration: AppMotion.fast,
            switchInCurve: AppMotion.standardCurve,
            transitionBuilder: (child, anim) =>
                ScaleTransition(scale: anim, child: child),
            child: builder(),
          );
        }),
      ),
    );
  }
}
