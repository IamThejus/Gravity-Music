import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saragama/models/status_message.dart';
import 'package:saragama/services/status_service.dart';

void main() {
  final now = DateTime(2026, 12, 17, 12);
  StatusMessage msg([Map<String, Object?> extra = const {}]) =>
      StatusMessage.fromJson(
          {'id': 'a', 'title': 'T', 'type': 'issue', ...extra})!;

  group('fromJson', () {
    test('{} and unusable files mean no message', () {
      for (final j in <Object?>[
        {}, [], null, 'x', {'id': 'a'}, {'title': 'T'}, {'id': 1, 'title': 2}, //
      ]) {
        expect(StatusMessage.fromJson(j), isNull, reason: '$j');
      }
    });

    test('an unknown type still shows', () {
      expect(msg({'type': 'outage'}).type, StatusType.info);
    });
  });

  group('isActive', () {
    bool active(Map<String, Object?> extra, {String v = '3.0.1'}) =>
        msg(extra).isActive(now: now, appVersion: v);

    test('"until" includes its own day', () {
      expect(active({'until': '2026-12-17'}), isTrue);
      expect(active({'until': '2026-12-16'}), isFalse);
      expect(active({}), isTrue);
    });

    test('version range is inclusive', () {
      expect(active({'maxVersion': '3.0.0'}), isFalse);
      expect(active({'maxVersion': '3.0.1'}), isTrue);
      expect(active({'minVersion': '3.0.2'}), isFalse);
      expect(active({'minVersion': '3.0.1'}), isTrue);
    });
  });

  test('updatedLabel', () {
    final at = DateTime.utc(2026, 12, 17, 10);
    String? label(Duration later) =>
        msg({'updated': '2026-12-17T15:30:00+05:30'})
            .updatedLabel(at.add(later));
    expect(label(const Duration(seconds: 20)), 'Updated just now');
    expect(label(const Duration(minutes: 1)), 'Updated 1 minute ago');
    expect(label(const Duration(hours: 5)), 'Updated 5 hours ago');
    expect(label(const Duration(days: 2)), 'Updated 2 days ago');
    expect(msg().updatedLabel(now), isNull);
  });

  group('StatusService', () {
    http.Response ok(Object o) =>
        http.Response.bytes(utf8.encode(jsonEncode(o)), 200);

    test('reads accents and dashes correctly without a charset', () async {
      final m = await StatusService.fetch(
          client: MockClient((_) async => ok({'id': 'a', 'title': 'Café — ok'})));
      expect(m!.title, 'Café — ok');
    });

    test('falls back to GitHub when the website is down or broken', () async {
      for (final first in [
        http.Response('', 500),
        http.Response('<html>', 200)
      ]) {
        final hosts = <String>[];
        final m = await StatusService.fetch(client: MockClient((r) async {
          hosts.add(r.url.host);
          return hosts.length == 1 ? first : ok({'id': 'a', 'title': 'T'});
        }));
        expect(m, isNotNull);
        expect(hosts, ['gravity.iamthejus.in', 'raw.githubusercontent.com']);
      }
    });

    test('"no message" is different from "could not check"', () async {
      expect(
          await StatusService.fetch(client: MockClient((_) async => ok({}))),
          isNull);
      expect(
          StatusService.fetch(
              client: MockClient((_) async => http.Response('', 404))),
          throwsA(isA<StatusUnavailable>()));
    });
  });

  test('the published docs/status.json is readable by the app', () {
    final json = jsonDecode(File('docs/status.json').readAsStringSync());
    expect(json, isA<Map>());
    if ((json as Map).isNotEmpty) {
      expect(StatusMessage.fromJson(json), isNotNull);
    }
  });
}
