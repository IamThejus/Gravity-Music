// ui/now_playing/now_playing_screen.dart
//
// Full-screen player. Pure UI over the existing PlayerController /
// LyricsController / MyAudioHandler — no playback logic is duplicated here.
// The artwork uses a Hero (tag `np-art`) shared with the mini-player so the
// expand/collapse transition is a true shared-element morph.

import 'dart:io' show Platform;

import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../../controllers/download_controller.dart';
import '../../controllers/lyrics_controller.dart';
import '../../controllers/player_controller.dart';
import '../../services/cloud/community_service.dart';
import '../../services/library_service.dart';
import '../../services/recommendation_service.dart';
import '../../services/thumb_util.dart';
import '../app_theme.dart';
import '../settings/audio_settings_screen.dart';
import '../theme/dynamic_color_controller.dart';
import '../theme/glass.dart';
import '../theme/motion.dart';
import '../ui_helpers.dart';
import '../widgets/common_widgets.dart';
import '../queue/queue_screen.dart';

const String kNowPlayingArtTag = 'np-art';

/// Volume slider only makes sense where there's no OS hardware volume path
/// wired to the app — i.e. the desktop backends (media_kit). Matches where the
/// desktop NowPlayingBar exposes its own volume slider.
final bool _isDesktop =
    Platform.isLinux || Platform.isWindows || Platform.isMacOS;

class NowPlayingScreen extends StatelessWidget {
  const NowPlayingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PlayerController>();
    final colors = Get.find<DynamicColorController>();

    return Scaffold(
      backgroundColor: AppColors.canvas,
      // Never let the soft keyboard (e.g. still open from Search during the
      // expand transition) squeeze the body — it caused a transient overflow.
      resizeToAvoidBottomInset: false,
      body: Obx(() {
        // v2: obsidian canvas with one soft glow behind the artwork, tinted
        // by the track (~20%), fading out before the title. The track colour
        // is mood only — every control stays coral/white.
        final glow = colors.accent.value;
        return AnimatedContainer(
          duration: AppMotion.large,
          curve: AppMotion.emphasized,
          decoration: BoxDecoration(
            color: AppColors.canvas,
            gradient: RadialGradient(
              center: const Alignment(0, -0.5),
              radius: 0.9,
              // Several stops so the falloff has no visible edge.
              colors: [
                glow.withValues(alpha: 0.18),
                glow.withValues(alpha: 0.11),
                glow.withValues(alpha: 0.05),
                glow.withValues(alpha: 0.015),
                glow.withValues(alpha: 0),
              ],
              stops: const [0.0, 0.3, 0.55, 0.8, 1.0],
            ),
          ),
          // The lyrics overlay sits outside the SafeArea so its blur also
          // covers the status bar; it pads its own content.
          child: Stack(
            children: [
              SafeArea(child: _PlayerBody(pc: pc)),
              _LyricsOverlay(),
            ],
          ),
        );
      }),
    );
  }
}

class _PlayerBody extends StatefulWidget {
  final PlayerController pc;
  const _PlayerBody({required this.pc});

  @override
  State<_PlayerBody> createState() => _PlayerBodyState();
}

