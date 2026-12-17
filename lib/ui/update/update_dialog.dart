// ui/update/update_dialog.dart
//
// The "Update available" sheet. Binds to UpdateController for live download
// progress. Notes come from the GitHub release body (models/release_notes.dart).
// A release marked `<!-- important -->` leads with what it fixes and can't be
// skipped.

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/update_controller.dart';
import '../../models/github_release.dart';
import '../../models/release_notes.dart';
import '../../services/notification_service.dart';
import '../app_theme.dart';
import '../widgets/app_sheet.dart';

/// Shows the update sheet for [rel]. Closing it resets the controller's
/// transient download state.
void showUpdateDialog(GitHubRelease rel) {
  NotificationService.markSeen(updateVersion: rel.version);
  showAppSheet(UpdateSheet(release: rel))
      .whenComplete(() => UpdateController.to.resetPhase());
}

/// Public only so widget tests can pump it; use [showUpdateDialog].
class UpdateSheet extends StatelessWidget {
  final GitHubRelease release;
  const UpdateSheet({super.key, required this.release});

  @override
  Widget build(BuildContext context) {
    final notes = release.notes;
    final important = release.isImportant;
    // An important release opens with its first note as the headline.
    final headline = important && notes.isNotEmpty && notes.first.title != null
        ? notes.first
        : null;
    final rest = headline == null ? notes : notes.skip(1).toList();

    return AppSheet(children: [
      if (important)
        ..._importantHeader(headline)
      else
        ..._header(UpdateController.to.currentVersion.value),
      if (rest.isNotEmpty) ...[
        const SizedBox(height: 24),
        Text("What's new", style: AppText.title(size: 16)),
        const SizedBox(height: 14),
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final n in rest) _Note(n)],
            ),
          ),
        ),
      ],
      const SizedBox(height: 16),
      _Footer(release: release),
    ]);
  }

  List<Widget> _header(String current) => [
        Row(children: [
          const IconChip(Icons.music_note_rounded,
              color: AppColors.accent, size: 48),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Update available', style: AppText.heading(size: 22)),
                const SizedBox(height: 2),
                Text(_facts(), style: AppText.caption()),
              ],
            ),
          ),
        ]),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.surfaceSelected,
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (current.isNotEmpty) ...[
                Text(current,
                    style: AppText.caption(color: AppColors.textSecondary)),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10),
                  child: Icon(Icons.arrow_forward_rounded,
                      size: 14, color: AppColors.textTertiary),
                ),
              ],
              Text(release.version,
                  style: AppText.caption(color: AppColors.accent)
                      .copyWith(fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      ];

  List<Widget> _importantHeader(ReleaseNote? headline) => [
        Text('IMPORTANT UPDATE', style: AppText.label(color: AppColors.accent)),
        const SizedBox(height: 8),
        Text(headline?.title ?? 'Please update Gravity',
            style: AppText.heading(size: 22)),
        const SizedBox(height: 8),
        for (final l in headline?.lines ?? const <NoteLine>[])
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(l.text, style: AppText.subtitle()),
          ),
        const SizedBox(height: 8),
        Text(_facts(), style: AppText.caption()),
      ];

  /// "Version 3.0.2 · 64 MB · 18 Dec 2026", leaving out what isn't known.
  String _facts() {
    final size = release.apkAsset?.size ?? 0;
    return [
      'Version ${release.version}',
      if (size > 0) '${_mb(size)} MB',
      if (release.publishedAt != null) _date(release.publishedAt!),
    ].join(' · ');
  }

  static String _date(DateTime d) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final local = d.toLocal();
    return '${local.day} ${months[local.month - 1]} ${local.year}';
  }
}

int _mb(num bytes) => (bytes / (1024 * 1024)).round();

class _Note extends StatelessWidget {
  final ReleaseNote note;
  const _Note(this.note);

