// ui/notices/status_card.dart
//
// The message cards at the top of Home: the maintainer's service message and
// an available update. Nothing is drawn unless there is something to say.

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/status_controller.dart';
import '../../controllers/update_controller.dart';
import '../../models/status_message.dart';
import '../app_theme.dart';
import '../update/update_dialog.dart';
import '../widgets/app_sheet.dart';

class HomeNotices extends StatelessWidget {
  const HomeNotices({super.key});

  @override
  Widget build(BuildContext context) {
    final status = Get.find<StatusController>();
    final updates = UpdateController.to;
    return Obx(() {
      final message = status.message.value;
      // The in-app update installs an APK, so it's only offered on Android.
      final release = GetPlatform.isAndroid ? updates.cardRelease : null;
      final cards = [
        if (message != null)
          StatusCard(message: message, onClose: status.dismiss),
        if (release != null)
          NoticeCard(
            icon: Icons.download_rounded,
            iconColor: AppColors.accent,
            iconBackground: AppColors.accentChip,
            title: 'Version ${release.version} is ready',
            message: release.notes.firstOrNull?.title ?? "See what's new.",
            actionLabel: 'Update',
            onAction: () => showUpdateDialog(release),
            onClose: () => updates.cardHidden.value = true,
          ),
      ];
      return Padding(
        padding: EdgeInsets.fromLTRB(AppSpacing.screenMargin, 0,
            AppSpacing.screenMargin, cards.isEmpty ? 0 : AppSpacing.stackMd),
        child: Column(children: [
          for (final (i, c) in cards.indexed) ...[
            if (i > 0) const SizedBox(height: AppSpacing.rowGap),
            c,
          ],
        ]),
      );
    });
  }
}

class StatusCard extends StatelessWidget {
  final StatusMessage message;
  final VoidCallback onClose;
  const StatusCard({super.key, required this.message, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final (icon, color, background) = switch (message.type) {
      StatusType.issue => (
          Icons.warning_amber_rounded,
          AppColors.warning,
          AppColors.warningDim
        ),
      StatusType.maintenance => (
          Icons.build_outlined,
          AppColors.textSecondary,
          AppColors.surfaceSelected
        ),
      StatusType.fixed => (
          Icons.check_rounded,
          AppColors.mint,
          AppColors.mintDim
        ),
      StatusType.info => (
          Icons.info_outline_rounded,
          AppColors.textSecondary,
          AppColors.surfaceSelected
        ),
    };
    return NoticeCard(
      icon: icon,
      iconColor: color,
      iconBackground: background,
      title: message.title,
      message: message.message,
      footnote: message.updatedLabel(DateTime.now()),
      onClose: onClose,
    );
  }
}

class NoticeCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBackground;
  final String title;
  final String message;
  final String? footnote;
  final String? actionLabel;
  final VoidCallback? onAction;
  final VoidCallback onClose;

  const NoticeCard({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.iconBackground,
    required this.title,
    required this.message,
    required this.onClose,
    this.footnote,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.only(left: 16, top: 4, bottom: 16, right: 4),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: IconChip(icon, color: iconColor, background: iconBackground),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.title(size: 15)),
                  if (message.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(message, style: AppText.subtitle()),
                  ],
                  if (footnote != null) ...[
                    const SizedBox(height: 8),
                    Text(footnote!, style: AppText.caption()),
                  ],
                  if (actionLabel != null) ...[
                    const SizedBox(height: 12),
                    SmallPill(label: actionLabel!, onTap: onAction),
                  ],
                ],
              ),
            ),
          ),
          IconButton(
            onPressed: onClose,
            tooltip: 'Dismiss',
            icon: const Icon(Icons.close_rounded,
                size: 18, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

/// Compact white action inside a card.
class SmallPill extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  const SmallPill({super.key, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.white,
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          shape: const StadiumBorder(),
        ),
        child: Text(label, style: AppText.button(color: AppColors.onAccent)),
      );
}