class _PlayerBodyState extends State<_PlayerBody>
    with SingleTickerProviderStateMixin {
  // One controller drives a single GROUPED reveal: the top bar and the whole
  // control cluster fade + rise in unison (not a 5-stage cascade) while the
  // artwork morphs in via the Hero. Presenting the controls together — rather
  // than staggering them in over 600ms — is the Apple-Music move: the screen
  // reads "ready" almost immediately instead of waiting for the last row.
  // 300ms total = a ~60ms lead (Interval start 0.2) so it begins as the art
  // lands, then a 240ms decelerate reveal.
  late final AnimationController _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  )..forward();

  late final Animation<double> _content = CurvedAnimation(
    parent: _entrance,
    curve: const Interval(0.2, 1.0, curve: AppMotion.decelerate),
  );

  @override
  void dispose() {
    _entrance.dispose();
    super.dispose();
  }

  /// Fade + gentle 8px rise, shared by every revealed group so they move as
  /// one (a grouped reveal, not a cascade).
  Widget _reveal(Widget child) {
    return AnimatedBuilder(
      animation: _content,
      child: child,
      builder: (_, c) => Opacity(
        opacity: _content.value.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, (1 - _content.value.clamp(0.0, 1.0)) * 8),
          child: c,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pc = widget.pc;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenMargin),
      child: Column(
        children: [
          _reveal(_TopBar()),
          // ── Artwork (flexible — shrinks on short heights, no overflow) ─
          // Not staggered: it morphs in from the mini-player via the Hero.
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 20),
              child: Center(
                child: _SwipeableArtwork(pc: pc),
              ),
            ),
          ),
          // ── Controls cluster — revealed as ONE group (title, seek bar,
          //    transport, secondary actions move in unison) ───────────────
          _reveal(
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Obx(() {
                  final song = pc.currentSong.value;
                  return Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(prettyTitle(song?.title ?? 'Nothing playing'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.heading(size: 28)),
                            const SizedBox(height: 4),
                            Text(prettyTitle(song?.artist ?? ''),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.subtitle(size: 16)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      // A bare heart — no circle behind it (v2).
                      Obx(() {
                        final liked = pc.isCurrentSongLiked.value;
                        return Semantics(
                          button: true,
                          label: liked ? 'Unlike song' : 'Like song',
                          child: Pressable(
                            onTap: pc.toggleLike,
                            child: SizedBox(
                              width: 44,
                              height: 44,
                              child: Icon(
                                liked
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                size: 28,
                                color: liked
                                    ? AppColors.accent
                                    : AppColors.textPrimary,
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
                  );
                }),
                const SizedBox(height: 20),
                _SeekBar(pc: pc),
                const SizedBox(height: 20),
                _Controls(pc: pc),
                // Volume slider — desktop only (mobile relies on hardware
                // volume buttons; its mini-player has no volume control either).
                if (_isDesktop) ...[
                  const SizedBox(height: AppSpacing.stackSm),
                  _VolumeBar(pc: pc),
                ],
                const SizedBox(height: 24),
                _SecondaryBar(pc: pc),
              ],
            ),
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }
}

/// Apple-Music-style swipeable artwork: drag the cover LEFT → next track,
/// RIGHT → previous. The art follows the finger (with a slight shrink/fade),
/// then completes a carousel: the current cover slides off in the drag
/// direction and the new track's cover slides in from the opposite edge. A
/// short drag springs back. Navigation routes through the existing
/// PlayerController.next/prev, so the queue / recommendations are untouched.
///
/// The incoming cover is driven by the PEEKED next/prev track (pc.peekNext /
/// peekPrev), not the reactive currentSong — so the correct art shows the
/// instant it slides in, instead of briefly flashing the outgoing cover while
/// the player catches up. Neighbour images are precached on drag start.
class _SwipeableArtwork extends StatefulWidget {
  final PlayerController pc;
  const _SwipeableArtwork({required this.pc});

  @override
  State<_SwipeableArtwork> createState() => _SwipeableArtworkState();
}

class _SwipeableArtworkState extends State<_SwipeableArtwork>
    with SingleTickerProviderStateMixin {
  // Live horizontal offset of the cover. A ValueNotifier (not setState) so each
  // drag/animation frame repaints only the Transform layer, never the whole
  // Now Playing tree.
  final ValueNotifier<double> _dragX = ValueNotifier(0);
  late final AnimationController _slide = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 240));
  bool _busy = false; // a commit animation is running — ignore new drags

  // While sliding a new track in, show ITS art directly (peeked ahead of the
  // player) so we never flash the outgoing cover. Cleared once currentSong
  // catches up (they then show the same image, so it's seamless).
  String? _incomingArt;
  String? _incomingId;

  @override
  void dispose() {
    _slide.dispose();
    _dragX.dispose();
    super.dispose();
  }

  double get _travel => MediaQuery.sizeOf(context).width;

  void _animate(double from, double to,
      {Curve curve = Curves.easeOutCubic, VoidCallback? then}) {
    _slide.reset();
    final tween = Tween(begin: from, end: to)
        .animate(CurvedAnimation(parent: _slide, curve: curve));
    void tick() => _dragX.value = tween.value;
    tween.addListener(tick);
    _slide.forward().whenComplete(() {
      tween.removeListener(tick);
      then?.call();
    });
  }

  String _artOf(MediaItem? item) =>
      sizedThumb(item?.artUri?.toString(), ThumbnailSize.art);

  void _precacheNeighbours() {
    for (final item in [widget.pc.peekNext(), widget.pc.peekPrev()]) {
      final url = _artOf(item);
      if (url.isNotEmpty) {
        precacheImage(CachedNetworkImageProvider(url), context)
            .catchError((_) {});
      }
    }
  }

  void _commit(bool next) {
    _busy = true;
    final peeked = next ? widget.pc.peekNext() : widget.pc.peekPrev();
    final w = _travel;
    // Phase 1: slide the current cover fully off in the drag direction.
    _animate(_dragX.value, next ? -w : w, curve: Curves.easeIn, then: () {
      // Pin the incoming cover to the peeked track so it shows correct art
      // immediately, then switch tracks and slide it in from the far edge.
      if (peeked != null) {
        _incomingArt = _artOf(peeked);
        _incomingId = peeked.id;
      }
      next ? widget.pc.next() : widget.pc.prev();
      _dragX.value = next ? w : -w;
      _animate(_dragX.value, 0, then: () => _busy = false);
    });
  }

  void _onDragEnd(DragEndDetails d) {
    if (_busy) return;
    final w = _travel;
    final v = d.primaryVelocity ?? 0;
    final x = _dragX.value;
    final passed = x.abs() > w * 0.25;
    // A fast fling wins on velocity; otherwise commit if dragged far enough.
    if (v < -600 || (x < 0 && passed && v <= 0)) {
      _commit(true); // swipe left → next
    } else if (v > 600 || (x > 0 && passed && v >= 0)) {
      _commit(false); // swipe right → previous
    } else {
      _animate(x, 0); // not enough — spring back
    }
  }

  /// Builds the square Hero cover for [artUrl].
  Widget _cover(String artUrl) {
    return AspectRatio(
      aspectRatio: 1,
      child: Hero(
        tag: kNowPlayingArtTag,
        createRectTween: (begin, end) => RectTween(begin: begin, end: end),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.xl),
            boxShadow: const [
              BoxShadow(
                  color: Color(0xA6000000),
                  blurRadius: 64,
                  offset: Offset(0, 28)),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: artUrl.isEmpty
              ? const _NoArt()
              : CachedNetworkImage(
                  imageUrl: artUrl,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) => const _NoArt(), // offline
                  memCacheWidth: (MediaQuery.sizeOf(context).width *
                          MediaQuery.devicePixelRatioOf(context))
                      .round()
                      .clamp(1, 2048)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pc = widget.pc;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) {
        if (!_busy) {
          _slide.stop();
          _precacheNeighbours();
        }
      },
      onHorizontalDragUpdate: (d) {
        if (!_busy) _dragX.value += d.delta.dx;
      },
      onHorizontalDragEnd: _onDragEnd,
      child: Obx(() {
        final song = pc.currentSong.value;
        final liveArt = _artOf(song);
        // Once the player has switched to the track we slid in, drop the
        // override (they now resolve to the same image — seamless).
        if (_incomingId != null && song?.id == _incomingId) {
          _incomingArt = null;
          _incomingId = null;
        }
        return ValueListenableBuilder<double>(
          valueListenable: _dragX,
          builder: (context, dx, _) {
            final w = MediaQuery.sizeOf(context).width;
            final p = (dx.abs() / (w == 0 ? 1 : w)).clamp(0.0, 1.0);
            return Transform.translate(
              offset: Offset(dx, 0),
              child: Transform.scale(
                scale: 1 - p * 0.06,
                child: Opacity(
                    opacity: 1 - p * 0.30,
                    child: _cover(_incomingArt ?? liveArt)),
              ),
            );
          },
        );
      }),
    );
  }
}

class _NoArt extends StatelessWidget {
  const _NoArt();

  @override
  Widget build(BuildContext context) => Container(
      color: AppColors.card,
      child: const Icon(Icons.music_note_rounded,
          size: 80, color: AppColors.textTertiary));
}

class _TopBar extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        RoundIconButton(
          icon: Icons.keyboard_arrow_down_rounded,
          iconSize: 26,
          onTap: () => Navigator.of(context).maybePop(),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Obx(() {
            // The album is the one real "source" every track carries; fall
            // back to a plain label when it's missing.
            final album =
                Get.find<PlayerController>().currentSong.value?.album ?? '';
            return Text(
                album.trim().isEmpty
                    ? 'NOW PLAYING'
                    : 'PLAYING FROM ${prettyTitle(album).toUpperCase()}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: AppText.label());
          }),
        ),
        const SizedBox(width: 12),
        RoundIconButton(
          icon: Icons.more_horiz_rounded,
          onTap: () => _showMoreSheet(context),
        ),
      ],
    );
  }

  void _showQualitySheet(BuildContext context) {
    final pc = Get.find<PlayerController>();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => GlassContainer(
        radius: AppRadius.xl,
        fill: AppColors.card.withOpacity(0.7),
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 24),
        child: Obx(() {
          final options = pc.currentQualityOptions();
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SheetHandle(),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child:
                      Text('Streaming quality', style: AppText.title(size: 16)),
                ),
              ),
              const SizedBox(height: 8),
              if (options.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Only one quality is available for this track.',
                        style: AppText.subtitle()),
                  ),
                )
              else
                ...options.map((opt) => ListTile(
                      leading: Icon(
                        opt.selected
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_unchecked_rounded,
                        color: opt.selected
                            ? AppColors.accent
                            : AppColors.textSecondaryHi,
                      ),
                      title: Text(opt.label, style: AppText.title(size: 15)),
                      trailing: Text(opt.detail, style: AppText.subtitle()),
                      onTap: () {
                        if (!opt.selected) pc.setQuality(opt.pref);
                        Navigator.pop(context);
                      },
                    )),
            ],
          );
        }),
      ),
    );
  }

  void _showMoreSheet(BuildContext context) {
    final pc = Get.find<PlayerController>();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => GlassContainer(
        radius: AppRadius.xl,
        fill: AppColors.card.withOpacity(0.7),
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SheetHandle(),
            const SizedBox(height: 12),
            ListTile(
              leading:
                  const Icon(Icons.playlist_add_rounded, color: Colors.white),
              title: Text('Add to playlist', style: AppText.title(size: 15)),
              onTap: () {
                Navigator.pop(context);
                final song = pc.currentSong.value;
                if (song != null) showAddToPlaylistSheet(context, song);
              },
            ),
            Obx(() {
              final dc = Get.find<DownloadController>();
              final song = pc.currentSong.value;
              final id = song?.id ?? '';
              final done = dc.isDownloaded(id);
              final busy = dc.isDownloading(id);
              return ListTile(
                leading: Icon(
                  done ? Icons.download_done_rounded : Icons.download_rounded,
                  color: done ? AppColors.mint : Colors.white,
                ),
                title: Text(
                    done
                        ? 'Downloaded'
                        : busy
                            ? 'Downloading…'
                            : 'Download',
                    style: AppText.title(size: 15)),
                trailing: busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : (done
                        ? Text('Tap to remove', style: AppText.subtitle())
                        : null),
                onTap: () {
                  if (song == null) return;
                  final track = LibraryTrack(
                    videoId: song.id,
                    title: song.title,
                    artist: song.artist ?? '',
                    thumbnail: song.artUri?.toString() ?? '',
                    duration: song.duration != null
                        ? fmtDuration(song.duration!)
                        : '',
                  );
                  if (done) {
                    dc.delete(id);
                    Navigator.pop(context);
                  } else if (!busy) {
                    Navigator.pop(context);
                    dc.startDownload(track);
                  }
                },
              );
            }),
            ListTile(
              leading:
                  const Icon(Icons.high_quality_rounded, color: Colors.white),
              title: Text('Streaming quality', style: AppText.title(size: 15)),
              trailing: Obx(() =>
                  Text(pc.currentQualityLabel(), style: AppText.subtitle())),
              onTap: () {
                Navigator.pop(context);
                _showQualitySheet(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.timer_outlined, color: Colors.white),
              title: Text('Sleep timer', style: AppText.title(size: 15)),
              onTap: () {
                Navigator.pop(context);
                pc.setSleepTimer(const Duration(minutes: 30));
                Get.snackbar('Sleep timer', 'Playback will pause in 30 min',
                    snackPosition: SnackPosition.BOTTOM,
                    backgroundColor: AppColors.card,
                    colorText: Colors.white);
              },
            ),
            ListTile(
              leading: const Icon(Icons.playlist_remove_rounded,
                  color: Colors.white),
              title: Text('Clear queue', style: AppText.title(size: 15)),
              onTap: () {
                pc.clearQueue();
                Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _SeekBar extends StatefulWidget {
  final PlayerController pc;
  const _SeekBar({required this.pc});

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final bar = widget.pc.progressBarState.value;
      final total = bar.total.inMilliseconds.toDouble();
      final pos = bar.current.inMilliseconds.toDouble().clamp(0, total);
      final value = _dragValue ?? (total > 0 ? pos : 0);
      final remaining = bar.total - bar.current;

      return Column(
        children: [
          SliderTheme(
            data: SliderThemeData(
              trackHeight: 4,
              activeTrackColor: AppColors.accent,
              inactiveTrackColor: AppColors.surfaceSelected,
              thumbColor: Colors.white,
              overlayColor: AppColors.accentDim,
              trackShape: const RoundedRectSliderTrackShape(),
              padding: EdgeInsets.zero,
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            ),
            child: Slider(
              min: 0,
              max: total > 0 ? total : 1,
              value: value.toDouble(),
              onChanged:
                  total > 0 ? (v) => setState(() => _dragValue = v) : null,
              onChangeEnd: (v) {
                widget.pc.seek(Duration(milliseconds: v.round()));
                setState(() => _dragValue = null);
              },
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(fmtDuration(bar.current), style: _timeStyle),
              Text(
                  '-${fmtDuration(remaining.isNegative ? Duration.zero : remaining)}',
                  style: _timeStyle),
            ],
          ),
        ],
      );
    });
  }
}

final TextStyle _timeStyle = AppText.caption()
    .copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

class _Controls extends StatelessWidget {
  final PlayerController pc;
  const _Controls({required this.pc});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Obx(() => _IconBtn(
              icon: Icons.shuffle_rounded,
              label: 'Shuffle',
              toggle: true,
              active: pc.isShuffleEnabled.value,
              onTap: pc.toggleShuffle,
            )),
        _IconBtn(
            icon: Icons.skip_previous_rounded,
            label: 'Previous track',
            size: 40,
            onTap: pc.prev),
        // ── Play / Pause hero button ──────────────────────────────────
        Obx(() {
          final state = pc.buttonState.value;
          return GestureDetector(
            onTap: () {
              AppHaptics.medium();
              state == PlayButtonState.playing ? pc.pause() : pc.play();
            },
            child: Container(
              width: 72,
              height: 72,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                      color: Color(0x80000000),
                      blurRadius: 40,
                      offset: Offset(0, 16)),
                ],
              ),
              child: state == PlayButtonState.loading
                  ? const Padding(
                      padding: EdgeInsets.all(22),
                      child: CircularProgressIndicator(
                          strokeWidth: 2.5, color: Colors.black))
                  : Icon(
                      state == PlayButtonState.playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: AppColors.canvas,
                      size: 40,
                      semanticLabel:
                          state == PlayButtonState.playing ? 'Pause' : 'Play'),
            ),
          );
        }),
        _IconBtn(
            icon: Icons.skip_next_rounded,
            label: 'Next track',
            size: 40,
            onTap: pc.next),
        Obx(() => _IconBtn(
              icon: Icons.repeat_one_rounded,
              label: 'Repeat one',
              toggle: true,
              active: pc.isLoopEnabled.value,
              onTap: pc.toggleLoop,
            )),
      ],
    );
  }
}

