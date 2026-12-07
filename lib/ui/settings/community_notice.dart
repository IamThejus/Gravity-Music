// ui/settings/community_notice.dart
//
// The one-time notice for signed-in users that their synced library now feeds
// community recommendations (on by default — the opt-out model). Shown once
// per install, after the first successful sync, i.e. only to people who are
// actually signed in and therefore actually contributing. The switch it points
// to lives in Settings → Privacy.

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';

import '../../services/cloud/community_service.dart';
import '../app_theme.dart';
import 'settings_screen.dart';

void showCommunityNoticeIfDue() {
  final prefs = Hive.box('AppPrefs');
  if (prefs.get(CommunityService.noticeShownKey) == true) return;
  // Marked before showing: a dialog interrupted by a crash or a kill must
  // not come back on every launch.
  prefs.put(CommunityService.noticeShownKey, true);
  Get.dialog(const _CommunityNotice(), barrierColor: Colors.black54);
}

class _CommunityNotice extends StatelessWidget {
  const _CommunityNotice();

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.xl)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.accent.withOpacity(0.16),
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: const Icon(Icons.groups_rounded,
                        color: AppColors.accent),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text('Community picks',
                        style: AppText.heading(size: 20)),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Gravity now suggests songs based on what listeners keep in '
                'their playlists — "Popular on Gravity", "More like this", '
                'and some of your up next.',
                style: AppText.subtitle(size: 14),
              ),
              const SizedBox(height: 12),
              Text(
                'Because you sync your library, your playlists and liked songs '
                'are counted too. Only combined totals are used: a song shows '
                'up only when several people have it, and nobody can see your '
                'account or your lists.',
                style: AppText.subtitle(size: 14),
              ),
              const SizedBox(height: 12),
              Text(
                'You can turn this off any time in Settings → Privacy.',
                style: AppText.subtitle(size: 14),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () {
                      Get.back();
                      Get.to(() => const SettingsScreen());
                    },
                    child: const Text('Settings'),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(
                    style: FilledButton.styleFrom(
                        backgroundColor: AppColors.accent),
                    onPressed: Get.back,
                    child: const Text('Got it'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
