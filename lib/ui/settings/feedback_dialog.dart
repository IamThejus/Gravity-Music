// ui/settings/feedback_dialog.dart
//
// "Send feedback" sheet — name, a category, a message and (the user's choice)
// recent app activity, posted to Supabase by FeedbackService. Opened from
// Settings, and from a playback error's Report button with the category and a
// first line already filled in.
//
// The category defaults to "Anything else" so the form is never blocked on a
// choice the user doesn't care to make.

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../services/activity_log.dart';
import '../../services/cloud/feedback_service.dart';
import '../app_theme.dart';
import '../widgets/app_sheet.dart';

void showFeedbackDialog({
  FeedbackCategory category = FeedbackCategory.other,
  String message = '',
}) {
  showAppSheet(FeedbackSheet(category: category, message: message));
}

/// Public only so widget tests can pump it directly — callers should use
/// [showFeedbackDialog].
class FeedbackSheet extends StatefulWidget {
  final FeedbackCategory category;
  final String message;
  const FeedbackSheet(
      {super.key, this.category = FeedbackCategory.other, this.message = ''});

  @override
  State<FeedbackSheet> createState() => _FeedbackSheetState();
}

class _FeedbackSheetState extends State<FeedbackSheet> {
  final _name = TextEditingController();
  late final _message = TextEditingController(text: widget.message);
  final _messageFocus = FocusNode();
  late FeedbackCategory _category = widget.category;

  /// Frozen when the sheet opens, so what "View" shows is exactly what is
  /// sent, and time spent typing doesn't push the problem out of the log.
  final String _logs = ActivityLog.export();

  /// On for every category; the user can read it and switch it off first.
  bool _includeLogs = true;

  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _message.dispose();
    _messageFocus.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await FeedbackService.submit(
        name: _name.text,
        category: _category,
        message: _message.text,
        logs: _includeLogs ? _logs : null,
      );
      if (!mounted) return;
      // Not Get.back(): that closes an open snackbar instead of this sheet.
      Navigator.of(context).pop();
      Get.snackbar('Thanks!', 'Your feedback has been sent.',
          snackPosition: SnackPosition.BOTTOM,
          backgroundColor: AppColors.card,
          colorText: AppColors.white,
          duration: const Duration(seconds: 3));
    } on FeedbackException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Title, error and buttons are pinned; only the fields scroll when the
    // keyboard leaves too little room, so Send stays reachable.
    return AppSheet(children: [
      Text('Send feedback', style: AppText.heading(size: 22)),
      const SizedBox(height: 20),
      Flexible(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Field(
                controller: _name,
                enabled: !_sending,
                hint: 'Your name',
                maxLength: FeedbackService.maxNameLength,
                textInputAction: TextInputAction.next,
                onSubmitted: (_) => _messageFocus.requestFocus(),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in FeedbackCategory.values)
                    _CategoryPill(
                      category: c,
                      selected: c == _category,
                      onTap:
                          _sending ? null : () => setState(() => _category = c),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              _Field(
                controller: _message,
                focusNode: _messageFocus,
                enabled: !_sending,
                hint: _category == FeedbackCategory.bug
                    ? 'What happened?'
                    : 'What would you like to tell us?',
                maxLength: FeedbackService.maxMessageLength,
                maxLines: 6,
                minLines: 4,
              ),
              const SizedBox(height: 20),
              _LogsRow(
                value: _includeLogs,
                onChanged:
                    _sending ? null : (v) => setState(() => _includeLogs = v),
                onView: () => showAppSheet(ActivitySheet(logs: _logs)),
              ),
            ],
          ),
        ),
      ),
      if (_error != null) ...[
        const SizedBox(height: 12),
        Text(_error!, style: AppText.subtitle(color: AppColors.accent)),
      ],
      const SizedBox(height: 16),
      SheetButton(label: 'Send', onTap: _send, busy: _sending),
      const SizedBox(height: 4),
      SheetTextButton(
          label: 'Cancel',
          onTap: _sending ? null : () => Navigator.of(context).pop()),
    ]);
  }
}