// ── Volume (desktop) ────────────────────────────────────────────────────────
// Mirrors the desktop NowPlayingBar's volume control: a mute-aware icon + a
// 0–100 slider bound to PlayerController.volume / setVolume. Tapping the icon
// toggles mute by restoring the pre-mute level.
class _VolumeBar extends StatefulWidget {
  final PlayerController pc;
  const _VolumeBar({required this.pc});

  @override
  State<_VolumeBar> createState() => _VolumeBarState();
}

class _VolumeBarState extends State<_VolumeBar> {
  // Remembers the level to restore when un-muting via the icon tap.
  double _lastNonZero = 100;

  IconData _iconFor(double v) {
    if (v <= 0) return Icons.volume_off_rounded;
    if (v < 50) return Icons.volume_down_rounded;
    return Icons.volume_up_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final pc = widget.pc;
    return Obx(() {
      final vol = pc.volume.value;
      if (vol > 0) _lastNonZero = vol;
      // Short, right-aligned control (matches the desktop mini-player's ~110px
      // slider) rather than a full-width bar that reads like a second seek bar.
      return Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () {
              AppHaptics.light();
              pc.setVolume(vol > 0 ? 0 : _lastNonZero);
            },
            icon:
                Icon(_iconFor(vol), size: 22, color: AppColors.textSecondaryHi),
          ),
          SizedBox(
            width: 110,
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 4,
                activeTrackColor: AppColors.accent,
                inactiveTrackColor: AppColors.surfaceSelected,
                thumbColor: Colors.white,
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              ),
              child: Slider(
                min: 0,
                max: 100,
                value: vol.clamp(0, 100),
                onChanged: pc.setVolume,
              ),
            ),
          ),
        ],
      );
    });
  }
}

