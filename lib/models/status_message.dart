// models/status_message.dart
//
// A message from the maintainer to everyone using the app ("songs aren't
// playing, we're on it"). Source: docs/status.json, published with the
// website. Its format is documented in the README ("Service messages") and
// checked by tool/check_status.py in CI.
//
// The same fields are read natively for the closed-app check; keep
// Notices.kt in step with any change here.

import '../services/version_comparator.dart';

enum StatusType { issue, maintenance, fixed, info }

class StatusMessage {
  /// Identifies the message. Dismissal and notifications are remembered per
  /// id, so a new id is what makes an edited message show again.
  final String id;
  final StatusType type;
  final String title;
  final String message;

  /// Last day it is shown, `yyyy-MM-dd`, or null for "until removed".
  final String? until;

  /// When the maintainer last updated it, for "Updated 10 minutes ago".
  final DateTime? updated;

  /// Only shown on app versions in this range, inclusive.
  final String? minVersion;
  final String? maxVersion;

  const StatusMessage({
    required this.id,
    required this.type,
    required this.title,
    this.message = '',
    this.until,
    this.updated,
    this.minVersion,
    this.maxVersion,
  });

  /// Null when there is no message (`{}`) or it is unusable. A typo in the
  /// file must never break the app, so nothing here throws.
  static StatusMessage? fromJson(Object? json) {
    if (json is! Map) return null;
    String? text(String key) {
      final v = json[key];
      return v is String && v.trim().isNotEmpty ? v.trim() : null;
    }

    final id = text('id');
    final title = text('title');
    if (id == null || title == null) return null;
    return StatusMessage(
      id: id,
      type: StatusType.values.firstWhere((t) => t.name == text('type'),
          orElse: () => StatusType.info),
      title: title,
      message: text('message') ?? '',
      until: text('until'),
      updated: DateTime.tryParse(text('updated') ?? ''),
      minVersion: text('minVersion'),
      maxVersion: text('maxVersion'),
    );
  }

  bool isActive({required DateTime now, required String appVersion}) {
    final last = until;
    if (last != null) {
      // ISO dates compare correctly as text.
      final today = now.toIso8601String().substring(0, 10);
      if (today.compareTo(last) > 0) return false;
    }
    if (minVersion != null &&
        VersionComparator.compare(appVersion, minVersion!) < 0) {
      return false;
    }
    if (maxVersion != null &&
        VersionComparator.compare(appVersion, maxVersion!) > 0) {
      return false;
    }
    return true;
  }

  /// "Updated 10 minutes ago", or null when the file doesn't say.
  String? updatedLabel(DateTime now) {
    final at = updated;
    if (at == null) return null;
    final d = now.difference(at);
    String n(int v, String unit) => 'Updated $v $unit${v == 1 ? '' : 's'} ago';
    if (d.inMinutes < 1) return 'Updated just now';
    if (d.inMinutes < 60) return n(d.inMinutes, 'minute');
    if (d.inHours < 24) return n(d.inHours, 'hour');
    return n(d.inDays, 'day');
  }
}
