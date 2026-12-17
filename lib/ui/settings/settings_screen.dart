// ui/settings/settings_screen.dart
//
// Settings screen: the Podcasts switch, Notifications (Android), Privacy
// (community recommendations opt-out), and About ("Check for updates" — the manual entry point to the
// GitHub in-app updater — and "Send feedback").

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/update_controller.dart';
import '../../podcast/controllers/podcast_mode_controller.dart';
import '../../services/cloud/community_service.dart';
import '../../services/cloud/sync_service.dart';
import '../../services/notification_service.dart';
import '../../services/update_service.dart';
import '../app_theme.dart';
import 'audio_settings_screen.dart';
import '../update/update_dialog.dart';
import '../widgets/mini_player.dart';
import 'feedback_dialog.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _version = '';
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    UpdateService.currentVersion().then((v) {
      if (mounted) setState(() => _version = v);
    });
  }

  Future<void> _checkForUpdates() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final rel = await UpdateController.to.checkManual();
      if (!mounted) return;
      if (rel != null) {
        showUpdateDialog(rel);
      } else {
        _toast("You're up to date.");
      }
    } on UpdateException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('Update check failed.');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  void _toast(String msg) => Get.snackbar('Updates', msg,
      snackPosition: SnackPosition.BOTTOM,
      backgroundColor: AppColors.card,
      colorText: AppColors.white,
      duration: const Duration(seconds: 2));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: ScreenWithMiniPlayer(
        child: SafeArea(
          bottom: false,
          child: ListView(
            padding: const EdgeInsets.only(bottom: 120),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.screenMargin, 8, AppSpacing.screenMargin, 8),
                child: Row(
                  children: [
                    const AppBackButton(),
                    const SizedBox(width: 16),
                    Text('Settings', style: AppText.heading(size: 32)),
                  ],
                ),
              ),
              const _SectionLabel('Playback'),
              _Group(children: [
                _SettingTile(
                  icon: Icons.tune_rounded,
                  title: 'Audio',
                  subtitle: 'Loudness, buffer and equalizer',
                  trailing: const _Chevron(),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const AudioSettingsScreen())),
                ),
              ]),
              // Opt-in for Podcast Mode's Music / Podcasts switch. Additive:
              // with the switch off (the default) the main screen is exactly
              // what it was before podcasts existed.
              const _SectionLabel('Podcasts'),
              _Group(children: [
                Obx(() {
                  final mode = Get.find<PodcastModeController>();
                  final on = mode.switchEnabled.value;
                  return _SettingTile(
                    icon: Icons.mic_none_rounded,
                    title: 'Show Music / Podcasts switch',
                    subtitle: on
                        ? 'Shown on the main screen'
                        : 'Hidden — turn on to use Podcasts',
                    trailing: AppToggle(
                        value: on, onChanged: mode.setSwitchEnabled),
                    onTap: () => mode.setSwitchEnabled(!on),
                  );
                }),
              ]),
              if (NotificationService.isSupported) ...[
                const _SectionLabel('Notifications'),
                const _NotificationsGroup(),
              ],
              const _SectionLabel('Privacy'),
              const _Group(children: [_CommunityTile()]),
              const _SectionLabel('About'),
              _Group(children: [
                _SettingTile(
                  icon: Icons.download_outlined,
                  title: 'Check for updates',
                  trailing: _checking
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: AppColors.accent))
                      : Text(_version.isEmpty ? '' : 'v$_version',
                          style: AppText.subtitle(size: 15)),
                  onTap: _checkForUpdates,
                ),
                // Always shown, never gated on Supabase being ready: this
                // screen can be built before the post-first-frame cloud init
                // finishes, and a bare Get.isRegistered/isReady check never
                // re-evaluates (the same trap that once hid the Library account
                // row). If the backend isn't up, FeedbackService says so.
                const _SettingTile(
                  icon: Icons.chat_bubble_outline_rounded,
                  title: 'Send feedback',
                  subtitle: 'Ideas, bugs, anything else',
                  trailing: _Chevron(),
                  onTap: showFeedbackDialog,
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

/// Settings → Notifications. The switches show what will really happen: both
/// read as off while Android is blocking the app's notifications, and turning
/// one on asks for the permission first.
class _NotificationsGroup extends StatefulWidget {
  const _NotificationsGroup();

  @override
  State<_NotificationsGroup> createState() => _NotificationsGroupState();
}

class _NotificationsGroupState extends State<_NotificationsGroup>
    with WidgetsBindingObserver {
  bool _allowed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from the system settings page: the permission may have changed.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final allowed = await NotificationService.isAllowed();
    if (mounted) setState(() => _allowed = allowed);
  }

  Future<void> _set(String key, bool on) async {
    if (on && !_allowed) {
      // Both read as off until now, so allowing notifications must switch on
      // only the one that was tapped. Saved first: Android may send the user
      // to its settings page instead of showing a prompt.
      await NotificationService.setUpdates(
          key == NotificationService.updatesKey);
      await NotificationService.setService(
          key == NotificationService.serviceKey);
      final allowed = await NotificationService.request();
      if (mounted) setState(() => _allowed = allowed);
      return;
    }
    key == NotificationService.updatesKey
        ? await NotificationService.setUpdates(on)
        : await NotificationService.setService(on);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final updates = _allowed && NotificationService.updatesOn;
    final service = _allowed && NotificationService.serviceOn;
    return _Group(children: [
      _SettingTile(
        icon: Icons.notifications_none_rounded,
        title: 'App updates',
        subtitle: 'When a new version is ready',
        trailing: AppToggle(
            value: updates,
            onChanged: (v) => _set(NotificationService.updatesKey, v)),
        onTap: () => _set(NotificationService.updatesKey, !updates),
      ),
      _SettingTile(
        icon: Icons.campaign_outlined,
        title: 'Service messages',
        subtitle: 'Problems and planned maintenance',
        trailing: AppToggle(
            value: service,
            onChanged: (v) => _set(NotificationService.serviceKey, v)),
        onTap: () => _set(NotificationService.serviceKey, !service),
      ),
    ]);
  }
}