class _IconBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final double size;

  /// A mode toggle (shuffle / repeat): coral with a dot when [active],
  /// tertiary grey when off. Plain buttons (prev / next) are always white.
  final bool toggle;
  final bool active;

  const _IconBtn({
    required this.icon,
    required this.label,
    required this.onTap,
    this.size = 28,
    this.toggle = false,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = !toggle
        ? AppColors.textPrimary
        : active
            ? AppColors.accent
            : AppColors.textTertiary;
    return Semantics(
      button: true,
      label: label,
      toggled: toggle ? active : null,
      child: Pressable(
        onTap: onTap,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: size, color: color),
              if (toggle) ...[
                const SizedBox(height: 4),
                AnimatedOpacity(
                  duration: AppMotion.fast,
                  opacity: active ? 1 : 0,
                  child: Container(
                    width: 4,
                    height: 4,
                    decoration: const BoxDecoration(
                        color: AppColors.accent, shape: BoxShape.circle),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SecondaryBar extends StatelessWidget {
  final PlayerController pc;
  const _SecondaryBar({required this.pc});

  @override
  Widget build(BuildContext context) {
    final lyrics = Get.find<LyricsController>();
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Obx(() => _Pill(
              label: 'Lyrics',
              dim: !lyrics.isAvailable.value,
              onTap: () {
                if (!lyrics.isAvailable.value) {
                  Get.snackbar('Lyrics', 'No lyrics found for this track',
                      snackPosition: SnackPosition.BOTTOM,
                      backgroundColor: AppColors.card,
                      colorText: Colors.white);
                  return;
                }
                lyrics.openLyrics();
              },
            )),
        const SizedBox(width: AppSpacing.rowGap),
        _Pill(label: 'Up next', onTap: () => showQueueSheet(context)),
        const SizedBox(width: AppSpacing.rowGap),
        _Pill(
          label: 'Audio',
          onTap: () => Get.to(() => const AudioSettingsScreen()),
        ),
      ],
    );
  }
}

/// A quiet 36px text pill (v2 Now Playing footer).
class _Pill extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final bool dim;
  const _Pill({required this.label, required this.onTap, this.dim = false});

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Text(label,
            style: AppText.subtitle(
                color: dim ? AppColors.textTertiary : AppColors.textSecondary)),
      ),
    );
  }
}

