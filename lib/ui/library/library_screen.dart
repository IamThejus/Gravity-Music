// ui/library/library_screen.dart
//
// Library tab + Liked Songs and Playlist detail screens. All data comes from
// the existing LibraryService (Hive-backed liked songs + local playlists) and
// playback is delegated to PlayerController.playAllMedia. No mock data.

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../controllers/download_controller.dart';
import '../../controllers/import_controller.dart';
import '../../controllers/player_controller.dart';
import '../../controllers/playlist_download_controller.dart';
import '../../services/cloud/sync_service.dart';
import '../../services/library_service.dart';
import '../../services/thumb_util.dart';
import '../app_theme.dart';
import '../theme/motion.dart';
import '../shell/responsive.dart';
import '../ui_helpers.dart';
import '../widgets/common_widgets.dart';
import '../widgets/mini_player.dart';
import '../widgets/track_actions.dart';
import '../settings/settings_screen.dart';
import 'import_playlist.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final _import = Get.find<ImportController>();
  Worker? _jobsWorker;

  void _refresh() => setState(() {});

  @override
  void initState() {
    super.initState();
    // Rebuild (coarsely) when an import is added / removed / fails, so its
    // placeholder tile appears or disappears. Per-tile progress updates ride
    // on the tile's own Obx, so this doesn't fire every animation frame.
    _jobsWorker = ever(_import.jobs, (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _jobsWorker?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild whenever the library box changes (e.g. a playlist created from
    // the Now Playing sheet) — this tab stays mounted, so without this it
    // would show stale data until manually refreshed.
    return ValueListenableBuilder(
      valueListenable: Hive.box('LibraryBox').listenable(),
      builder: (context, _, __) => _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final liked = LibraryService.getLiked();
    final playlists = LibraryService.getPlaylists();
    final jobs = _import.jobs.toList();

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                AppSpacing.screenMargin,
                MediaQuery.of(context).padding.top + 16,
                AppSpacing.screenMargin,
                AppSpacing.stackMd),
            child: Row(
              children: [
                Expanded(
                    child: Text('Library', style: AppText.heading(size: 32))),
                RoundIconButton(
                  icon: Icons.settings_outlined,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const SettingsScreen())),
                ),
                const SizedBox(width: 12),
                RoundIconButton(
                  icon: Icons.add_rounded,
                  onTap: () => _createPlaylist(context),
                ),
              ],
            ),
          ),
        ),
        // ── Shortcut cards ──────────────────────────────────────────────
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.screenMargin, 0,
                AppSpacing.screenMargin, AppSpacing.rowGap),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _ShortcutCard(
                      icon: Icons.favorite_rounded,
                      iconColor: AppColors.accent,
                      chipColor: const Color(0xFF410002),
                      title: 'Liked songs',
                      subtitle: Text(
                          '${liked.length} ${liked.length == 1 ? 'song' : 'songs'}',
                          style: AppText.subtitle()),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const LikedSongsScreen())),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.rowGap),
                  Expanded(
                    child: _ShortcutCard(
                      icon: Icons.download_rounded,
                      iconColor: AppColors.mint,
                      chipColor: AppColors.mintDim,
                      title: 'Downloads',
                      subtitle: Obx(() {
                        final n =
                            Get.find<DownloadController>().downloads.length;
                        return Text(
                            n == 0 ? 'Saved offline' : '$n saved offline',
                            style: AppText.subtitle(color: AppColors.mint));
                      }),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const DownloadsScreen())),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // ── Cloud sync account (only when Supabase is configured) ────────
        const SliverToBoxAdapter(child: _AccountRow()),
        // ── Playlists grid ──────────────────────────────────────────────
        if (playlists.isEmpty && jobs.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenMargin, 48, AppSpacing.screenMargin, 0),
              child: Column(
                children: [
                  const EmptyState(
                    icon: Icons.music_note_outlined,
                    title: 'No playlists yet',
                    message:
                        'Create one or bring your playlists from other apps',
                  ),
                  const SizedBox(height: 32),
                  SizedBox(
                    width: double.infinity,
                    child: PrimaryButton(
                      label: 'Create playlist',
                      onTap: () => _createPlaylist(context),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.rowGap),
                  SizedBox(
                    width: double.infinity,
                    child: SecondaryButton(
                      label: 'Import from Spotify, Apple Music or YouTube',
                      onTap: () => showImportPlaylistSheet(context),
                    ),
                  ),
                ],
              ),
            ),
          )
        else ...[
          SliverPadding(
            padding: const EdgeInsets.only(top: AppSpacing.section - 8),
            sliver: SliverToBoxAdapter(
              child: SectionHeader(
                title: 'Playlists',
                action: _SmallPill(
                  label: 'Import',
                  onTap: () => showImportPlaylistSheet(context),
                ),
              ),
            ),
          ),
          SliverPadding(
            padding:
                const EdgeInsets.symmetric(horizontal: AppSpacing.screenMargin),
            sliver: Builder(builder: (context) {
              final cols = gridColumns(MediaQuery.sizeOf(context).width);
              return SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  crossAxisSpacing: AppSpacing.rowGap,
                  mainAxisSpacing: AppSpacing.section - 8,
                  // Square cover + 10 gap + two text lines (scaled).
                  mainAxisExtent: (MediaQuery.sizeOf(context).width -
                              AppSpacing.screenMargin * 2 -
                              AppSpacing.rowGap * (cols - 1)) /
                          cols +
                      16 +
                      44 * MediaQuery.textScalerOf(context).scale(1),
                ),
                delegate: SliverChildBuilderDelegate(
                  (_, i) {
                    // In-progress imports render first as placeholder tiles, then
                    // the real playlists.
                    if (i < jobs.length) {
                      return _ImportingTile(job: jobs[i]);
                    }
                    final pl = playlists[i - jobs.length];
                    return _PlaylistTile(
                      playlist: pl,
                      onTap: () async {
                        await Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) =>
                                PlaylistDetailScreen(playlistId: pl.id)));
                        _refresh();
                      },
                    );
                  },
                  childCount: jobs.length + playlists.length,
                ),
              );
            }),
          ),
        ],
        SliverToBoxAdapter(child: SizedBox(height: bottomDockInset(context))),
      ],
    );
  }

  Future<void> _createPlaylist(BuildContext context) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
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
    if (name != null && name.isNotEmpty) {
      LibraryService.createPlaylist(name);
      _refresh();
    }
  }
}

