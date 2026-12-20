// ui/notices/playback_error.dart
//
// "This song won't play right now", with Try again and Report. Report opens
// the feedback form set up for a bug, recent activity included.

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../services/cloud/feedback_service.dart';
import '../app_theme.dart';
import '../settings/feedback_dialog.dart';
import 'status_card.dart';

// The card on screen, if any. Closed through its own controller: after
// Get.closeAllSnackbars() GetX loses track of the next snackbar, which then
// can't be closed and sat on top of the feedback sheet.
SnackbarController? _visible;

void _close() {
  final c = _visible;
  _visible = null;
  c?.close();
}

/// Without [onRetry] there is no Try again: trying again can't help.
void showPlaybackError(String message,
    {String title = "This song won't play right now",
    required VoidCallback? onRetry}) {
  _close();
  // Nothing to report when the phone is offline, and it couldn't be sent.
  final offline = message == 'Network error';
  late final SnackbarController card;
  card = SnackbarController(GetSnackBar(
    messageText: PlaybackErrorCard(
      title: title,
      message: offline ? 'Check your internet connection.' : message,
      onRetry: onRetry == null
          ? null
          : () {
              _close();
              onRetry();
            },
      onReport: offline
          ? null
          : () {
              _close();
              showFeedbackDialog(
                category: FeedbackCategory.bug,
                message: "A song won't play.",
              );
            },
    ),
    snackPosition: SnackPosition.BOTTOM,
    backgroundColor: AppColors.surfaceSelected,
    borderRadius: AppRadius.card,
    margin: const EdgeInsets.fromLTRB(
        AppSpacing.screenMargin, 0, AppSpacing.screenMargin, 16),
    padding: const EdgeInsets.all(16),
    maxWidth: 480,
    duration: const Duration(seconds: 8),
    animationDuration: const Duration(milliseconds: 260),
    snackbarStatus: (status) {
      // Already closing, by timer, swipe or us: it must not be closed twice.
      if (status == SnackbarStatus.OPENING) _visible = card;
      if (status == SnackbarStatus.CLOSING || status == SnackbarStatus.CLOSED) {
        if (_visible == card) _visible = null;
      }
    },
  ));
  card.show();
}

class PlaybackErrorCard extends StatelessWidget {
  final String title;
  final String message;

  /// Null hides the button, here and for [onReport].
  final VoidCallback? onRetry;
  final VoidCallback? onReport;
  const PlaybackErrorCard(
      {super.key,
      required this.title,
      required this.message,
      required this.onRetry,
      required this.onReport});

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: AppText.title(size: 15)),
          const SizedBox(height: 4),
          Text(message, style: AppText.subtitle()),
          const SizedBox(height: 14),
          Row(children: [
            if (onRetry != null) ...[
              SmallPill(label: 'Try again', onTap: onRetry!),
              const SizedBox(width: 8),
            ],
            if (onReport != null)
              TextButton(
                onPressed: onReport,
                style: TextButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 16)),
                child: Text('Report', style: AppText.button()),
              ),
          ]),
        ],
      );
}
