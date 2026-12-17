// ui/home/home_screen.dart
//
// Personalized home (v2 layout, references/gravity_music_v2/home). Sections
// are backed by REAL signals only:
//   • greeting           → local time of day
//   • Today's mix (hero) → the first on-device personalized mix
//   • Jump back in       → Liked songs + recently played + your playlists
//   • Your top songs     → on-device ListeningHistory (home_shelves.topSongs)
//   • Made for you       → the remaining personalized mixes (curated fallback)
//   • Popular on Gravity → CommunityService (nightly aggregate, cached 24h),
//                          rotated daily on-device
//   • Rediscover         → liked + history not heard in 30 days (on-device)
//   • Your playlists     → LibraryService.getPlaylists()
// Playback is delegated to PlayerController. The on-device sections recompute
// whenever the current song changes, so a play shows up immediately; the
// community shelf costs at most one small request per day.

import 'package:get/get.dart';
import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../controllers/player_controller.dart';
import '../../services/cloud/community_service.dart';
import '../../services/home_shelves.dart';
import '../../services/library_service.dart';
import '../../services/listening_history_service.dart';
import '../../services/mixes_service.dart';
import '../../services/personalized_mixes_service.dart';
import '../../services/recommendation_service.dart';
import '../../services/thumb_util.dart';
import '../app_theme.dart';
import '../library/library_screen.dart';
import '../notices/status_card.dart';
import '../shell/responsive.dart';
import '../theme/glass.dart';
import '../theme/motion.dart';
import '../ui_helpers.dart';
import '../widgets/common_widgets.dart';
import '../widgets/track_actions.dart';
import 'mix_detail_screen.dart';

// ── Controller ───────────────────────────────────────────────────────────────

class HomeController extends GetxController {
  /// Curated mixes for the "Made For You" section (saragama /mixes endpoint).
  final mixes = <Mix>[].obs;
  final loadingMixes = false.obs;

  /// "Popular on Gravity" candidates (≤80); the shelf shows a daily rotation.
  final popular = <RecommendedTrack>[].obs;

  @override
  void onInit() {
    super.onInit();
    loadMixes();
    loadCommunity();
  }

  /// Cached for 24h inside CommunityService, so calling this again (e.g. on
  /// pull-to-refresh) only touches the network once the day's copy expires.
  Future<void> loadCommunity() async {
    final home = await CommunityService.home();
    popular.assignAll(home.popular);
  }

  Future<void> loadMixes({bool forceRefresh = false}) async {
    loadingMixes.value = true;
    try {
      // Personalized mixes first; fall back to curated mood mixes when the
      // taste profile is too thin or personalization yields nothing.
      var loaded =
          await PersonalizedMixesService.getMixes(forceRefresh: forceRefresh);
      if (loaded.isEmpty) {
        loaded = await MixesService.getMixes(forceRefresh: forceRefresh);
      }
      mixes.assignAll(loaded);
    } finally {
      loadingMixes.value = false;
    }
  }
}