/// Placeholder tile for an in-progress (or failed) playlist import. Shows a
/// progress ring as the cover while importing; on failure becomes a tap-to-
/// retry tile with a dismiss button. Replaced by a real ArtCard once the
/// import resolves and saves a LocalPlaylist.
class _ImportingTile extends StatelessWidget {
  final ImportJob job;
  const _ImportingTile({required this.job});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final failed = job.failed.value;
      final progress = job.progress.value;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: failed ? () => Get.find<ImportController>().retry(job) : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: [
                    Center(
                      child: failed
                          ? Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.refresh_rounded,
                                    color: AppColors.textSecondaryHi, size: 34),
                                const SizedBox(height: 8),
                                Text('Tap to retry',
                                    style: AppText.caption(
                                        color: AppColors.textSecondaryHi)),
                              ],
                            )
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 46,
                                  height: 46,
                                  child: CircularProgressIndicator(
                                    value: progress <= 0 ? null : progress,
                                    strokeWidth: 3,
                                    color: AppColors.accent,
                                    backgroundColor: AppColors.glassFillActive,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text('${(progress * 100).round()}%',
                                    style: AppText.caption(
                                        color: AppColors.textSecondaryHi)),
                              ],
                            ),
                    ),
                    if (failed)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: GestureDetector(
                          onTap: () =>
                              Get.find<ImportController>().dismiss(job),
                          child: Container(
                            padding: const EdgeInsets.all(4),
                            decoration: const BoxDecoration(
                              color: Colors.black54,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.close_rounded,
                                size: 16, color: Colors.white),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(prettyTitle(job.name),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.trackTitle()),
            const SizedBox(height: 2),
            Text(failed ? 'Import failed' : 'Importing…',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.subtitle(
                    color: failed ? AppColors.accent : AppColors.mint)),
          ],
        ),
      );
    });
  }
}