  @override
  Widget build(BuildContext context) {
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (note.title != null) ...[
          Text(note.title!, style: AppText.title(size: 15)),
          const SizedBox(height: 4),
        ],
        for (final l in note.lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: l.bullet && note.lines.length > 1
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 8, right: 10),
                        child: Container(
                          width: 4,
                          height: 4,
                          decoration: const BoxDecoration(
                              color: AppColors.textTertiary,
                              shape: BoxShape.circle),
                        ),
                      ),
                      Expanded(child: Text(l.text, style: AppText.subtitle())),
                    ],
                  )
                : Text(l.text, style: AppText.subtitle()),
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: note.title == null
          ? body
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconChip(_icon(note.title!), size: 36),
                const SizedBox(width: 16),
                Expanded(child: body),
              ],
            ),
    );
  }

  static IconData _icon(String title) {
    final t = title.toLowerCase();
    bool has(List<String> words) => words.any(t.contains);
    if (has(['download', 'offline'])) return Icons.download_rounded;
    if (has(['message', 'notif'])) return Icons.notifications_none_rounded;
    if (has(['report', 'feedback', 'bug'])) return Icons.flag_outlined;
    if (has(['privacy', 'security'])) return Icons.shield_outlined;
    if (has(['design', 'look', 'theme'])) return Icons.palette_outlined;
    if (has(['home', 'library', 'playlist'])) {
      return Icons.library_music_outlined;
    }
    if (has(['play', 'song', 'audio', 'music', 'sound'])) {
      return Icons.play_arrow_rounded;
    }
    return Icons.auto_awesome_outlined;
  }
}

class _Footer extends StatelessWidget {
  final GitHubRelease release;
  const _Footer({required this.release});

  @override
  Widget build(BuildContext context) {
    final c = UpdateController.to;
    // Not Get.back(): that closes an open snackbar instead of the sheet.
    void close() => Navigator.of(context).pop();

    return Obx(() {
      switch (c.phase.value) {
        case UpdatePhase.downloading:
          final total = release.apkAsset?.size ?? 0;
          final p = c.progress.value;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(
                    child: Text('Downloading update',
                        style: AppText.title(size: 14))),
                Text('${(p * 100).clamp(0, 100).toStringAsFixed(0)}%',
                    style: AppText.caption()),
              ]),
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: p == 0 ? null : p,
                  minHeight: 5,
                  backgroundColor: AppColors.surfaceSelected,
                  color: AppColors.accent,
                ),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: Text(
                      total > 0 ? '${_mb(total * p)} of ${_mb(total)} MB' : '',
                      style: AppText.caption()),
                ),
                SheetTextButton(label: 'Cancel', onTap: c.cancelDownload),
              ]),
            ],
          );

        case UpdatePhase.needsPermission:
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(c.errorMessage.value ?? 'Permission required.',
                  style: AppText.subtitle()),
              const SizedBox(height: 16),
              SheetButton(
                  label: 'Open settings', onTap: c.openPermissionSettings),
              const SizedBox(height: 4),
              Wrap(alignment: WrapAlignment.center, spacing: 24, children: [
                SheetTextButton(label: 'Later', onTap: close),
                SheetTextButton(label: 'Install', onTap: c.retryInstall),
              ]),
            ],
          );

        case UpdatePhase.error:
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(c.errorMessage.value ?? 'Something went wrong.',
                  style: AppText.subtitle(color: AppColors.accent)),
              const SizedBox(height: 16),
              _Actions(release: release, label: 'Try again', onClose: close),
            ],
          );

        case UpdatePhase.done:
        case UpdatePhase.idle:
          return _Actions(
              release: release, label: 'Update now', onClose: close);
      }
    });
  }
}

class _Actions extends StatelessWidget {
  final GitHubRelease release;
  final String label;
  final VoidCallback onClose;
  const _Actions(
      {required this.release, required this.label, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final c = UpdateController.to;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetButton(label: label, onTap: () => c.downloadAndInstall(release)),
        const SizedBox(height: 4),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 24,
          children: [
            SheetTextButton(
                label: release.isImportant ? 'Remind me later' : 'Later',
                onTap: onClose),
            if (!release.isImportant)
              SheetTextButton(
                label: 'Skip this version',
                onTap: () {
                  c.ignoreVersion();
                  onClose();
                },
              ),
          ],
        ),
      ],
    );
  }
}