// ── Screen ───────────────────────────────────────────────────────────────────

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final home = Get.put(HomeController());
    final pc = Get.find<PlayerController>();

    return RefreshIndicator(
      color: AppColors.accent,
      backgroundColor: AppColors.card,
      onRefresh: () => Future.wait(
          [home.loadMixes(forceRefresh: true), home.loadCommunity()]),
      child: CustomScrollView(
        slivers: [
          // ── Large title that collapses into a pinned nav title ──────────
          SliverAppBar(
            pinned: true,
            expandedHeight: 132,
            backgroundColor: AppColors.canvas,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            automaticallyImplyLeading: false,
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.screenMargin),
                child: RoundIconButton(
                  icon: Icons.favorite_rounded,
                  iconColor: AppColors.accent,
                  iconSize: 20,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const LikedSongsScreen())),
                ),
              ),
            ],
            flexibleSpace: FlexibleSpaceBar(
              titlePadding: const EdgeInsetsDirectional.only(
                  start: AppSpacing.screenMargin, bottom: 14),
              expandedTitleScale: 2.0, // 16 → 32 expanded
              title: Text('Gravity',
                  style: GoogleFonts.inter(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                      letterSpacing: -0.25)),
              background: SafeArea(
                bottom: false,
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(
                        left: AppSpacing.screenMargin, bottom: 54),
                    child: Text(greetingForNow(),
                        style: AppText.subtitle(size: 15)),
                  ),
                ),
              ),
            ),
          ),
          // ── Service message / update ready (usually nothing) ─────────
          const SliverToBoxAdapter(child: HomeNotices()),
          // ── Today's mix (hero) ───────────────────────────────────────
          SliverToBoxAdapter(
            child: Obx(() {
              if (home.loadingMixes.value && home.mixes.isEmpty) {
                return const _HeroSkeleton();
              }
              if (home.mixes.isEmpty) return const SizedBox.shrink();
              return _HeroMix(mix: home.mixes.first);
            }),
          ),
          // ── Jump back in ─────────────────────────────────────────────
          SliverToBoxAdapter(
            child: Obx(() {
              pc.currentSong.value; // a new play joins the grid
              final tiles = _jumpBackInTiles(context, pc);
              if (tiles.length < 2) return const SizedBox.shrink();
              return _JumpBackIn(tiles: tiles);
            }),
          ),
          // ── Your top songs (on-device play counts) ───────────────────
          SliverToBoxAdapter(
            child: Obx(() {
              pc.currentSong.value; // recompute after every play
              final top =
                  topSongs(ListeningHistoryService.all(), DateTime.now());
              if (top.length < 3) return const SizedBox.shrink();
              return _TopSongs(tracks: top.take(5).toList());
            }),
          ),
          // ── Made for you (the mixes after the hero) ──────────────────
          SliverToBoxAdapter(
            child: Obx(() {
              final rest = home.mixes.skip(1).toList();
              if (rest.isEmpty) return const SizedBox.shrink();
              return _Carousel(
                title: 'Made for you',
                cardSize: 160,
                children: rest.map((m) {
                  return ArtCard(
                    // mix.image is the artwork chosen by the mix service.
                    imageUrl: m.image,
                    title: m.title,
                    subtitle: '${m.trackCount} songs',
                    overline: 'MIX',
                    size: 160,
                    onTap: () => _openMix(context, m),
                    onLongPress: () => _showMixActions(context, m),
                  );
                }).toList(),
              );
            }),
          ),
          // ── Popular on Gravity (community, rotated daily) ────────────
          SliverToBoxAdapter(
            child: Obx(() {
              if (home.popular.isEmpty) return const SizedBox.shrink();
              return _TrackShelf(
                title: 'Popular on Gravity',
                subtitle: 'What Gravity listeners are keeping',
                cardSize: 140,
                tracks: rotateDaily(home.popular, DateTime.now(), count: 20),
              );
            }),
          ),
          // ── Rediscover (on-device) ───────────────────────────────────
          SliverToBoxAdapter(
            child: Obx(() {
              pc.currentSong.value; // a played song leaves the shelf
              final picks = rediscover(LibraryService.getLiked(),
                  ListeningHistoryService.all(), DateTime.now());
              if (picks.length < 4) return const SizedBox.shrink();
              return _TrackShelf(
                title: 'Rediscover',
                subtitle: "Songs you loved but haven't played lately",
                cardSize: 120,
                tracks: picks,
              );
            }),
          ),
          // ── Your playlists ───────────────────────────────────────────
          SliverToBoxAdapter(child: _PlaylistsRow()),
          // ── Empty fallback for a brand-new install ──────────────────
          SliverToBoxAdapter(child: Obx(() {
            final blank = pc.searchHistory.isEmpty &&
                home.mixes.isEmpty &&
                home.popular.isEmpty &&
                !home.loadingMixes.value &&
                LibraryService.getPlaylists().isEmpty &&
                LibraryService.getLiked().isEmpty;
            if (!blank) return const SizedBox.shrink();
            return const Padding(
              padding: EdgeInsets.only(top: 60),
              child: EmptyState(
                icon: Icons.graphic_eq_rounded,
                title: 'Welcome to Gravity',
                message:
                    'Search for a song to start listening — your home will\nfill up with picks made just for you.',
              ),
            );
          })),
          SliverToBoxAdapter(child: SizedBox(height: bottomDockInset(context))),
        ],
      ),
    );
  }
}