/// Playlist-detail app-bar action: download / downloading / downloaded.
/// Tapping starts a background download (or removes the offline copy when
/// already downloaded). Never blocks playback.
class _PlaylistDownloadAction extends StatelessWidget {
  final LocalPlaylist playlist;
  const _PlaylistDownloadAction({required this.playlist});

  @override
  Widget build(BuildContext context) {
    final c = Get.find<PlaylistDownloadController>();
    return Obx(() {
      if (c.isDownloading(playlist.id)) {
        final p = c.progressFor(playlist.id);
        return Padding(
          padding: const EdgeInsets.all(14),
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              value: p <= 0 ? null : p,
              strokeWidth: 2,
              color: AppColors.accent,
              backgroundColor: Colors.white24,
            ),
          ),
        );
      }
      final downloaded = c.isDownloaded(playlist.id);
      return IconButton(
        icon: Icon(
          downloaded ? Icons.download_done_rounded : Icons.download_rounded,
          color: downloaded ? AppColors.mint : Colors.white,
        ),
        onPressed: () {
          if (downloaded) {
            c.removeDownload(playlist);
            Get.snackbar('Removed download',
                'Offline copy of “${playlist.name}” deleted',
                snackPosition: SnackPosition.BOTTOM,
                backgroundColor: AppColors.card,
                colorText: AppColors.white,
                duration: const Duration(seconds: 2));
          } else {
            c.download(playlist);
            Get.snackbar('Downloading playlist',
                'Keep Gravity open until it’s done. If you close it, it '
                'carries on next time.',
                snackPosition: SnackPosition.BOTTOM,
                backgroundColor: AppColors.card,
                colorText: AppColors.white,
                duration: const Duration(seconds: 3));
          }
        },
      );
    });
  }
}

/// A half-width Library shortcut (Liked songs / Downloads): a tinted icon
/// chip over a title and a one-line status.
class _ShortcutCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color chipColor;
  final String title;
  final Widget subtitle;
  final VoidCallback onTap;

  const _ShortcutCard({
    required this.icon,
    required this.iconColor,
    required this.chipColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Pressable(
      pressedScale: 0.97,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: chipColor,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Icon(icon, color: iconColor, size: 22),
            ),
            const SizedBox(height: 20),
            Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.trackTitle()),
            const SizedBox(height: 2),
            DefaultTextStyle.merge(
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              child: subtitle,
            ),
          ],
        ),
      ),
    );
  }
}

/// A quiet 36px text pill used as a section action ("Import").
class _SmallPill extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _SmallPill({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.surfaceSelected,
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Text(label, style: AppText.trackTitle(size: 14)),
      ),
    );
  }
}

/// A playlist in the Library grid: a mosaic cover, its name, and either the
/// song count or (in mint) its offline-download state.
class _PlaylistTile extends StatelessWidget {
  final LocalPlaylist playlist;
  final VoidCallback onTap;
  const _PlaylistTile({required this.playlist, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final dl = Get.find<PlaylistDownloadController>();
    final count = playlist.tracks.length;
    return Pressable(
      pressedScale: 0.97,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: PlaylistMosaic(playlist: playlist),
          ),
          const SizedBox(height: 10),
          Text(prettyTitle(playlist.name),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.trackTitle()),
          const SizedBox(height: 2),
          Obx(() {
            if (dl.isDownloading(playlist.id)) {
              final p = (dl.progressFor(playlist.id) * 100).round();
              return Text('Downloading $p%',
                  maxLines: 1, style: AppText.subtitle(color: AppColors.mint));
            }
            final songs = '$count ${count == 1 ? 'song' : 'songs'}';
            return Text(
                dl.isDownloaded(playlist.id) ? '$songs · offline' : songs,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.subtitle(
                    color: dl.isDownloaded(playlist.id)
                        ? AppColors.mint
                        : AppColors.textSecondary));
          }),
        ],
      ),
    );
  }
}

/// A playlist cover: a 2×2 grid of its first four distinct artworks, or the
/// first artwork alone when it has fewer than four.
class PlaylistMosaic extends StatelessWidget {
  final LocalPlaylist playlist;
  final double radius;
  const PlaylistMosaic(
      {super.key, required this.playlist, this.radius = AppRadius.card});

