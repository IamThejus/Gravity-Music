// ui/queue/queue_screen.dart
//
// "Queue" tab — a live, sectioned view of the playback queue from the existing
// MyAudioHandler (queue + mediaItem BehaviorSubjects). Sections mirror the
// playback model: Now playing → Next in queue (the user-added songs) → Next up
// (context + autoplay). Only upcoming songs are shown. Rows swipe left to
// remove, long-press for actions, tap to jump. No queue state is duplicated —
// user-section membership comes from handler.userQueuedIds.

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/player_controller.dart';
import '../../services/audio_handler.dart';
import '../../services/thumb_util.dart';
import '../app_theme.dart';
import '../ui_helpers.dart';
import '../widgets/common_widgets.dart';
import '../widgets/track_actions.dart';

class QueueScreen extends StatelessWidget {
  const QueueScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PlayerController>();
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.screenMargin, 16, AppSpacing.screenMargin, 8),
            child: Row(
              children: [
                Expanded(
                    child: Text('Queue', style: AppText.heading(size: 32))),
                QueueClearButton(pc: pc),
              ],
            ),
          ),
          const Expanded(
            child: QueueView(bottomPadding: AppSpacing.bottomDock),
          ),
        ],
      ),
    );
  }
}

/// The quiet "Clear" text action (clears everything but the current song).
class QueueClearButton extends StatelessWidget {
  final PlayerController pc;
  const QueueClearButton({super.key, required this.pc});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Clear queue',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          AppHaptics.selection();
          pc.clearQueue();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Text('Clear', style: AppText.subtitle(size: 15)),
        ),
      ),
    );
  }
}

/// The live, sectioned queue — shared by the Queue tab and the Up next sheet.
/// Rebuilds from the handler's queue + mediaItem streams; no state is copied.
class QueueView extends StatelessWidget {
  /// Drives the list (the sheet passes its DraggableScrollableSheet's).
  final ScrollController? controller;
  final double bottomPadding;

  /// Shown right after "Now playing" (the sheet's "More like this").
  final Widget? afterNowPlaying;

  const QueueView({
    super.key,
    this.controller,
    this.bottomPadding = 24,
    this.afterNowPlaying,
  });

  @override
  Widget build(BuildContext context) {
    final handler = Get.find<PlayerController>().audioHandler;
    return StreamBuilder<List<MediaItem>>(
      stream: handler.queue,
      initialData: handler.queue.value,
      builder: (_, snap) {
        final queue = snap.data ?? const <MediaItem>[];
        if (queue.isEmpty) {
          return ListView(
            controller: controller,
            children: const [
              SizedBox(height: 48),
              EmptyState(
                icon: Icons.queue_music_rounded,
                title: 'Nothing queued',
                message: 'Play a song to build your queue.',
              ),
            ],
          );
        }
        return StreamBuilder<MediaItem?>(
          stream: handler.mediaItem,
          initialData: handler.mediaItem.value,
          builder: (_, curSnap) {
            return _QueueList(
              controller: controller,
              bottomPadding: bottomPadding,
              afterNowPlaying: afterNowPlaying,
              queue: queue,
              currentId: curSnap.data?.id,
              userIds: handler is MyAudioHandler
                  ? handler.userQueuedIds.toSet()
                  : const <String>{},
              onJump: handler.skipToQueueItem,
              onRemove: handler.removeQueueItem,
            );
          },
        );
      },
    );
  }
}

class _QueueList extends StatelessWidget {
  final ScrollController? controller;
  final double bottomPadding;
  final Widget? afterNowPlaying;
  final List<MediaItem> queue;
  final String? currentId;
  final Set<String> userIds;
  final void Function(int index) onJump;
  final Future<void> Function(MediaItem item) onRemove;