void _openMix(BuildContext context, Mix mix) => Navigator.of(context)
    .push(MaterialPageRoute(builder: (_) => MixDetailScreen(mix: mix)));

// ── Today's mix ──────────────────────────────────────────────────────────────

/// Full-width 200px hero: the mix artwork with a dark gradient rising from
/// the bottom, an eyebrow, the title, a count line, and a coral play button
/// that starts the whole mix without opening it.
class _HeroMix extends StatelessWidget {
  final Mix mix;
  const _HeroMix({required this.mix});

  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PlayerController>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.screenMargin, 8,
          AppSpacing.screenMargin, AppSpacing.section),
      child: Pressable(
        pressedScale: 0.98,
        onTap: () => _openMix(context, mix),
        onLongPress: () => _showMixActions(context, mix),
        child: Container(
          height: 200,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.xl),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x8C000000),
                  blurRadius: 50,
                  offset: Offset(0, 20)),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _HeroCover(url: mix.image),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x000B0B0F), Color(0xE60B0B0F)],
                    stops: [0.15, 1],
                  ),
                ),
              ),
              Positioned(
                left: 20,
                right: 92,
                bottom: 20,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('MADE FOR YOU',
                        style: AppText.label(color: AppColors.textPrimary)),
                    const SizedBox(height: 6),
                    Text(mix.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.heading(size: 26)),
                    const SizedBox(height: 4),
                    Text('${mix.trackCount} songs · refreshed today',
                        style: AppText.subtitle()),
                  ],
                ),
              ),
              Positioned(
                right: 20,
                bottom: 20,
                child: Pressable(
                  onTap: () {
                    if (mix.tracks.isEmpty) return;
                    pc.playAllMedia(
                        mix.tracks.map((t) => t.toMediaItem()).toList());
                  },
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: const BoxDecoration(
                      color: AppColors.accent,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.play_arrow_rounded,
                        color: AppColors.onAccent, size: 32),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The hero's full-bleed artwork, decoded at the card's on-screen width (it
/// is wide, not square, so ArtImage's square sizing doesn't fit).
class _HeroCover extends StatelessWidget {
  final String url;
  const _HeroCover({required this.url});

  @override
  Widget build(BuildContext context) {
    const fallback = ColoredBox(color: AppColors.card);
    if (url.isEmpty) return fallback;
    final w = (MediaQuery.sizeOf(context).width *
            MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(1, 2048);
    return CachedNetworkImage(
      imageUrl: sizedThumb(url, ThumbnailSize.art),
      fit: BoxFit.cover,
      alignment: const Alignment(0, -0.3),
      memCacheWidth: w,
      placeholder: (_, __) => fallback,
      errorWidget: (_, __, ___) => fallback,
    );
  }
}

class _HeroSkeleton extends StatelessWidget {
  const _HeroSkeleton();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.screenMargin, 8,
            AppSpacing.screenMargin, AppSpacing.section),
        child: Container(
          height: 200,
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(AppRadius.xl),
          ),
        ),
      );
}

// ── Jump back in ─────────────────────────────────────────────────────────────

class _Tile {
  final String title;
  final String imageUrl;
  final IconData? icon; // shown instead of art (e.g. Liked songs)
  final VoidCallback onTap;
  const _Tile(
      {required this.title,
      required this.imageUrl,
      required this.onTap,
      this.icon});
}

/// Up to six quick-access tiles: Liked songs first (when there are any), then
/// the most recent plays, topped up with playlists.
List<_Tile> _jumpBackInTiles(BuildContext context, PlayerController pc) {
  final tiles = <_Tile>[];
  if (LibraryService.getLiked().isNotEmpty) {
    tiles.add(_Tile(
      title: 'Liked songs',
      imageUrl: '',
      icon: Icons.favorite_rounded,
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const LikedSongsScreen())),
    ));
  }
  for (final t in pc.searchHistory) {
    if (tiles.length >= 6) break;
    tiles.add(_Tile(
      title: t.title,
      imageUrl: sizedThumb(t.thumbnail, ThumbnailSize.tile),
      onTap: () => pc.playWithRecommendations(
        t.videoId,
        title: t.title,
        artist: t.artist,
        thumbnail: t.thumbnail,
        duration: t.durationValue,
      ),
    ));
  }
  for (final pl in LibraryService.getPlaylists()) {
    if (tiles.length >= 6) break;
    tiles.add(_Tile(
      title: pl.name,
      imageUrl: sizedThumb(pl.thumbnailUrl, ThumbnailSize.tile),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PlaylistDetailScreen(playlistId: pl.id))),
    ));
  }
  // An odd count leaves a hole in the 2-column grid.
  return tiles.length.isOdd ? tiles.sublist(0, tiles.length - 1) : tiles;
}