// ── Lyrics overlay ───────────────────────────────────────────────────────────

class _LyricsOverlay extends StatefulWidget {
  @override
  State<_LyricsOverlay> createState() => _LyricsOverlayState();
}

class _LyricsOverlayState extends State<_LyricsOverlay> {
  final lyrics = Get.find<LyricsController>();
  final pc = Get.find<PlayerController>();
  late final Worker _posWorker;
  late final Worker _activeWorker;
  late final Worker _openWorker;
  late final Worker _modeWorker;
  final ItemScrollController _itemScroll = ItemScrollController();

  // Where the active line sits vertically in the full-list view: 0 = top,
  // 1 = bottom. v2 puts it about a third of the way down, so the lines coming
  // up get most of the screen.
  static const double _activeAlignment = 0.3;

  @override
  void initState() {
    super.initState();
    // Keep the active line in sync with playback while open. Registered ONCE
    // here (previously this lived in build(), leaking a listener per rebuild).
    _posWorker = ever(pc.progressBarState, (ProgressBarState s) {
      if (lyrics.isOpen.value) lyrics.updatePlaybackPosition(s.current);
    });
    // Auto-centre the active line. ScrollablePositionedList scrolls by INDEX,
    // so it works for any line height and even when the target is off-screen
    // (e.g. after a seek) — unlike the old fixed-pixel math.
    _activeWorker = ever(lyrics.activeIndex, (int i) {
      if (!lyrics.isOpen.value || !lyrics.hasSynced.value) return;
      if (lyrics.focusMode.value) return; // focus view has no scroll list
      if (i < 0 || !_itemScroll.isAttached) return;
      _itemScroll.scrollTo(
        index: i,
        alignment: _activeAlignment,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOutCubic,
      );
    });
    // Centre immediately when the sheet is opened or the user switches back to
    // the full list — the per-line auto-scroll above only fires on the *next*
    // line change, which could leave the current line off-centre for seconds.
    _openWorker = ever(lyrics.isOpen, (bool open) {
      if (open) _centerNow();
    });
    _modeWorker = ever(lyrics.focusMode, (_) => _centerNow());
  }

