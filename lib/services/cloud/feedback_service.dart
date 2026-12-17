// services/cloud/feedback_service.dart
//
// Sends user feedback to Supabase. Deliberately account-free: feedback works
// whether or not the user has ever signed in, so it writes to `public.feedback`
// (insert-only for the anon role, rate-limited per install — see
// supabase/schema.sql) rather than to the auth.uid()-scoped sync tables.
//
// ── What gets sent ─────────────────────────────────────────────────────────
// Only what the user typed, plus the minimum needed to act on it:
//
//   • name          — exactly what they typed (required)
//   • category      — idea / bug / other, so the inbox can be triaged
//   • message       — exactly what they typed
//   • installation_id — the anonymous per-install UUID (see installation_id.dart)
//   • app_version, platform — so a bug report can be tied to a build
//   • logs          — ONLY with "Include recent app activity" on: the steps in
//                     ActivityLog, which the user can read in full before
//                     sending. Removed from the server after 30 days.
//
// The name is a display name the user chooses to type; it is NOT an account
// identifier and is never cross-referenced with anything. The install stays
// anonymous either way — installation_id identifies an install, not a person.
//
// Nothing else is collected: no listening history, no song names or video IDs,
// no stream URLs (those carry the user's IP), no account identifiers.
// This is an ALLOWLIST by construction — the payload below is built field by
// field, so nothing can leak in by being added to some shared context object.
// Keep it that way.

import 'dart:io' show Platform;

import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../util/log.dart';
import '../installation_id.dart';
import 'auth_service.dart';
import 'supabase_config.dart';

/// What the feedback is about. [wire] is the value stored in the database and
/// MUST stay in sync with the `feedback_category_check` constraint in
/// supabase/schema.sql — a value not in that list is rejected by Postgres.
enum FeedbackCategory {
  idea('idea', 'Idea'),
  bug('bug', 'Bug'),
  other('other', 'Anything else');

  const FeedbackCategory(this.wire, this.label);

  /// Stored value. Short and stable, so the label can be reworded freely.
  final String wire;

  /// What the user sees on the pill.
  final String label;
}

/// Thrown with a message that is safe to show the user as-is.
class FeedbackException implements Exception {
  final String message;
  const FeedbackException(this.message);
  @override
  String toString() => message;
}

class FeedbackService {
  FeedbackService._();

  /// Max message length — mirrors the CHECK constraint in schema.sql so the
  /// user is told locally instead of getting a database error.
  static const int maxMessageLength = 4000;
  static const int maxNameLength = 80;

  /// True when feedback can be submitted at all. False keeps the entry point
  /// hidden rather than showing a form that cannot work.
  static bool get isAvailable =>
      SupabaseConfig.isConfigured && AuthService.instance.isReady;

  /// Submit [message] about [category], attributed to [name].
  ///
  /// [name] is required. The column stays nullable so rows written before the
  /// field was mandatory still read back correctly — don't assume non-null
  /// when querying.
  static Future<void> submit({
    required String name,
    required FeedbackCategory category,
    required String message,
    String? logs,
  }) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw const FeedbackException('Please add your name.');
    }

    final trimmedMessage = message.trim();
    if (trimmedMessage.isEmpty) {
      throw const FeedbackException('Please write a message first.');
    }
    if (trimmedMessage.length > maxMessageLength) {
      throw const FeedbackException(
          'That message is too long — please shorten it.');
    }
    if (!isAvailable) {
      throw const FeedbackException(
          'Feedback needs a connection to the Gravity server. Try again later.');
    }

    try {
      final row = {
        'installation_id': installationId(),
        'name': trimmedName.substring(
            0, trimmedName.length.clamp(0, maxNameLength)),
        'category': category.wire,
        'message': trimmedMessage,
        'app_version': await _appVersion(),
        'platform': Platform.operatingSystem,
      };
      final table = Supabase.instance.client.from('feedback');
      if (logs == null || logs.isEmpty) {
        await table.insert(row);
      } else {
        try {
          await table.insert({...row, 'logs': logs});
        } on PostgrestException catch (e) {
          if (!isMissingLogsColumn(e)) rethrow;
          // The database hasn't had the `logs` column added yet (schema.sql).
          // The message matters more, so send it without them.
          logD('feedback', 'no logs column, sending without logs');
          await table.insert(row);
        }
      }
      logD('feedback',
          'submitted (${category.wire}, ${trimmedMessage.length} chars)');
    } on PostgrestException catch (e) {
      logD('feedback', 'submit failed — ${e.code}: ${e.message}');
      // The rate-limit trigger and the message CHECK constraint BOTH raise
      // SQLSTATE 23514, so match on the trigger's distinctive text rather than
      // the code — otherwise a constraint failure would be reported as a rate
      // limit. (Blank/over-long messages are already caught client-side above,
      // so reaching the constraint means a bug worth reporting honestly.)
      if (e.message.toLowerCase().contains('rate limit')) {
        throw const FeedbackException(
            "You've sent a few messages already — please try again later.");
      }
      throw const FeedbackException(
          "Couldn't send your feedback. Please try again.");
    } catch (e) {
      logD('feedback', 'submit failed — ${e.runtimeType}: $e');
      throw const FeedbackException(
          "Couldn't send your feedback. Check your connection and try again.");
    }
  }

  /// PostgREST's answer to a column it doesn't know (PGRST204), or Postgres's
  /// own (42703).
  static bool isMissingLogsColumn(PostgrestException e) =>
      (e.code == 'PGRST204' || e.code == '42703') && e.message.contains('logs');

  static String? _versionCache;
  static Future<String> _appVersion() async =>
      _versionCache ??= (await PackageInfo.fromPlatform()).version;
}
