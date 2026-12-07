// ui/home/mix_detail_screen.dart
//
// Opens a curated Mix (from MixesService) as a playlist: centred artwork,
// title, Play / Shuffle, and the track list. The Mix already carries its full
// track list inline, so this needs no extra fetch. Playback is delegated to
// PlayerController (no logic duplicated here). Once the header scrolls away,
// a glass bar with the mix title fades in at the top (v2).

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/player_controller.dart';
import '../../services/mixes_service.dart';
import '../../services/thumb_util.dart';
import '../app_theme.dart';
import '../theme/glass.dart';
import '../ui_helpers.dart';
import '../widgets/common_widgets.dart';
import '../widgets/mini_player.dart';

class MixDetailScreen extends StatefulWidget {
  final Mix mix;
  const MixDetailScreen({super.key, required this.mix});

  @override
  State<MixDetailScreen> createState() => _MixDetailScreenState();
}

class _MixDetailScreenState extends State<MixDetailScreen> {
  final _scroll = ScrollController();
  // Past this offset the title has scrolled under the top bar.
  static const double _collapseAt = 300;
  final _collapsed = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(
        () => _collapsed.value = _scroll.offset > _collapseAt);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _collapsed.dispose();
    super.dispose();
  }

  /// "2 hr 31 min" / "48 min"; empty when no track has a duration.
  static String _totalLength(List<MixTrack> tracks) {
    final total =
        tracks.fold<Duration>(Duration.zero, (a, t) => a + t.durationValue);
    if (total == Duration.zero) return '';
    final h = total.inHours, m = total.inMinutes.remainder(60);
    return h > 0 ? '$h hr $m min' : '${total.inMinutes} min';
  }

  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PlayerController>();
    final mix = widget.mix;
    final tracks = mix.tracks;
    final top = MediaQuery.paddingOf(context).top;
    final length = _totalLength(tracks);
    final meta = [
      'Mix',
      '${mix.trackCount} ${mix.trackCount == 1 ? 'song' : 'songs'}',
      if (length.isNotEmpty) length,
    ].join(' · ');

    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: ScreenWithMiniPlayer(
        child: Stack(
          children: [
            CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(AppSpacing.screenMargin,
                        top + 68, AppSpacing.screenMargin, 24),
                    child: Column(
                      children: [
                        Container(
                          decoration: const BoxDecoration(
                            borderRadius:
                                BorderRadius.all(Radius.circular(AppRadius.xl)),
                            boxShadow: [
                              BoxShadow(
                                  color: Color(0x99000000),
                                  blurRadius: 48,
                                  offset: Offset(0, 20)),
                            ],
                          ),
                          // mix.image is the artwork chosen by the mix service.
                          child: ArtImage(
                              url: mix.image, size: 200, radius: AppRadius.xl),
                        ),
                        const SizedBox(height: 24),
                        Text(mix.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.heading(size: 28),
                            textAlign: TextAlign.center),
                        const SizedBox(height: 6),
                        Text(meta,
                            style: AppText.subtitle(),
                            textAlign: TextAlign.center),
                      ],
                    ),
                  ),
                ),
                if (tracks.isEmpty)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: Icons.queue_music_rounded,
                      title: 'Mix unavailable',
                      message:
                          'This mix has no tracks right now. Try again later.',
                    ),
                  )
                else ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                          AppSpacing.screenMargin, 0, AppSpacing.screenMargin, 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: PrimaryButton(
                              label: 'Play',
                              icon: Icons.play_arrow_rounded,
                              onTap: () => pc.playAllMedia(
                                  tracks.map((t) => t.toMediaItem()).toList()),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.rowGap),
                          Expanded(
                            child: SecondaryButton(
                              label: 'Shuffle',
                              icon: Icons.shuffle_rounded,
                              onTap: () => pc.playShuffledMedia(
                                  tracks.map((t) => t.toMediaItem()).toList()),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (_, i) {
                        final t = tracks[i];
                        return TrackTile(
                          imageUrl: sizedThumb(t.thumbnail, ThumbnailSize.tile),
                          title: t.title,
                          subtitle: t.artist,
                          trailingText: t.duration,
                          onTap: () => pc.playAllMedia(
                              tracks.map((x) => x.toMediaItem()).toList(),
                              startIndex: i),
                        );
                      },
                      childCount: tracks.length,
                    ),
                  ),
                ],
                const SliverToBoxAdapter(child: SizedBox(height: 96)),
              ],
            ),
            // Behind the status bar + collapsed bar, fade the list into the
            // canvas so rows never read through the system icons.
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: top + 84,
              child: IgnorePointer(
                child: ValueListenableBuilder<bool>(
                  valueListenable: _collapsed,
                  builder: (_, collapsed, __) => AnimatedOpacity(
                    duration: const Duration(milliseconds: 180),
                    opacity: collapsed ? 1 : 0,
                    child: const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            AppColors.canvas,
                            Color(0xE60B0B0F),
                            Color(0x000B0B0F),
                          ],
                          stops: [0, 0.6, 1],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // ── Floating top bar: a round back button over the art, which
            //    gains a glass pill + the title once the header scrolls away.
            Positioned(
              left: 12,
              right: 12,
              top: top + 8,
              child: ValueListenableBuilder<bool>(
                valueListenable: _collapsed,
                builder: (_, collapsed, __) {
                  final bar = Row(
                    children: [
                      const AppBackButton(),
                      Expanded(
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 180),
                          opacity: collapsed ? 1 : 0,
                          child: Text(mix.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: AppText.navTitle()),
                        ),
                      ),
                      const SizedBox(width: 44), // balances the back button
                    ],
                  );
                  return AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: collapsed
                        ? GlassContainer(
                            key: const ValueKey('glass'),
                            radius: AppRadius.pill,
                            blur: 30,
                            padding: const EdgeInsets.all(6),
                            child: bar,
                          )
                        : Padding(
                            key: const ValueKey('bare'),
                            padding: const EdgeInsets.all(6),
                            child: bar,
                          ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
