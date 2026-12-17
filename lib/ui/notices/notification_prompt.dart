// ui/notices/notification_prompt.dart
//
// Asks, once, whether to notify about updates and service problems. Android 13+
// needs permission; on older versions it's already allowed, so nobody is
// asked. The choice can be changed in Settings → Notifications.

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';

import '../../services/notification_service.dart';
import '../app_theme.dart';
import '../widgets/app_sheet.dart';

const _askedKey = 'notificationsAsked';

/// Waits for the screen to settle, and stands aside if something else (an
/// update, the community notice) is already on it: there is always a next time.
Future<void> maybeAskForNotifications(
    {Duration delay = const Duration(seconds: 6)}) async {
  final prefs = Hive.box('AppPrefs');
  if (!NotificationService.isSupported || prefs.get(_askedKey) == true) return;
  if (await NotificationService.isAllowed()) return;
  await Future.delayed(delay);
  if (prefs.get(_askedKey) == true ||
      Get.isDialogOpen == true ||
      Get.isBottomSheetOpen == true ||
      WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
    return;
  }
  prefs.put(_askedKey, true);
  showAppSheet(const NotificationPrompt());
}

class NotificationPrompt extends StatelessWidget {
  const NotificationPrompt({super.key});

  @override
  Widget build(BuildContext context) {
    void close() => Navigator.of(context).pop();
    return AppSheet(children: [
      const Align(
        alignment: Alignment.centerLeft,
        child: IconChip(Icons.notifications_none_rounded,
            color: AppColors.textPrimary, size: 48),
      ),
      const SizedBox(height: 20),
      Text("Know when something's fixed", style: AppText.heading(size: 22)),
      const SizedBox(height: 8),
      Text(
          'Get a notification for app updates and service problems. '
          'Nothing else, no ads.',
          style: AppText.subtitle()),
      const SizedBox(height: 28),
      SheetButton(
        label: 'Turn on notifications',
        onTap: () {
          close();
          NotificationService.turnOnAll();
        },
      ),
      const SizedBox(height: 4),
      SheetTextButton(label: 'Not now', onTap: close),
    ]);
  }
}