  @override
  Widget build(BuildContext context) {
    final arts = <String>[];
    for (final t in playlist.tracks) {
      final url = t.thumbnail;
      if (url.isNotEmpty && !arts.contains(url)) arts.add(url);
      if (arts.length == 4) break;
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: LayoutBuilder(builder: (context, c) {
        if (arts.length < 4) {
          return ArtImage(
              url: sizedThumb(
                  arts.isEmpty ? '' : arts.first, ThumbnailSize.card),
              size: c.maxWidth,
              radius: 0);
        }
        final half = (c.maxWidth - 2) / 2;
        Widget cell(int i) => ArtImage(
            url: sizedThumb(arts[i], ThumbnailSize.card),
            size: half,
            radius: 0);
        return ColoredBox(
          color: AppColors.canvas,
          child: Column(
            children: [
              Row(children: [cell(0), const SizedBox(width: 2), cell(1)]),
              const SizedBox(height: 2),
              Row(children: [cell(2), const SizedBox(width: 2), cell(3)]),
            ],
          ),
        );
      }),
    );
  }
}

// ── Cloud sync account row ───────────────────────────────────────────────────

/// Sign-in / account tile for optional cloud sync. Renders nothing unless
/// Supabase is configured (SyncService registered). Signed out → "Sign in to
/// sync"; signed in → email + live sync status, tap for Sync now / Sign out.
class _AccountRow extends StatefulWidget {
  const _AccountRow();

  @override
  State<_AccountRow> createState() => _AccountRowState();
}

class _AccountRowState extends State<_AccountRow> {
  @override
  void initState() {
    super.initState();
    // SyncService is registered asynchronously at startup: Supabase initialises
    // AFTER the first frame, then the controller is put. The Library is built
    // (inside the IndexedStack) before that finishes, so a bare
    // Get.isRegistered check runs too early and never re-evaluates. Poll briefly
    // and rebuild once the controller registers, so the account row appears.
    if (!Get.isRegistered<SyncService>()) _awaitRegistration();
  }

  Future<void> _awaitRegistration() async {
    for (var i = 0; i < 40; i++) {
      await Future.delayed(const Duration(milliseconds: 300));
      if (!mounted) return;
      if (Get.isRegistered<SyncService>()) {
        setState(() {});
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<SyncService>()) return const SizedBox.shrink();
    final sync = SyncService.to;

    return Obx(() {
      final signedIn = sync.isSignedIn;
      final status = sync.status.value;

      final String title;
      final String subtitle;
      if (!signedIn) {
        title = 'Sign in to sync';
        subtitle = 'Back up liked songs & playlists';
      } else {
        title = sync.email ?? 'Signed in';
        subtitle = switch (status) {
          SyncStatus.syncing => 'Syncing…',
          SyncStatus.error => 'Sync failed — tap to retry',
          SyncStatus.idle => 'Synced',
        };
      }

      return Padding(
        padding:
            const EdgeInsets.symmetric(horizontal: AppSpacing.screenMargin),
        child: GestureDetector(
          onTap: () {
            AppHaptics.light();
            signedIn ? _showAccountSheet(context, sync) : _signIn(sync);
          },
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(AppRadius.card),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.surfaceSelected,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Icon(
                    signedIn ? Icons.cloud_done_outlined : Icons.cloud_outlined,
                    color: AppColors.textPrimary,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: AppText.trackTitle(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 2),
                      Text(subtitle,
                          style: AppText.subtitle(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (status == SyncStatus.syncing)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppColors.accent),
                  )
                else
                  Icon(
                      signedIn
                          ? Icons.more_horiz_rounded
                          : Icons.chevron_right_rounded,
                      color: AppColors.textTertiary),
              ],
            ),
          ),
        ),
      );
    });
  }

  Future<void> _signIn(SyncService sync) async {
    try {
      await sync.signIn();
    } catch (e) {
      Get.snackbar('Sign-in failed', e.toString(),
          snackPosition: SnackPosition.BOTTOM,
          backgroundColor: AppColors.card,
          colorText: AppColors.white,
          duration: const Duration(seconds: 3));
    }
  }

  void _showAccountSheet(BuildContext context, SyncService sync) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(AppRadius.lg))),
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Surface WHY a sync failed — the row subtitle only says "Sync
            // failed", which isn't enough to tell a network drop from an auth
            // or permission (RLS) problem.
            Obx(() {
              final err = sync.lastError.value;
              if (err == null || err.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.error_outline_rounded,
                        color: AppColors.accent, size: 18),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(err,
                          style: AppText.subtitle(size: 12.5), maxLines: 4),
                    ),
                  ],
                ),
              );
            }),
            ListTile(
              leading: const Icon(Icons.sync_rounded, color: AppColors.accent),
              title: Text('Sync now', style: AppText.title(size: 15)),
              onTap: () {
                Navigator.pop(context);
                sync.syncNow();
              },
            ),
            ListTile(
              leading: const Icon(Icons.logout_rounded,
                  color: AppColors.textSecondary),
              title: Text('Sign out', style: AppText.title(size: 15)),
              onTap: () {
                Navigator.pop(context);
                sync.signOut();
              },
            ),
          ],
        ),
      ),
    );
  }
}