  const _QueueList({
    required this.controller,
    required this.bottomPadding,
    required this.afterNowPlaying,
    required this.queue,
    required this.currentId,
    required this.userIds,
    required this.onJump,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final curIdx =
        currentId == null ? -1 : queue.indexWhere((m) => m.id == currentId);

    // Upcoming indices split into the user section and the rest, in queue order.
    final upcoming = [
      for (var i = curIdx + 1; i < queue.length; i++) i,
    ];
    final userList =
        upcoming.where((i) => userIds.contains(queue[i].id)).toList();
    final restList =
        upcoming.where((i) => !userIds.contains(queue[i].id)).toList();

    final rows = <Widget>[];
    if (curIdx != -1) {
      rows.add(_header('Now playing', first: true));
      rows.add(_tile(context, curIdx, isCurrent: true));
    }
    if (afterNowPlaying != null) rows.add(afterNowPlaying!);
    if (userList.isNotEmpty) {
      rows.add(_header('Next in queue', first: rows.isEmpty));
      rows.addAll(userList.map((i) => _tile(context, i)));
    }
    if (restList.isNotEmpty) {
      rows.add(_header(userList.isEmpty && curIdx == -1 ? 'Queue' : 'Next up',
          first: rows.isEmpty));
      rows.addAll(restList.map((i) => _tile(context, i)));
    }
    // Songs already played sit behind one collapsed row at the bottom.
    if (curIdx > 0) {
      rows.add(_PreviouslyPlayed(
        count: curIdx,
        rows: [for (var i = 0; i < curIdx; i++) _tile(context, i, past: true)],
      ));
    }

    return ListView(
      controller: controller,
      padding: EdgeInsets.only(bottom: bottomPadding),
      children: rows,
    );
  }

  Widget _header(String text, {bool first = false}) => Padding(
        padding: EdgeInsets.fromLTRB(AppSpacing.screenMargin, first ? 8 : 24,
            AppSpacing.screenMargin, 8),
        child: Text(text.toUpperCase(), style: AppText.label()),
      );

  Widget _tile(BuildContext context, int index,
      {bool isCurrent = false, bool past = false}) {
    final item = queue[index];
    final tile = TrackTile(
      key: ValueKey('q-${item.id}-$index'),
      imageUrl: sizedThumb(item.artUri?.toString(), ThumbnailSize.tile),
      title: item.title,
      subtitle: item.artist ?? '',
      active: isCurrent,
      trailing: isCurrent
          ? const Icon(Icons.equalizer_rounded,
              color: AppColors.accent, size: 22)
          : null,
      onTap: () => onJump(index),
      onLongPress: () => showTrackActionsSheet(
        context,
        videoId: item.id,
        title: item.title,
        artist: item.artist ?? '',
        thumbnail: item.artUri?.toString() ?? '',
        duration: item.duration,
      ),
    );

    // The current song can't be swiped away, and history stays put; upcoming
    // rows swipe left to remove.
    if (isCurrent || past) return tile;
    return Dismissible(
      key: ValueKey('qd-${item.id}-$index'),
      direction: DismissDirection.endToStart,
      onDismissed: (_) {
        AppHaptics.light();
        onRemove(item);
      },
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: AppSpacing.screenMargin + 6),
        color: AppColors.accentDim,
        child: const Icon(Icons.remove_circle_outline_rounded,
            color: AppColors.accent),
      ),
      child: tile,
    );
  }
}

/// "Previously played · N" — collapsed by default; tap to reveal the songs
/// before the current one (tap a row to jump back to it).
class _PreviouslyPlayed extends StatefulWidget {
  final int count;
  final List<Widget> rows;
  const _PreviouslyPlayed({required this.count, required this.rows});

  @override
  State<_PreviouslyPlayed> createState() => _PreviouslyPlayedState();
}

class _PreviouslyPlayedState extends State<_PreviouslyPlayed> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenMargin, 24, AppSpacing.screenMargin, 8),
          child: Semantics(
            button: true,
            expanded: _open,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                AppHaptics.selection();
                setState(() => _open = !_open);
              },
              child: Container(
                height: 56,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('Previously played · ${widget.count}',
                          style: AppText.subtitle(size: 15)),
                    ),
                    AnimatedRotation(
                      turns: _open ? 0.5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: const Icon(Icons.keyboard_arrow_down_rounded,
                          color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _open
              ? Column(children: widget.rows)
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}