  /// Jump (no animation) so the current line is centred right after a build.
  /// Reads activeIndex non-reactively (we're inside a worker callback, not an
  /// Obx), so it never creates a spurious dependency.
  void _centerNow() {
    if (!lyrics.hasSynced.value || lyrics.focusMode.value) return;
    final i = lyrics.activeIndex.value;
    if (i < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_itemScroll.isAttached) {
        _itemScroll.jumpTo(index: i, alignment: _activeAlignment);
      }
    });
  }

  @override
  void dispose() {
    _posWorker.dispose();
    _activeWorker.dispose();
    _openWorker.dispose();
    _modeWorker.dispose();
    // Leaving Now Playing (swipe-back / minimise to the mini-player pops this
    // route) must not leave the lyrics tab "open" — otherwise it reappears the
    // next time the screen is opened. Reset so lyrics only show on explicit tap.
    lyrics.closeLyrics();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (!lyrics.isOpen.value) return const SizedBox.shrink();
      return Positioned.fill(
        child: GlassContainer(
          radius: 0,
          blur: 40,
          border: false,
          // The player (and its art-tinted glow) blurs through underneath.
          fill: AppColors.canvas.withValues(alpha: 0.78),
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.screenMargin, 0, AppSpacing.screenMargin, 8),
                  child: Row(
                    children: [
                      Expanded(
                          child: Text('LYRICS',
                              style: AppText.label(
                                  color: AppColors.textSecondary))),
                      // Mode toggle — only meaningful for synced lyrics.
                      Obx(() => lyrics.hasSynced.value
                          ? Padding(
                              padding: const EdgeInsets.only(right: 12),
                              child: RoundIconButton(
                                icon: lyrics.focusMode.value
                                    ? Icons.notes_rounded // → show full lyrics
                                    : Icons
                                        .center_focus_strong_rounded, // → focus line
                                onTap: () {
                                  AppHaptics.light();
                                  lyrics.toggleFocusMode();
                                },
                              ),
                            )
                          : const SizedBox.shrink()),
                      RoundIconButton(
                          icon: Icons.close_rounded, onTap: lyrics.closeLyrics),
                    ],
                  ),
                ),
                Expanded(
                  child: Obx(() {
                    // Plain (unsynced) lyrics: scrollable text block, no highlight.
                    if (!lyrics.hasSynced.value) {
                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(
                            AppSpacing.screenMargin,
                            24,
                            AppSpacing.screenMargin,
                            40),
                        child: Text(
                          lyrics.plainLyrics.value.isEmpty
                              ? 'No lyrics available'
                              : lyrics.plainLyrics.value,
                          style: AppText.heading(size: 22).copyWith(
                              color: AppColors.textSecondary, height: 1.5),
                        ),
                      );
                    }
                    // Synced lyrics: focus view (current line only) or full list.
                    // This Obx rebuilds only on hasSynced/focusMode; per-line
                    // reactivity to activeIndex lives in the inner Obx below.
                    return lyrics.focusMode.value
                        ? _focusLyrics()
                        : _fullLyrics();
                  }),
                ),
                _LyricsDock(pc: pc),
              ],
            ),
          ),
        ),
      );
    });
  }

  // ── Full scrolling lyrics ─────────────────────────────────────────────────
  // Every line advances through the whole song; the current line is centred
  // (see _activeAlignment) and highlighted. Each line wraps its style in its
  // OWN Obx so it recolors reactively when activeIndex changes — the list's
  // itemBuilder is called lazily, so reads here are NOT tracked by the parent
  // Obx; a per-line Obx is what makes the highlight actually update.
  Widget _fullLyrics() {
    return ScrollablePositionedList.builder(
      itemScrollController: _itemScroll,
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.screenMargin - 4, 80, AppSpacing.screenMargin - 4, 240),
      itemCount: lyrics.parsedLyrics.length,
      itemBuilder: (_, i) {
        return Obx(() {
          final cur = lyrics.activeIndex.value;
          final active = i == cur;
          return InkWell(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            // Tap a line to seek playback to that line's time.
            onTap: () {
              AppHaptics.light();
              pc.seek(lyrics.parsedLyrics[i].timestamp);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
              child: AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                // One size for every line (no reflow as the highlight moves):
                // the current line is white, upcoming lines grey, sung lines
                // fainter still.
                style: AppText.heading(size: 26).copyWith(
                  fontWeight: FontWeight.w700,
                  height: 1.3,
                  color: active
                      ? AppColors.textPrimary
                      : i < cur
                          ? AppColors.textPrimary.withValues(alpha: 0.28)
                          : AppColors.textPrimary.withValues(alpha: 0.45),
                ),
                child: Text(lyrics.parsedLyrics[i].text),
              ),
            ),
          );
        });
      },
    );
  }

  // ── Focus view (current line only) ────────────────────────────────────────
  // Shows just the active line, large and centred, with the previous/next
  // lines faint above and below for context. No scrolling, so the current
  // line is always dead-centre and unmissable.
  Widget _focusLyrics() {
    return Obx(() {
      final i = lyrics.activeIndex.value;
      final lines = lyrics.parsedLyrics;

      Widget lineAt(int idx, {required bool active}) {
        if (idx < 0 || idx >= lines.length) return const SizedBox(height: 24);
        return AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOut,
          style: AppText.heading(size: active ? 32 : 20).copyWith(
            fontWeight: active ? FontWeight.w800 : FontWeight.w600,
            color: active
                ? AppColors.textPrimary
                : AppColors.textPrimary.withValues(alpha: 0.35),
            height: 1.3,
          ),
          textAlign: TextAlign.center,
          child: Text(lines[idx].text, textAlign: TextAlign.center),
        );
      }

      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.stackLg),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (i < 0)
              Text('♪',
                  textAlign: TextAlign.center,
                  style: AppText.heading(size: 40)
                      .copyWith(color: Colors.white.withOpacity(0.3)))
            else ...[
              lineAt(i - 1, active: false),
              const SizedBox(height: 22),
              InkWell(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                onTap: () {
                  AppHaptics.light();
                  pc.seek(lines[i].timestamp);
                },
                child: lineAt(i, active: true),
              ),
              const SizedBox(height: 22),
              lineAt(i + 1, active: false),
            ],
          ],
        ),
      );
    });
  }
}