// ── Liked Songs ────────────────────────────────────────────────────────────

/// Sort picker shared by Liked Songs and playlist detail, so the two can't
/// drift apart. Shows a radio mark against the active mode.
class PlaylistSortMenu extends StatelessWidget {
  final PlaylistSort current;
  final ValueChanged<PlaylistSort> onSelected;

  const PlaylistSortMenu(
      {super.key, required this.current, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<PlaylistSort>(
      icon: const Icon(Icons.sort_rounded, color: Colors.white),
      tooltip: 'Sort',
      color: AppColors.card,
      initialValue: current,
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final mode in PlaylistSort.values)
          PopupMenuItem(
            value: mode,
            child: Row(
              children: [
                Icon(
                  mode == current
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 18,
                  color: mode == current
                      ? AppColors.accent
                      : AppColors.textTertiary,
                ),
                const SizedBox(width: 10),
                Text(mode.label, style: AppText.title(size: 14)),
              ],
            ),
          ),
      ],
    );
  }
}

class LikedSongsScreen extends StatefulWidget {
  const LikedSongsScreen({super.key});

  @override
  State<LikedSongsScreen> createState() => _LikedSongsScreenState();
}

class _LikedSongsScreenState extends State<LikedSongsScreen> {
  late PlaylistSort _sort =
      LibraryService.getPlaylistSort(LibraryService.likedSortKey);