class _CategoryPill extends StatelessWidget {
  final FeedbackCategory category;
  final bool selected;
  final VoidCallback? onTap;
  const _CategoryPill(
      {required this.category, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        inMutuallyExclusiveGroup: true,
        selected: selected,
        button: true,
        child: Material(
          color: selected ? AppColors.surfaceSelected : AppColors.canvas,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (selected) ...[
                  Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                        color: AppColors.accent, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                ],
                Text(category.label,
                    style: selected
                        ? AppText.title(size: 14)
                        : AppText.subtitle()),
              ]),
            ),
          ),
        ),
      );
}

class _LogsRow extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final VoidCallback onView;
  const _LogsRow(
      {required this.value, required this.onChanged, required this.onView});

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Include recent app activity',
                    style: AppText.title(size: 14)),
                const SizedBox(height: 4),
                Text('Helps us find the problem. No song names or searches.',
                    style: AppText.caption(color: AppColors.textSecondary)),
                InkWell(
                  onTap: onView,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text('View',
                        style: AppText.caption(color: AppColors.textPrimary)
                            .copyWith(
                                decoration: TextDecoration.underline,
                                fontWeight: FontWeight.w600)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          AppToggle(value: value, onChanged: onChanged),
        ],
      );
}

/// Exactly what "Include recent app activity" adds to the message.
class ActivitySheet extends StatelessWidget {
  final String logs;
  const ActivitySheet({super.key, required this.logs});

  @override
  Widget build(BuildContext context) {
    final lines = logs.isEmpty ? const <String>[] : logs.split('\n');
    return AppSheet(children: [
      Text('What will be sent', style: AppText.heading(size: 22)),
      const SizedBox(height: 8),
      Text(
          'These steps are added to your feedback, and deleted after '
          '30 days.',
          style: AppText.subtitle()),
      const SizedBox(height: 20),
      Flexible(
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.canvas,
            borderRadius: BorderRadius.circular(AppRadius.card),
          ),
          child: lines.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child:
                      Text('Nothing recorded yet.', style: AppText.subtitle()),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  // Newest at the bottom, like the log, and start there.
                  reverse: true,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  itemCount: lines.length,
                  itemBuilder: (_, i) => _line(lines[lines.length - 1 - i]),
                ),
        ),
      ),
      const SizedBox(height: 20),
      SheetButton(label: 'Done', onTap: () => Navigator.of(context).pop()),
    ]);
  }

  /// "21:04:12  Opened Search" (see ActivityEntry.toString).
  Widget _line(String line) {
    final split = line.indexOf('  ');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          SizedBox(
            width: 72,
            child: Text(line.substring(0, split),
                style: AppText.caption().copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()])),
          ),
          Expanded(
            child: Text(line.substring(split + 2),
                style: AppText.subtitle(color: AppColors.textPrimary)),
          ),
        ],
      ),
    );
  }
}

class _Field extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hint;
  final int maxLength;
  final int maxLines;
  final int? minLines;
  final bool enabled;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;

  const _Field({
    required this.controller,
    required this.hint,
    required this.maxLength,
    this.focusNode,
    this.maxLines = 1,
    this.minLines,
    this.enabled = true,
    this.textInputAction,
    this.onSubmitted,
  });

  @override
  Widget build(BuildContext context) {
    OutlineInputBorder border(Color color) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          borderSide: BorderSide(color: color),
        );
    return TextField(
      controller: controller,
      focusNode: focusNode,
      enabled: enabled,
      maxLines: maxLines,
      minLines: minLines,
      maxLength: maxLength,
      textInputAction: textInputAction,
      onSubmitted: onSubmitted,
      textCapitalization: TextCapitalization.sentences,
      style: AppText.subtitle(size: 15, color: AppColors.textPrimary),
      cursorColor: AppColors.accent,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: AppText.subtitle(color: AppColors.textTertiary),
        counterText: '', // length is a guard rail, not a writing prompt
        filled: true,
        fillColor: AppColors.surfaceSelected,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: border(Colors.transparent),
        enabledBorder: border(Colors.transparent),
        disabledBorder: border(Colors.transparent),
        focusedBorder: border(AppColors.accent),
      ),
    );
  }
}