/// Settings → Privacy → "Contribute to community recommendations".
///
/// On by default for signed-in users (opt-out model; they're told once via
/// community_notice.dart). Only a signed-in user's library is synced, so for
/// anyone else there is nothing to contribute and the switch is disabled with
/// an explanation. Settings is a pushed route opened well after startup, so
/// reading SyncService at build time is safe here (unlike the Library row,
/// which is built before cloud init — see CLAUDE.md).
class _CommunityTile extends StatefulWidget {
  const _CommunityTile();

  @override
  State<_CommunityTile> createState() => _CommunityTileState();
}

class _CommunityTileState extends State<_CommunityTile> {
  bool _on = CommunityService.contributes;
  bool _saving = false;

  Future<void> _set(bool value) async {
    if (_saving) return;
    setState(() {
      _on = value;
      _saving = true;
    });
    try {
      await CommunityService.setContributes(value);
    } catch (_) {
      if (!mounted) return;
      setState(() => _on = !value);
      Get.snackbar('Privacy', "Couldn't save that — check your connection.",
          snackPosition: SnackPosition.BOTTOM,
          backgroundColor: AppColors.card,
          colorText: AppColors.white,
          duration: const Duration(seconds: 2));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<SyncService>()) return _tile(signedIn: false);
    return Obx(() => _tile(signedIn: SyncService.to.isSignedIn));
  }

  Widget _tile({required bool signedIn}) {
    final subtitle = !signedIn
        ? 'Only applies when you sign in to sync your library'
        : _on
            ? 'Your synced playlists help pick songs for everyone — only '
                'combined totals, never your account or lists'
            : "Your library isn't used for community picks";
    return _SettingTile(
      icon: Icons.shield_outlined,
      title: 'Contribute to community recommendations',
      subtitle: subtitle,
      trailing: AppToggle(
        value: signedIn && _on,
        onChanged: signedIn && !_saving ? _set : null,
      ),
      onTap: () {
        if (signedIn && !_saving) _set(!_on);
      },
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.screenMargin + 4, 28, AppSpacing.screenMargin, 12),
        child: Text(text.toUpperCase(), style: AppText.label()),
      );
}

/// One rounded card holding a section's rows (v2 grouped settings).
class _Group extends StatelessWidget {
  final List<Widget> children;
  const _Group({required this.children});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenMargin),
        // A Material (not a coloured Container) so row ripples are visible.
        child: Material(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(AppRadius.card),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(children: children),
          ),
        ),
      );
}

class _Chevron extends StatelessWidget {
  const _Chevron();
  @override
  Widget build(BuildContext context) =>
      const Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary);
}

/// A row inside a [_Group]: a neutral icon chip, title (+ optional subtitle)
/// and a trailing value, toggle or chevron.
class _SettingTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback onTap;

  const _SettingTile({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {
        AppHaptics.light();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: subtitle != null && subtitle!.length > 40
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: AppColors.surfaceSelected,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Icon(icon, color: AppColors.textSecondary, size: 20),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.trackTitle()),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(subtitle!, style: AppText.subtitle()),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 12),
              trailing!,
            ],
          ],
        ),
      ),
    );
  }
}