class _JumpBackIn extends StatelessWidget {
  final List<_Tile> tiles;
  const _JumpBackIn({required this.tiles});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.section),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(title: 'Jump back in'),
          Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: AppSpacing.screenMargin),
            child: Column(
              children: [
                for (var r = 0; r < tiles.length; r += 2) ...[
                  if (r > 0) const SizedBox(height: AppSpacing.rowGap),
                  Row(children: [
                    Expanded(child: _JumpTile(tile: tiles[r])),
                    const SizedBox(width: AppSpacing.rowGap),
                    Expanded(child: _JumpTile(tile: tiles[r + 1])),
                  ]),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _JumpTile extends StatelessWidget {
  final _Tile tile;
  const _JumpTile({required this.tile});

  @override
  Widget build(BuildContext context) {
    return Pressable(
      pressedScale: 0.97,
      onTap: tile.onTap,
      child: Container(
        height: 56,
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(AppRadius.thumb),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            SizedBox(
              width: 56,
              height: 56,
              child: tile.icon != null
                  ? Container(
                      color: const Color(0xFF410002),
                      child: Icon(tile.icon, color: AppColors.accent, size: 24),
                    )
                  : ArtImage(url: tile.imageUrl, size: 56, radius: 0),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(prettyTitle(tile.title),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.trackTitle(size: 14).copyWith(height: 1.3)),
            ),
            const SizedBox(width: 10),
          ],
        ),
      ),
    );
  }
}

// ── Your top songs ───────────────────────────────────────────────────────────

/// A numbered 1–5 list. Tapping a row plays the list from that row.
class _TopSongs extends StatelessWidget {
  final List<RecommendedTrack> tracks;
  const _TopSongs({required this.tracks});

  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PlayerController>();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.section - 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(title: 'Your top songs'),
          for (var i = 0; i < tracks.length; i++)
            Pressable(
              pressedScale: 0.98,
              onTap: () => pc.playAllMedia(
                  tracks.map((t) => t.toMediaItem()).toList(),
                  startIndex: i),
              onLongPress: () => showTrackActionsSheet(
                context,
                videoId: tracks[i].videoId,
                title: tracks[i].title,
                artist: tracks[i].artist,
                thumbnail: tracks[i].thumbnail,
                duration: tracks[i].durationValue == Duration.zero
                    ? null
                    : tracks[i].durationValue,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.screenMargin, vertical: 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 28,
                      child: Text('${i + 1}',
                          style: AppText.section(size: 20).copyWith(
                              color: AppColors.textTertiary,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ])),
                    ),
                    ArtImage(
                        url:
                            sizedThumb(tracks[i].thumbnail, ThumbnailSize.tile),
                        size: 56),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(prettyTitle(tracks[i].title),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.trackTitle()),
                          const SizedBox(height: 2),
                          Text(prettyTitle(tracks[i].artist),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.subtitle()),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ── Shelves ──────────────────────────────────────────────────────────────────

/// A shelf of songs. Tapping a card plays the whole shelf from that card (so
/// it behaves like a short playlist, with autoplay continuing after it);
/// long-press opens the usual track actions.
class _TrackShelf extends StatelessWidget {
  final String title;
  final String? subtitle;
  final double cardSize;
  final List<RecommendedTrack> tracks;
  const _TrackShelf({
    required this.title,
    required this.tracks,
    this.subtitle,
    this.cardSize = 140,
  });

  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PlayerController>();
    return _Carousel(
      title: title,
      subtitle: subtitle,
      cardSize: cardSize,
      children: [
        for (var i = 0; i < tracks.length; i++)
          ArtCard(
            imageUrl: sizedThumb(tracks[i].thumbnail, ThumbnailSize.card),
            title: tracks[i].title,
            subtitle: tracks[i].artist,
            size: cardSize,
            onTap: () => pc.playAllMedia(
                tracks.map((t) => t.toMediaItem()).toList(),
                startIndex: i),
            onLongPress: () => showTrackActionsSheet(
              context,
              videoId: tracks[i].videoId,
              title: tracks[i].title,
              artist: tracks[i].artist,
              thumbnail: tracks[i].thumbnail,
              duration: tracks[i].durationValue == Duration.zero
                  ? null
                  : tracks[i].durationValue,
            ),
          ),
      ],
    );
  }
}

class _PlaylistsRow extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final playlists = LibraryService.getPlaylists();
    if (playlists.isEmpty) return const SizedBox.shrink();
    return _Carousel(
      title: 'Your playlists',
      cardSize: 140,
      children: playlists.map((pl) {
        return ArtCard(
          imageUrl: sizedThumb(pl.thumbnailUrl, ThumbnailSize.card),
          title: pl.name,
          subtitle: '${pl.tracks.length} songs',
          size: 140,
          onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => PlaylistDetailScreen(playlistId: pl.id))),
        );
      }).toList(),
    );
  }
}

