import 'package:flutter_test/flutter_test.dart';
import 'package:saragama/services/playback_retry_guard.dart';

void main() {
  final t0 = DateTime(2026, 12, 17, 20);
  DateTime at(int s) => t0.add(Duration(seconds: s));

  test('retries twice, then gives up', () {
    final g = PlaybackRetryGuard();
    expect(g.shouldRetry('a', now: at(0)), isTrue);
    expect(g.shouldRetry('a', now: at(4)), isTrue);
    expect(g.shouldRetry('a', now: at(8)), isFalse);
  });

  test('a manual replay after giving up gets fresh retries', () {
    final g = PlaybackRetryGuard();
    for (final s in [0, 4, 8]) {
      g.shouldRetry('a', now: at(s));
    }
    expect(g.shouldRetry('a', now: at(10)), isTrue);
  });

  test('another track starts its own count', () {
    final g = PlaybackRetryGuard();
    g.shouldRetry('a', now: at(0));
    g.shouldRetry('a', now: at(4));
    expect(g.shouldRetry('b', now: at(8)), isTrue);
    expect(g.shouldRetry('b', now: at(9)), isTrue);
    expect(g.shouldRetry('b', now: at(10)), isFalse);
  });

  test('failures far apart never add up', () {
    final g = PlaybackRetryGuard();
    for (var i = 0; i < 10; i++) {
      expect(g.shouldRetry('a', now: at(i * 90)), isTrue);
    }
  });
}