/// The compact control card pinned under the lyrics: title · artist, the
/// elapsed time, a thin coral progress line, and play/pause.
class _LyricsDock extends StatelessWidget {
  final PlayerController pc;
  const _LyricsDock({required this.pc});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.screenMargin, 8, AppSpacing.screenMargin, 16),
      child: Container(
        height: 72,
        padding: const EdgeInsets.fromLTRB(20, 0, 10, 0),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(color: AppColors.glassBorder),
        ),
        child: Row(
          children: [
            Expanded(
              child: Obx(() {
                final song = pc.currentSong.value;
                final bar = pc.progressBarState.value;
                final total = bar.total.inMilliseconds;
                final frac = total > 0
                    ? (bar.current.inMilliseconds / total).clamp(0.0, 1.0)
                    : 0.0;
                final artist = prettyTitle(song?.artist ?? '');
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                              [prettyTitle(song?.title ?? ''), artist]
                                  .where((s) => s.isNotEmpty)
                                  .join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.trackTitle(size: 15)),
                        ),
                        const SizedBox(width: 12),
                        Text(fmtDuration(bar.current), style: _timeStyle),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: frac,
                        minHeight: 3,
                        color: AppColors.accent,
                        backgroundColor: AppColors.surfaceSelected,
                      ),
                    ),
                  ],
                );
              }),
            ),
            const SizedBox(width: 16),
            Obx(() {
              final state = pc.buttonState.value;
              final playing = state == PlayButtonState.playing;
              return Semantics(
                button: true,
                label: playing ? 'Pause' : 'Play',
                child: Pressable(
                  onTap: () => playing ? pc.pause() : pc.play(),
                  child: Container(
                    width: 52,
                    height: 52,
                    decoration: const BoxDecoration(
                        color: Colors.white, shape: BoxShape.circle),
                    child: state == PlayButtonState.loading
                        ? const Padding(
                            padding: EdgeInsets.all(16),
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: AppColors.canvas))
                        : Icon(
                            playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            color: AppColors.canvas,
                            size: 28),
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}

// ── Queue bottom sheet ─────────────────────────────────────────────────────

void showQueueSheet(BuildContext context) {
  final pc = Get.find<PlayerController>();
  final handler = pc.audioHandler;
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (_, scrollCtrl) => GlassContainer(
        radius: AppRadius.sheet,
        blur: 30,
        fill: AppColors.card.withValues(alpha: 0.94),
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: SheetHandle(),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenMargin, 16, AppSpacing.screenMargin, 8),
              child: Row(
                children: [
                  Expanded(
                      child: Text('Up next', style: AppText.heading(size: 28))),
                  QueueClearButton(pc: pc),
                ],
              ),
            ),
            Expanded(
              child: QueueView(
                controller: scrollCtrl,
                bottomPadding: 32,
                afterNowPlaying: StreamBuilder<MediaItem?>(
                  stream: handler.mediaItem,
                  initialData: handler.mediaItem.value,
                  builder: (_, snap) {
                    final id = snap.data?.id;
                    if (id == null || id.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return _MoreLikeThis(key: ValueKey(id), videoId: id);
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// "More like this": songs Gravity listeners keep in the same playlists as
/// [videoId] (CommunityService.related). Hidden entirely when there are none
/// — which, for most songs, costs no request at all. Tapping queues the song
/// to play next rather than interrupting the current one.
class _MoreLikeThis extends StatefulWidget {
  final String videoId;
  const _MoreLikeThis({super.key, required this.videoId});

  @override
  State<_MoreLikeThis> createState() => _MoreLikeThisState();
}

class _MoreLikeThisState extends State<_MoreLikeThis> {
  // Created once per song (the widget is keyed by videoId), so queue updates
  // rebuilding the sheet never re-request.
  late final Future<List<RecommendedTrack>> _future =
      CommunityService.related(widget.videoId);

  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PlayerController>();
    return FutureBuilder<List<RecommendedTrack>>(
      future: _future,
      builder: (_, snap) {
        final tracks = snap.data ?? const <RecommendedTrack>[];
        if (tracks.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenMargin, 24, AppSpacing.screenMargin, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('MORE LIKE THIS', style: AppText.label()),
                  const SizedBox(height: 6),
                  Text('What Gravity listeners pair with this song',
                      style: AppText.subtitle()),
                ],
              ),
            ),
            SizedBox(
              height: 120 + 16 + 40 * MediaQuery.textScalerOf(context).scale(1),
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.screenMargin),
                itemCount: tracks.length,
                separatorBuilder: (_, __) =>
                    const SizedBox(width: AppSpacing.rowGap),
                itemBuilder: (_, i) {
                  final t = tracks[i];
                  return ArtCard(
                    size: 120,
                    imageUrl: sizedThumb(t.thumbnail, ThumbnailSize.card),
                    title: t.title,
                    subtitle: t.artist,
                    onTap: () {
                      pc.playNext(t.videoId,
                          title: t.title,
                          artist: t.artist,
                          thumbnail: t.thumbnail,
                          duration: t.durationValue == Duration.zero
                              ? null
                              : t.durationValue);
                      Get.snackbar('Playing next', t.title,
                          snackPosition: SnackPosition.BOTTOM,
                          backgroundColor: AppColors.card,
                          colorText: Colors.white,
                          duration: const Duration(seconds: 2));
                    },
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

// ── Add-to-playlist sheet ───────────────────────────────────────────────────

/// Bottom sheet to add [song] to one of the user's local playlists (or a new
/// one). Backed entirely by the existing LibraryService — no new storage.
void showAddToPlaylistSheet(BuildContext context, MediaItem song) {
  final track = LibraryTrack(
    videoId: song.id,
    title: song.title,
    artist: song.artist ?? '',
    thumbnail: song.artUri?.toString() ?? '',
    duration: song.duration != null ? fmtDuration(song.duration!) : '',
  );

  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetCtx) => StatefulBuilder(
      builder: (sheetCtx, setSheetState) {
        final playlists = LibraryService.getPlaylists();
        return GlassContainer(
          radius: AppRadius.xl,
          blur: 24,
          fill: AppColors.card.withOpacity(0.72),
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SheetHandle(),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Text('Add to playlist', style: AppText.heading(size: 20)),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              ListTile(
                leading: Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: AppColors.glassFill,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: const Icon(Icons.add_rounded, color: Colors.white),
                ),
                title: Text('New playlist', style: AppText.title(size: 15)),
                onTap: () async {
                  final name = await _promptNewPlaylistName(sheetCtx);
                  if (name == null || name.isEmpty) return;
                  final pl = LibraryService.createPlaylist(name);
                  LibraryService.addTrackToPlaylist(pl.id, track);
                  if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                  Get.snackbar('Added', 'Added to "${pl.name}"',
                      snackPosition: SnackPosition.BOTTOM,
                      backgroundColor: AppColors.card,
                      colorText: Colors.white);
                },
              ),
              if (playlists.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text('No playlists yet — create one above.',
                      style: AppText.subtitle(size: 13)),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: playlists.length,
                    itemBuilder: (_, i) {
                      final pl = playlists[i];
                      final contains =
                          pl.tracks.any((t) => t.videoId == track.videoId);
                      return TrackTile(
                        imageUrl:
                            sizedThumb(pl.thumbnailUrl, ThumbnailSize.tile),
                        title: pl.name,
                        subtitle: '${pl.tracks.length} songs',
                        trailing: contains
                            ? const Icon(Icons.check_circle_rounded,
                                color: Colors.white)
                            : const Icon(Icons.add_circle_outline_rounded,
                                color: AppColors.textTertiary),
                        onTap: () {
                          if (contains) {
                            Navigator.pop(sheetCtx);
                            Get.snackbar('Already added',
                                'This song is already in "${pl.name}"',
                                snackPosition: SnackPosition.BOTTOM,
                                backgroundColor: AppColors.card,
                                colorText: Colors.white);
                            return;
                          }
                          LibraryService.addTrackToPlaylist(pl.id, track);
                          Navigator.pop(sheetCtx);
                          Get.snackbar('Added', 'Added to "${pl.name}"',
                              snackPosition: SnackPosition.BOTTOM,
                              backgroundColor: AppColors.card,
                              colorText: Colors.white);
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}

/// Small "name your playlist" dialog reused by the add-to-playlist sheet.
Future<String?> _promptNewPlaylistName(BuildContext context) {
  final controller = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (_) => AlertDialog(
      backgroundColor: AppColors.card,
      title: Text('New playlist', style: AppText.title(size: 18)),
      content: TextField(
        controller: controller,
        autofocus: true,
        style: AppText.title(size: 15),
        decoration: const InputDecoration(hintText: 'Playlist name'),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        TextButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Create')),
      ],
    ),
  );
}