/// Quick actions for a "Made For You" mix: play or shuffle its whole track
/// list without opening the detail screen. Mixes carry their tracks inline, so
/// this needs no extra request.
void _showMixActions(BuildContext context, Mix mix) {
  final pc = Get.find<PlayerController>();
  final tracks = mix.tracks;

  void run(void Function(List<MediaItem>) play) {
    Navigator.pop(context);
    if (tracks.isEmpty) {
      Get.snackbar('Mix unavailable', 'This mix has no tracks right now.',
          snackPosition: SnackPosition.BOTTOM,
          backgroundColor: AppColors.card,
          colorText: AppColors.white,
          duration: const Duration(seconds: 2));
      return;
    }
    play(tracks.map((t) => t.toMediaItem()).toList());
  }

  showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (sheetCtx) => GlassContainer(
      radius: AppRadius.xl,
      fill: AppColors.card.withOpacity(0.72),
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SheetHandle(),
            const SizedBox(height: 8),
            ListTile(
              title: Text(mix.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.title(size: 15)),
              subtitle: Text('${mix.trackCount} songs',
                  style: AppText.subtitle(size: 13)),
            ),
            const Divider(height: 8, color: AppColors.glassBorder),
            ListTile(
              leading:
                  const Icon(Icons.play_arrow_rounded, color: Colors.white),
              title: Text('Play all', style: AppText.title(size: 15)),
              onTap: () => run(pc.playAllMedia),
            ),
            ListTile(
              leading: const Icon(Icons.shuffle_rounded, color: Colors.white),
              title: Text('Shuffle play', style: AppText.title(size: 15)),
              onTap: () => run(pc.playShuffledMedia),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Horizontal scrolling section with a header. Starts at the page margin and
/// bleeds off the right edge so the next card peeks in.
class _Carousel extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final double cardSize;
  const _Carousel({
    required this.title,
    required this.children,
    this.subtitle,
    this.cardSize = 140,
  });

  @override
  Widget build(BuildContext context) {
    // Room under the art for a title + subtitle line at the current text scale.
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.section),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(title: title, subtitle: subtitle),
          SizedBox(
            // 10 gap + 2 between lines + two Inter lines (15 & 13 at ~1.21
            // line height ≈ 34) scaled, plus headroom for rounding.
            height: cardSize + 16 + 40 * textScale,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.screenMargin),
              itemCount: children.length,
              separatorBuilder: (_, __) =>
                  const SizedBox(width: AppSpacing.rowGap),
              itemBuilder: (_, i) => children[i],
            ),
          ),
        ],
      ),
    );
  }
}
