import 'package:flutter_test/flutter_test.dart';
import 'package:saragama/services/home_shelves.dart';
import 'package:saragama/services/library_service.dart';
import 'package:saragama/services/listening_history_service.dart';

final _now = DateTime(2026, 12, 7, 12);

HistoryEntry _h(String id, {required int count, required int daysAgo}) {
  final ms = _now.subtract(Duration(days: daysAgo)).millisecondsSinceEpoch;
  return HistoryEntry(
    videoId: id,
    title: 'T$id',
    artist: 'A$id',
    thumbnail: '',
    duration: '3:00',
    count: count,
    firstMs: ms,
    lastMs: ms,
  );
}

LibraryTrack _liked(String id, {DateTime? addedAt}) => LibraryTrack(
      videoId: id,
      title: 'T$id',
      artist: 'A$id',
      thumbnail: '',
      duration: '3:00',
      addedAt: addedAt,
    );

List<String> _ids(Iterable<dynamic> tracks) =>
    tracks.map((t) => t.videoId as String).toList();

void main() {
  group('topSongs', () {
    test('ranks by play count, ties broken by the most recent play', () {
      final out = topSongs([
        _h('a', count: 3, daysAgo: 5),
        _h('b', count: 9, daysAgo: 10),
        _h('c', count: 3, daysAgo: 1),
      ], _now);
      expect(_ids(out), ['b', 'c', 'a']);
    });

    test('drops songs played once or outside the window', () {
      final out = topSongs([
        _h('once', count: 1, daysAgo: 1),
        _h('old', count: 50, daysAgo: 31),
        _h('ok', count: 2, daysAgo: 29),
      ], _now);
      expect(_ids(out), ['ok']);
    });

    test('respects the limit', () {
      final history = [
        for (var i = 0; i < 30; i++) _h('s$i', count: 2 + i, daysAgo: 1),
      ];
      expect(topSongs(history, _now, limit: 20), hasLength(20));
    });
  });

  group('rediscover', () {
    test('liked songs not played lately come back; recent ones do not', () {
      final out = rediscover(
        [_liked('stale'), _liked('fresh')],
        [_h('stale', count: 1, daysAgo: 40), _h('fresh', count: 1, daysAgo: 2)],
        _now,
      );
      expect(_ids(out), ['stale']);
    });

    test('a never-played like counts only if liked long ago or undated', () {
      final out = rediscover(
        [
          _liked('undated'),
          _liked('longAgo', addedAt: _now.subtract(const Duration(days: 60))),
          _liked('justLiked', addedAt: _now.subtract(const Duration(days: 3))),
        ],
        const [],
        _now,
      );
      expect(_ids(out).toSet(), {'undated', 'longAgo'});
    });

    test('includes much-played songs gone quiet, not one-off plays', () {
      final out = rediscover(
        const [],
        [
          _h('loved', count: 3, daysAgo: 45),
          _h('oneOff', count: 2, daysAgo: 45),
          _h('current', count: 10, daysAgo: 1),
        ],
        _now,
      );
      expect(_ids(out), ['loved']);
    });

    test('a song both liked and in history appears once', () {
      final out = rediscover(
        [_liked('x'), _liked('x')],
        [_h('x', count: 5, daysAgo: 40)],
        _now,
      );
      expect(_ids(out), ['x']);
    });
  });

  group('rotateDaily', () {
    final items = List.generate(40, (i) => i);

    test('same day → same order, regardless of the time of day', () {
      final morning = rotateDaily(items, DateTime(2026, 12, 7, 6), count: 20);
      final night = rotateDaily(items, DateTime(2026, 12, 7, 23), count: 20);
      expect(morning, night);
    });

    test('a different day → a different order', () {
      final today = rotateDaily(items, DateTime(2026, 12, 7), count: 20);
      final tomorrow = rotateDaily(items, DateTime(2026, 12, 8), count: 20);
      expect(today, isNot(tomorrow));
    });

    test('takes count items, never more than exist, and keeps the input', () {
      expect(rotateDaily(items, _now, count: 20), hasLength(20));
      expect(rotateDaily([1, 2], _now, count: 20), hasLength(2));
      expect(items, List.generate(40, (i) => i));
    });
  });
}