  void _setSort(PlaylistSort next) {
    if (next == _sort) return;
    LibraryService.setPlaylistSort(LibraryService.likedSortKey, next);
    setState(() => _sort = next);
  }

  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PlayerController>();
    final liked = LibraryService.getLiked();
    // Liked songs are stored newest-first (like() inserts at 0), unlike
    // playlists which append — apply() needs telling so untimestamped entries
    // don't sort backwards.
    final visible = _sort.apply(liked, storedNewestFirst: true);

    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: ScreenWithMiniPlayer(
        reserveSpace: true,
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              backgroundColor: AppColors.canvas,
              pinned: true,
              leadingWidth: kAppBarLeadingWidth,
              leading: const AppBarBackButton(),
              title: Text('Liked songs', style: AppText.navTitle()),
              // Icon edges land on the screen margin, mirroring the back button.
              actionsPadding:
                  const EdgeInsets.only(right: AppSpacing.screenMargin - 12),
              actions: [
                if (liked.isNotEmpty)
                  PlaylistSortMenu(current: _sort, onSelected: _setSort),
              ],
            ),
            if (liked.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.favorite_border_rounded,
                  title: 'No liked songs',
                  message: 'Tap the heart on any track to save it here.',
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
                          onTap: () => pc.playAllMedia(
                              visible.map((t) => t.toMediaItem()).toList()),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.gutter),
                      Expanded(
                        child: SecondaryButton(
                          label: 'Shuffle',
                          icon: Icons.shuffle_rounded,
                          onTap: () => pc.playShuffledMedia(
                              visible.map((t) => t.toMediaItem()).toList()),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_sort == PlaylistSort.custom)
                SliverReorderableList(
                  itemCount: visible.length,
                  onReorder: (oldIndex, newIndex) {
                    LibraryService.reorderLiked(oldIndex, newIndex);
                    setState(() {});
                  },
                  itemBuilder: (context, i) => _likedRow(
                    context,
                    pc: pc,
                    tracks: visible,
                    index: i,
                    reorderable: true,
                    onChanged: () => setState(() {}),
                  ),
                )
              else
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => _likedRow(
                      context,
                      pc: pc,
                      tracks: visible,
                      index: i,
                      reorderable: false,
                      onChanged: () => setState(() {}),
                    ),
                    childCount: visible.length,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A liked-songs row. Mirrors [_playlistRow] but unlikes instead of removing
/// from a playlist.
Widget _likedRow(
  BuildContext context, {
  required PlayerController pc,
  required List<LibraryTrack> tracks,
  required int index,
  required bool reorderable,
  required VoidCallback onChanged,
}) {
  final t = tracks[index];
  return SwipeToQueue(
    key: ValueKey('liked-row-${t.videoId}'),
    slot: index,
    videoId: t.videoId,
    title: t.title,
    artist: t.artist,
    thumbnail: t.thumbnail,
    duration: t.durationValue,
    child: TrackTile(
      imageUrl: sizedThumb(t.thumbnail, ThumbnailSize.tile),
      title: t.title,
      subtitle: t.artist,
      onTap: () => pc.playAllMedia(tracks.map((x) => x.toMediaItem()).toList(),
          startIndex: index),
      onLongPress: () => showTrackActionsSheet(
        context,
        videoId: t.videoId,
        title: t.title,
        artist: t.artist,
        thumbnail: t.thumbnail,
        duration: t.durationValue,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.favorite_rounded, color: AppColors.accent),
            onPressed: () {
              LibraryService.unlike(t.videoId);
              onChanged();
            },
          ),
          if (reorderable)
            ReorderableDragStartListener(
              index: index,
              child: const Padding(
                padding: EdgeInsets.only(right: 4),
                child: Icon(Icons.drag_handle_rounded,
                    color: AppColors.textTertiary),
              ),
            ),
        ],
      ),
    ),
  );
}

// ── Playlist detail ──────────────────────────────────────────────────────────

class PlaylistDetailScreen extends StatefulWidget {
  final String playlistId;
  const PlaylistDetailScreen({super.key, required this.playlistId});

