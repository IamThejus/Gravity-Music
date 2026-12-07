// services/home_shelves.dart
//
// Pure selection logic behind the Home shelves that are computed ON-DEVICE
// ("Your Top Songs", "Rediscover") plus the daily rotation shared with
// "Popular on Gravity". No Hive, no network, no Flutter — the callers hand in
// the data, so every rule here is unit-tested (test/services/home_shelves_test).

import 'dart:math';

import 'library_service.dart';
import 'listening_history_service.dart';
import 'recommendation_service.dart';

/// The listening history doesn't keep per-play timestamps, only a total count
/// and the last play. So "top songs" = songs still in rotation (played within
/// [window]) ranked by how often they've been played, ties → most recent.
List<RecommendedTrack> topSongs(
  List<HistoryEntry> history,
  DateTime now, {
  Duration window = const Duration(days: 30),
  int minPlays = 2,
  int limit = 20,
}) {
  final since = now.subtract(window).millisecondsSinceEpoch;
  final picked = history
      .where((e) => e.lastMs >= since && e.count >= minPlays)
      .toList()
    ..sort((a, b) {
      final byCount = b.count.compareTo(a.count);
      return byCount != 0 ? byCount : b.lastMs.compareTo(a.lastMs);
    });
  return picked.take(limit).map(_fromHistory).toList();
}

/// Songs the user clearly cared about but hasn't heard for [idle]:
///   • liked songs not played on this device for [idle] (or never played
///     here, if they were liked more than [idle] ago — or before like-dates
///     were recorded), and
///   • songs played at least [minPlays] times whose last play is older
///     than [idle].
/// Rotated per day so the shelf is stable within a day but changes daily.
/// Anything played within [idle] drops out — so a song leaves the shelf as
/// soon as it's played.
List<RecommendedTrack> rediscover(
  List<LibraryTrack> liked,
  List<HistoryEntry> history,
  DateTime now, {
  Duration idle = const Duration(days: 30),
  int minPlays = 3,
  int limit = 15,
}) {
  final cutoff = now.subtract(idle).millisecondsSinceEpoch;
  final byId = {for (final e in history) e.videoId: e};
  final seen = <String>{};
  final out = <RecommendedTrack>[];

  for (final t in liked) {
    if (t.videoId.isEmpty || !seen.add(t.videoId)) continue;
    final h = byId[t.videoId];
    final stale = h != null
        ? h.lastMs < cutoff
        : (t.addedAt == null || t.addedAt!.millisecondsSinceEpoch < cutoff);
    if (stale) {
      out.add(RecommendedTrack(
        videoId: t.videoId,
        title: t.title,
        artist: t.artist,
        thumbnail: t.thumbnail,
        duration: t.duration,
      ));
    }
  }
  for (final e in history) {
    if (e.count < minPlays || e.lastMs >= cutoff) continue;
    if (!seen.add(e.videoId)) continue;
    out.add(_fromHistory(e));
  }
  return rotateDaily(out, now, count: limit);
}

/// A deterministic per-day shuffle: the same [day] always yields the same
/// order, the next day a different one. Keeps a shelf stable while the user
/// browses, but fresh tomorrow — without any network.
List<T> rotateDaily<T>(List<T> items, DateTime day, {required int count}) {
  final seed = day.year * 10000 + day.month * 100 + day.day;
  final copy = List<T>.from(items)..shuffle(Random(seed));
  return copy.take(count).toList();
}

RecommendedTrack _fromHistory(HistoryEntry e) => RecommendedTrack(
      videoId: e.videoId,
      title: e.title,
      artist: e.artist,
      thumbnail: e.thumbnail,
      duration: e.duration,
    );
