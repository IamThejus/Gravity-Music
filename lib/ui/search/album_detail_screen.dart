// ui/search/album_detail_screen.dart
//
// Opens an album (from a search hit) as a playlist: hero header (cover, title,
// artist • year • N songs), Play / Shuffle, and the track list — mirroring
// MixDetailScreen. Unlike a Mix, an album search hit carries only its header,
// so the track list is resolved on open via AlbumService (24h cached) with a
// loading state. Playback is delegated to PlayerController (no logic here).

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/player_controller.dart';
import '../../services/album_service.dart';
import '../../services/thumb_util.dart';
import '../app_theme.dart';
import '../ui_helpers.dart';
import '../widgets/common_widgets.dart';
import '../widgets/mini_player.dart';
import '../widgets/track_actions.dart';

class AlbumDetailScreen extends StatefulWidget {
  final Album album;
  const AlbumDetailScreen({super.key, required this.album});

  @override
  State<AlbumDetailScreen> createState() => _AlbumDetailScreenState();
}

class _AlbumDetailScreenState extends State<AlbumDetailScreen> {
  final _pc = Get.find<PlayerController>();
  AlbumDetail? _detail;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    final detail = await AlbumService.getAlbum(widget.album.browseId);
    if (!mounted) return;
    setState(() {
      _detail = detail;
      _loading = false;
      _failed = detail == null || detail.tracks.isEmpty;
    });
  }

  @override
  Widget build(BuildContext context) {
    final album = widget.album;
    // Header falls back to the search-hit metadata until the detail resolves.
    final title =
        _detail?.title.isNotEmpty == true ? _detail!.title : album.title;
    final artist =
        _detail?.artist.isNotEmpty == true ? _detail!.artist : album.artist;
    final year = _detail?.year.isNotEmpty == true ? _detail!.year : album.year;
    final cover = _detail?.thumbnail.isNotEmpty == true
        ? _detail!.thumbnail
        : album.thumbnail;
    final tracks = _detail?.tracks ?? const [];

    final metaParts = <String>[
      if (year.isNotEmpty) year,
      if (artist.isNotEmpty) artist,
      if (tracks.isNotEmpty) '${tracks.length} songs',
    ];

    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: ScreenWithMiniPlayer(
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              backgroundColor: AppColors.canvas,
              pinned: true,
              expandedHeight:
                  300 + 80 * MediaQuery.textScalerOf(context).scale(1),
              leadingWidth: kAppBarLeadingWidth,
              leading: const AppBarBackButton(),
              flexibleSpace: DetailHeaderSpace(
                title: prettyTitle(title),
                background: Padding(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.screenMargin, 80, AppSpacing.screenMargin, 12),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      ArtImage(
                          url: sizedThumb(cover, ThumbnailSize.art),
                          size: 180,
                          radius: AppRadius.xl),
                      const SizedBox(height: 20),
                      Flexible(
                        child: Text(prettyTitle(title),
                            style: AppText.heading(size: 28),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis),
                      ),
                      const SizedBox(height: 6),
                      if (metaParts.isNotEmpty)
                        Text(metaParts.join(' · '),
                            style: AppText.subtitle(),
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
              ),
            ),
            if (_loading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                    child: CircularProgressIndicator(color: Colors.white)),
              )
            else if (_failed)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const EmptyState(
                        icon: Icons.album_rounded,
                        title: 'Album unavailable',
                        message: 'Could not load this album. Check your '
                            'connection and try again.',
                      ),
                      const SizedBox(height: AppSpacing.gutter),
                      SecondaryButton(
                          label: 'Retry',
                          icon: Icons.refresh_rounded,
                          onTap: _load),
                    ],
                  ),
                ),
              )
            else ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.screenMargin, 8,
                      AppSpacing.screenMargin, AppSpacing.gutter),
                  child: Row(
                    children: [
                      Expanded(
                        child: PrimaryButton(
                          label: 'Play',
                          icon: Icons.play_arrow_rounded,
                          onTap: () => _pc.playAllMedia(
                              tracks.map((t) => t.toMediaItem()).toList()),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.gutter),
                      Expanded(
                        child: SecondaryButton(
                          label: 'Shuffle',
                          icon: Icons.shuffle_rounded,
                          onTap: () => _pc.playShuffledMedia(
                              tracks.map((t) => t.toMediaItem()).toList()),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, i) {
                    final t = tracks[i];
                    return SwipeToQueue(
                      slot: i,
                      videoId: t.videoId,
                      title: t.title,
                      artist: t.artistLine,
                      thumbnail: t.thumbnail,
                      duration: t.durationValue,
                      child: TrackTile(
                        imageUrl: sizedThumb(t.thumbnail, ThumbnailSize.tile),
                        title: t.title,
                        subtitle: t.artistLine,
                        trailingText: t.duration,
                        onTap: () => _pc.playAllMedia(
                            tracks.map((x) => x.toMediaItem()).toList(),
                            startIndex: i),
                        onLongPress: () => showTrackActionsSheet(
                          context,
                          videoId: t.videoId,
                          title: t.title,
                          artist: t.artistLine,
                          thumbnail: t.thumbnail,
                          duration: t.durationValue,
                        ),
                      ),
                    );
                  },
                  childCount: tracks.length,
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 96)),
            ],
          ],
        ),
      ),
    );
  }
}