  @override
  State<PlaylistDetailScreen> createState() => _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends State<PlaylistDetailScreen> {
  late PlaylistSort _sort = LibraryService.getPlaylistSort(widget.playlistId);

  void _setSort(PlaylistSort next) {
    if (next == _sort) return;
    LibraryService.setPlaylistSort(widget.playlistId, next);
    setState(() => _sort = next);
  }

  LocalPlaylist? get _playlist {
    final all = LibraryService.getPlaylists();
    final i = all.indexWhere((p) => p.id == widget.playlistId);
    return i == -1 ? null : all[i];
  }

  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PlayerController>();
    final pl = _playlist;

    if (pl == null) {
      return const Scaffold(
        backgroundColor: AppColors.canvas,
        body: Center(child: Text('Playlist not found')),
      );
    }

    // What the user sees. The stored order is untouched by sorting; only
    // drag-and-drop rewrites it.
    final visible = _sort.apply(pl.tracks);

    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: ScreenWithMiniPlayer(
        reserveSpace: true,
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              backgroundColor: AppColors.canvas,
              pinned: true,
              expandedHeight:
                  300 + 80 * MediaQuery.textScalerOf(context).scale(1),
              leadingWidth: kAppBarLeadingWidth,
              leading: const AppBarBackButton(),
              // Icon edges land on the screen margin, mirroring the back button.
              actionsPadding:
                  const EdgeInsets.only(right: AppSpacing.screenMargin - 12),
              actions: [
                PlaylistSortMenu(current: _sort, onSelected: _setSort),
                _PlaylistDownloadAction(playlist: pl),
                IconButton(
                  icon: const Icon(Icons.delete_outline_rounded,
                      color: Colors.white),
                  onPressed: () {
                    LibraryService.deletePlaylist(pl.id);
                    Navigator.pop(context);
                  },
                ),
              ],
              flexibleSpace: DetailHeaderSpace(
                title: pl.name,
                // Sort, download and delete: three 48px icon buttons.
                actionsWidth: 3 * 48 + AppSpacing.screenMargin - 12,
                background: Padding(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.screenMargin, 72, AppSpacing.screenMargin, 12),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 180,
                        height: 180,
                        child:
                            PlaylistMosaic(playlist: pl, radius: AppRadius.xl),
                      ),
                      const SizedBox(height: 20),
                      // Flexible + maxLines keeps long imported playlist names
                      // (which can run 3+ lines) from overflowing the header.
                      Flexible(
                        child: Text(pl.name,
                            style: AppText.heading(size: 28),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis),
                      ),
                      const SizedBox(height: 6),
                      Text(
                          '${pl.tracks.length} ${pl.tracks.length == 1 ? 'song' : 'songs'}',
                          style: AppText.subtitle()),
                    ],
                  ),
                ),
              ),
            ),
            if (pl.tracks.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.playlist_add_rounded,
                  title: 'Empty playlist',
                  message: 'Add songs from the player’s “…” menu.',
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
                          onTap: () => pc.playAllMedia(
                              visible.map((t) => t.toMediaItem()).toList()),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.gutter),
                      Expanded(
                        child: SecondaryButton(
                          label: 'Shuffle',
                          icon: Icons.shuffle_rounded,
                          onTap: () => pc.playShuffledMedia(
                              visible.map((t) => t.toMediaItem()).toList()),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // `visible` is what the user sees; the stored order is only ever
              // edited by drag-and-drop, which is offered in custom mode alone —
              // reordering a date-sorted view would have no meaning to persist.
              if (_sort == PlaylistSort.custom)
                SliverReorderableList(
                  itemCount: visible.length,
                  onReorder: (oldIndex, newIndex) {
                    LibraryService.reorderPlaylistTracks(
                        pl.id, oldIndex, newIndex);
                    setState(() {});
                  },
                  itemBuilder: (context, i) => _playlistRow(
                    context,
                    pc: pc,
                    playlistId: pl.id,
                    tracks: visible,
                    index: i,
                    reorderable: true,
                    onChanged: () => setState(() {}),
                  ),
                )
              else
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => _playlistRow(
                      context,
                      pc: pc,
                      playlistId: pl.id,
                      tracks: visible,
                      index: i,
                      reorderable: false,
                      onChanged: () => setState(() {}),
                    ),
                    childCount: visible.length,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One playlist row. Shared by the reorderable (custom order) and plain
/// (date-sorted) lists so the two views can't drift apart.
///
/// The row carries its own key because SliverReorderableList requires one per
/// item; videoId is unique within a playlist (adds are de-duplicated), so it is
/// stable across a reorder in a way an index never would be.
Widget _playlistRow(
  BuildContext context, {
  required PlayerController pc,
  required String playlistId,
  required List<LibraryTrack> tracks,
  required int index,
  required bool reorderable,
  required VoidCallback onChanged,
}) {
  final t = tracks[index];
  return SwipeToQueue(
    key: ValueKey('pl-row-${t.videoId}'),
    slot: index,
    videoId: t.videoId,
    title: t.title,
    artist: t.artist,
    thumbnail: t.thumbnail,
    duration: t.durationValue,
    child: TrackTile(
      imageUrl: sizedThumb(t.thumbnail, ThumbnailSize.tile),
      title: t.title,
      subtitle: t.artist,
      onLongPress: () => showTrackActionsSheet(
        context,
        videoId: t.videoId,
        title: t.title,
        artist: t.artist,
        thumbnail: t.thumbnail,
        duration: t.durationValue,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.remove_circle_outline_rounded,
                color: AppColors.textTertiary),
            onPressed: () {
              LibraryService.removeTrackFromPlaylist(playlistId, t.videoId);
              onChanged();
            },
          ),
          // Drag from the handle only: a whole-row drag would fight the
          // swipe-to-queue gesture on the same row.
          if (reorderable)
            ReorderableDragStartListener(
              index: index,
              child: const Padding(
                padding: EdgeInsets.only(right: 4),
                child: Icon(Icons.drag_handle_rounded,
                    color: AppColors.textTertiary),
              ),
            ),
        ],
      ),
      onTap: () => pc.playAllMedia(tracks.map((x) => x.toMediaItem()).toList(),
          startIndex: index),
    ),
  );
}

