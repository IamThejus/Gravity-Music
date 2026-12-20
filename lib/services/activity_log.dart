// services/activity_log.dart
//
// A short record of what the app did recently, attached to feedback
// when the user agrees (see feedback_dialog.dart, which also shows it to them
// in full before sending).
//
// ── What may go in ──────────────────────────────────────────────────────────
// Steps, never content: "Opened Search", "Main source refused the link (403)".
// NOT song/artist names, video IDs, search text, stream URLs (those carry the
// user's IP), visitorData or account details. Callers pass fixed wording plus
// status codes; [_clean] is a safety net for exception text, not a licence to
// log content.
//
// The last hour is also kept in a small file in the app's private storage,
// because people close an app that is stuck and report it after reopening. It
// never leaves the phone except in a report. Described in the README; keep
// that accurate.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;

class ActivityEntry {
  final DateTime at;
  final String text;
  const ActivityEntry(this.at, this.text);

  String get time {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
  }

  @override
  String toString() => '$time  $text';
}

class ActivityLog {
  ActivityLog._();

  /// Keep at least this many entries, however old, so a report written ten
  /// minutes after the problem still has something in it…
  static const int minEntries = 100;

  /// …and everything this recent, up to [maxEntries].
  static const Duration recent = Duration(minutes: 5);
  static const int maxEntries = 300;

  /// Mirrors the `feedback_logs_size` CHECK constraint in supabase/schema.sql.
  static const int maxExportLength = 8000;

  static final List<ActivityEntry> _entries = [];

  static List<ActivityEntry> get entries => List.unmodifiable(_entries);

  static void add(String text, {DateTime? at}) {
    final now = at ?? DateTime.now();
    final clean = _clean(text);
    if (clean.isEmpty) return;
    _entries.add(ActivityEntry(now, clean));
    while (_entries.length > minEntries &&
        (_entries.length > maxEntries ||
            now.difference(_entries.first.at) > recent)) {
      _entries.removeAt(0);
    }
    if (_file != null) _saveTimer ??= Timer(_saveDelay, save);
  }

  // ── Across restarts ────────────────────────────────────────────────────────

  /// How old a step may be and still be carried over to the next start.
  static const Duration keepFor = Duration(hours: 1);
  static const Duration _saveDelay = Duration(seconds: 2);

  static File? _file;
  static Timer? _saveTimer;

  /// Load the steps from before the app was closed and keep [file] up to date
  /// from here on. Best effort: a missing or damaged file is an empty log.
  static void persistTo(File file, {DateTime? now}) {
    final at = now ?? DateTime.now();
    try {
      if (file.existsSync()) {
        final earlier = [
          for (final e in jsonDecode(file.readAsStringSync()) as List)
            ActivityEntry(
                DateTime.fromMillisecondsSinceEpoch(e[0] as int), '${e[1]}'),
        ].where((e) => at.difference(e.at) <= keepFor).toList();
        if (earlier.isNotEmpty) {
          _entries.insertAll(0, [...earlier, ActivityEntry(at, 'App started')]);
        }
      }
    } catch (_) {}
    _file = file;
  }

  /// Write the file now. Called when leaving the app, which may be the last
  /// chance before Android ends it.
  static void save() {
    _saveTimer?.cancel();
    _saveTimer = null;
    try {
      _file?.writeAsStringSync(jsonEncode([
        for (final e in _entries) [e.at.millisecondsSinceEpoch, e.text]
      ]));
    } catch (_) {}
  }

  /// The entries as text, newest kept when it has to be shortened.
  static String export() {
    final lines = <String>[];
    var length = 0;
    for (final e in _entries.reversed) {
      final line = e.toString();
      if (length + line.length + 1 > maxExportLength) break;
      length += line.length + 1;
      lines.add(line);
    }
    return lines.reversed.join('\n');
  }

  /// A loggable name for [e]. Exception text can carry file paths (which
  /// contain video IDs), so only short messages we or the player wrote get
  /// through; anything else is reduced to its type.
  static String describe(Object e) {
    final String text;
    if (e is PlatformException) {
      text = e.message ?? '';
    } else if ('$e'.startsWith('Exception: ')) {
      text = '$e'.substring('Exception: '.length);
    } else {
      return '${e.runtimeType}';
    }
    final safe = text.isNotEmpty &&
        text.length <= 80 &&
        !RegExp(r'[/\\]').hasMatch(text);
    return safe ? text : '${e.runtimeType}';
  }

  /// Tests only.
  static void clear() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _file = null;
    _entries.clear();
  }

  static String _clean(String s) {
    var out = s
        .replaceAll(RegExp(r'\w+://\S+'), '[link]')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (out.length > 120) out = '${out.substring(0, 117)}...';
    return out;
  }
}
