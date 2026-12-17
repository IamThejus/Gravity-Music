// services/status_service.dart
//
// Downloads the maintainer's service message (docs/status.json). A plain GET
// of a static file on the website: nothing about the user is sent.

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/status_message.dart';

class StatusService {
  /// Tried in order. The second reads the same file straight from the repo, so
  /// a lapsed domain or a broken site deploy doesn't cut off messages. It is
  /// deliberately not on Supabase: a message about an outage must survive it.
  static const List<String> urls = [
    if (_override != '') _override,
    if (_override == '') ...[
      'https://gravity.iamthejus.in/status.json',
      'https://raw.githubusercontent.com/IamThejus/Gravity-Music/main/docs/status.json',
    ],
  ];

  /// For testing a message before publishing it:
  /// `--dart-define=GM_STATUS_URL=http://127.0.0.1:8000/status.json`
  static const _override = String.fromEnvironment('GM_STATUS_URL');

  /// The published message, or null when there is none. Throws when no source
  /// could be read, so the caller can keep what it already shows.
  static Future<StatusMessage?> fetch({http.Client? client}) async {
    final web = client ?? http.Client();
    try {
      for (final url in urls) {
        try {
          final res =
              await web.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
          if (res.statusCode != 200) continue;
          // bodyBytes: GitHub serves raw files without a charset, which
          // `body` would decode as Latin-1.
          return StatusMessage.fromJson(jsonDecode(utf8.decode(res.bodyBytes)));
        } catch (_) {
          // Offline, blocked or malformed: try the next one.
        }
      }
    } finally {
      if (client == null) web.close();
    }
    throw const StatusUnavailable();
  }
}

class StatusUnavailable implements Exception {
  const StatusUnavailable();
}