// ── Downloads ────────────────────────────────────────────────────────────────

class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PlayerController>();
    final dc = Get.find<DownloadController>();

    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: ScreenWithMiniPlayer(
        child: Obx(() {
          final downloads = dc.downloads;
          final downloading = dc.downloading;

          return CustomScrollView(
            slivers: [
              SliverAppBar(
                backgroundColor: AppColors.canvas,
                pinned: true,
                leadingWidth: kAppBarLeadingWidth,
                leading: const AppBarBackButton(),
                title: Text('Downloads', style: AppText.navTitle()),
                // Icon edges land on the screen margin, mirroring the back button.
                actionsPadding:
                    const EdgeInsets.only(right: AppSpacing.screenMargin - 12),
                actions: [
                  if (downloads.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.play_circle_fill_rounded,
                          color: Colors.white, size: 30),
                      onPressed: () => pc.playAllMedia(
                          downloads.map((t) => t.toMediaItem()).toList()),
                    ),
                ],
              ),

              // ── Play / Shuffle ──────────────────────────────────────────
              if (downloads.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(AppSpacing.screenMargin,
                        8, AppSpacing.screenMargin, AppSpacing.gutter),
                    child: Row(
                      children: [
                        Expanded(
                          child: PrimaryButton(
                            label: 'Play',
                            icon: Icons.play_arrow_rounded,
                            onTap: () => pc.playAllMedia(
                                downloads.map((t) => t.toMediaItem()).toList()),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.gutter),
                        Expanded(
                          child: SecondaryButton(
                            label: 'Shuffle',
                            icon: Icons.shuffle_rounded,
                            onTap: () => pc.playShuffledMedia(
                                downloads.map((t) => t.toMediaItem()).toList()),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // ── In-progress downloads ───────────────────────────────────
              if (downloading.isNotEmpty)
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (_, i) {
                      final t = downloading[i];
                      return Obx(() {
                        final p = dc.progress[t.videoId] ?? 0.0;
                        return TrackTile(
                          imageUrl: sizedThumb(t.thumbnail, ThumbnailSize.tile),
                          title: t.title,
                          subtitle:
                              'Downloading… ${(p * 100).clamp(0, 100).toStringAsFixed(0)}%',
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  value: p == 0 ? null : p,
                                  strokeWidth: 2.5,
                                  color: Colors.white,
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.close_rounded,
                                    color: AppColors.textTertiary),
                                tooltip: 'Cancel download',
                                onPressed: () => dc.cancelDownload(t.videoId),
                              ),
                            ],
                          ),
                          onTap: () {},
                        );
                      });
                    },
                    childCount: downloading.length,
                  ),
                ),

              // ── Completed downloads / empty state ───────────────────────
              if (downloads.isEmpty && downloading.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyState(
                    icon: Icons.download_rounded,
                    title: 'No downloads yet',
                    message:
                        'Tap the “…” menu on a song and choose Download to\nsave it for offline listening.',
                  ),
                )
              else
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, i) {
                      final t = downloads[i];
                      return SwipeToQueue(
                        slot: i,
                        videoId: t.videoId,
                        title: t.title,
                        artist: t.artist,
                        thumbnail: t.thumbnail,
                        duration: t.durationValue,
                        child: TrackTile(
                          imageUrl: sizedThumb(t.thumbnail, ThumbnailSize.tile),
                          title: t.title,
                          subtitle: t.artist,
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline_rounded,
                                color: AppColors.textTertiary),
                            onPressed: () => dc.delete(t.videoId),
                          ),
                          onTap: () => pc.playAllMedia(
                              downloads.map((x) => x.toMediaItem()).toList(),
                              startIndex: i),
                          onLongPress: () => showTrackActionsSheet(
                            context,
                            videoId: t.videoId,
                            title: t.title,
                            artist: t.artist,
                            thumbnail: t.thumbnail,
                            duration: t.durationValue,
                          ),
                        ),
                      );
                    },
                    childCount: downloads.length,
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 96)),
            ],
          );
        }),
      ),
    );
  }
}
