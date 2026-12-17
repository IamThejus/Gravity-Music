// ui/widgets/app_sheet.dart
//
// The solid v2 bottom sheet (28px top corners, drag handle) and its buttons,
// shared by the update, notification and feedback sheets. Centred and capped
// in width so it also works in the desktop window.

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../app_theme.dart';

Future<T?> showAppSheet<T>(Widget child) => Get.bottomSheet<T>(
      child,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.7),
      elevation: 0,
    );

class AppSheet extends StatelessWidget {
  final List<Widget> children;

  /// Grows with its content up to this share of the screen, then whatever the
  /// caller wrapped in a Flexible scrolls.
  static const double _maxHeight = 0.88;

  const AppSheet({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // Space left once the keyboard is up. Get.bottomSheet already lifts the
    // sheet above the keyboard, so don't pad for it here as well.
    final available = media.size.height - media.viewInsets.bottom;
    return Align(
      alignment: Alignment.bottomCenter,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxWidth: 520, maxHeight: available * _maxHeight),
        child: Material(
          color: AppColors.card,
          borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AppRadius.sheet)),
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenMargin, 12, AppSpacing.screenMargin, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: SheetHandle()),
                  const SizedBox(height: 24),
                  ...children,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The sheet's main action: a white pill.
class SheetButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool busy;
  const SheetButton(
      {super.key, required this.label, required this.onTap, this.busy = false});

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: busy || onTap == null
            ? null
            : () {
                AppHaptics.light();
                onTap!();
              },
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.white,
          foregroundColor: AppColors.onAccent,
          disabledBackgroundColor: AppColors.surfaceSelected,
          minimumSize: const Size.fromHeight(48),
          shape: const StadiumBorder(),
        ),
        child: busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: AppColors.white))
            : Text(label,
                style: AppText.button(color: AppColors.onAccent)
                    .copyWith(fontSize: 15)),
      );
}

class SheetTextButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  const SheetTextButton({super.key, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
        child: Text(label,
            style: AppText.button(color: AppColors.textSecondary)
                .copyWith(fontSize: 14)),
      );
}

/// Rounded square icon chip used in sheets and status cards.
class IconChip extends StatelessWidget {
  final IconData icon;
  final Color color;
  final Color background;
  final double size;
  const IconChip(
    this.icon, {
    super.key,
    this.color = AppColors.textSecondary,
    this.background = AppColors.surfaceSelected,
    this.size = 40,
  });

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(AppRadius.thumb),
        ),
        child: Icon(icon, color: color, size: size * 0.5),
      );
}
