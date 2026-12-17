import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:saragama/services/activity_log.dart';

void main() {
  setUp(ActivityLog.clear);
  final t = DateTime(2026, 12, 17, 21, 4, 5);

  test('entries read as "time  step"', () {
    ActivityLog.add('Opened Search', at: t);
    expect(ActivityLog.export(), '21:04:05  Opened Search');
  });

  test('keeps the last 100 steps however old, and 5 minutes beyond that', () {
    for (var i = 0; i < 150; i++) {
      ActivityLog.add('old $i', at: t);
    }
    expect(ActivityLog.entries, hasLength(150), reason: 'all recent');
    ActivityLog.add('now', at: t.add(const Duration(hours: 1)));
    expect(ActivityLog.entries, hasLength(ActivityLog.minEntries));
    expect(ActivityLog.entries.last.text, 'now');
  });

  test('never grows past the cap, and the export fits the database', () {
    for (var i = 0; i < 1000; i++) {
      ActivityLog.add('$i ${'x' * 200}', at: t);
    }
    expect(ActivityLog.entries, hasLength(ActivityLog.maxEntries));
    final out = ActivityLog.export();
    expect(out.length, lessThanOrEqualTo(ActivityLog.maxExportLength));
    expect(out.split('\n').last, contains('999'), reason: 'newest kept');
  });

  test('links and line breaks never get through', () {
    ActivityLog.add(
        'bad https://r1.googlevideo.com/videoplayback?ip=1.2.3.4&id=x\nnext',
        at: t);
    expect(ActivityLog.entries.single.text, 'bad [link] next');
  });

  group('describe', () {
    test('keeps our own wording and the player\'s', () {
      expect(ActivityLog.describe(Exception('Download failed (403)')),
          'Download failed (403)');
      expect(
          ActivityLog.describe(
              PlatformException(code: '0', message: 'Source error')),
          'Source error');
    });

    test('drops anything that could carry a path, and foreign errors', () {
      expect(ActivityLog.describe(Exception('open /data/app/dQw4w9WgXcQ.m4a')),
          isNot(contains('dQw4w9WgXcQ')));
      expect(ActivityLog.describe(StateError('song dQw4w9WgXcQ')),
          'StateError');
    });
  });
}
