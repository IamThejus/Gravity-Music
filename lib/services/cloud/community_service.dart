// services/cloud/community_service.dart
//
// Community recommendations: "Popular on Gravity", "More like this", and the
// community share of "up next". Read-only, aggregate-only, cached hard.
//
// ── Where the data comes from ──────────────────────────────────────────────
// Supabase rebuilds two summary tables every night (see the "Community
// recommendations" section of supabase/schema.sql) from signed-in users'
// synced playlists and liked songs — skipping everyone who opted out — and
// exposes them through two functions:
//
//   community_home()        → { popular: [...80 songs], related_ids: [...] }
//   community_related(vid)  → up to 10 songs that "go well with" vid
//
// Only song metadata comes back: never user ids, never per-song counts. A
// song counts as popular only when ≥5 people have it, a pair only when ≥3
// people keep both in one playlist (thresholds live in the SQL).
//
// ── What it costs (free-plan egress) ───────────────────────────────────────
//   • community_home: once per phone per day (~25 KB), cached 24h.
//   • community_related: ONLY for songs listed in related_ids (a few hundred
//     out of everything people play), each cached 3 days. Most plays cost
//     nothing.
//   • Failures back off for 30 min, so a missing function (SQL not run yet)
//     or an outage can't turn into a request per screen open.
// Works signed in or not — the functions are callable with the anon key.
//
// ── Opt-out ────────────────────────────────────────────────────────────────
// Contributing is ON by default for signed-in users (the user chose an
// opt-out model, with a one-time notice — see community_notice.dart). The
// server row in `community_opt_out` is the source of truth: it's pulled on
// every full sync, and only an explicit toggle writes it. That way a second
// device's default can never silently undo an opt-out made on the first.

import 'dart:async';

import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../util/log.dart';
import '../cache_service.dart';
import '../recommendation_service.dart';
import '../thumb_util.dart';
import 'auth_service.dart';
import 'supabase_config.dart';

/// The daily community payload.
class CommunityHome {
  /// Songs ≥5 people have, most widely held first (up to 80).
  final List<RecommendedTrack> popular;

  /// Songs that have at least one "goes well together" match — the only ones
  /// worth asking community_related about.
  final Set<String> relatedIds;

  const CommunityHome({required this.popular, required this.relatedIds});

  static const empty = CommunityHome(popular: [], relatedIds: {});

  factory CommunityHome.fromJson(Map<String, dynamic> json) => CommunityHome(
        popular: CommunityService.parseTracks(json['popular']),
        relatedIds: {
          for (final id in (json['related_ids'] as List? ?? const []))
            if (id is String && id.isNotEmpty) id,
        },
      );
}

class CommunityService {
  CommunityService._();

  static const _homeKey = 'community:home';
  static const _homeTtlMinutes = 24 * 60;
  static const _relatedTtlMinutes = 3 * 24 * 60;
  static const _failureBackoff = Duration(minutes: 30);

  static const _contributeKey = 'communityContribute';
  static const noticeShownKey = 'communityNoticeShown';

  static DateTime? _lastFailure;
  static Future<CommunityHome>? _homeInFlight;

  static Box get _prefs => Hive.box('AppPrefs');

  // ── Reading ──────────────────────────────────────────────────────────────

  /// Today's community payload: the cached copy while it's under 24h old,
  /// otherwise one fetch. Offline / not configured / failing → the last saved
  /// copy, or [CommunityHome.empty] (the shelf then simply doesn't show).
  static Future<CommunityHome> home() {
    final fresh = CacheService.getJson(_homeKey, _homeTtlMinutes);
    if (fresh != null) return Future.value(CommunityHome.fromJson(fresh));
    return _homeInFlight ??= _fetchHome().whenComplete(() {
      _homeInFlight = null;
    });
  }

  static Future<CommunityHome> _fetchHome() async {
    final stale = CacheService.getAnyJson(_homeKey);
    final fallback =
        stale == null ? CommunityHome.empty : CommunityHome.fromJson(stale);
    if (!await _canCall()) return fallback;
    try {
      final res = await Supabase.instance.client
          .rpc('community_home')
          .timeout(const Duration(seconds: 10));
      if (res is! Map) return fallback;
      final json = Map<String, dynamic>.from(res);
      CacheService.putJson(_homeKey, json);
      return CommunityHome.fromJson(json);
    } catch (e) {
      _noteFailure('community_home', e);
      return fallback;
    }
  }

  /// Songs that "go well with" [videoId] — empty for the (vast majority of)
  /// songs without a match, at no network cost.
  static Future<List<RecommendedTrack>> related(String videoId) async {
    if (videoId.isEmpty) return const [];
    final key = 'community:related:$videoId';
    final fresh = CacheService.getJson(key, _relatedTtlMinutes);
    if (fresh != null) return parseTracks(fresh['tracks']);

    final index = await home();
    if (!index.relatedIds.contains(videoId)) return const [];

    final stale = CacheService.getAnyJson(key);
    final fallback = stale == null ? const <RecommendedTrack>[]
        : parseTracks(stale['tracks']);
    if (!await _canCall()) return fallback;
    try {
      final res = await Supabase.instance.client
          .rpc('community_related', params: {'vid': videoId})
          .timeout(const Duration(seconds: 8));
      final list = res is List ? res : const [];
      CacheService.putJson(key, {'tracks': list});
      return parseTracks(list);
    } catch (e) {
      _noteFailure('community_related', e);
      return fallback;
    }
  }

  /// Rows → tracks. Tolerant of missing fields; drops rows without an id.
  static List<RecommendedTrack> parseTracks(Object? raw) {
    if (raw is! List) return const [];
    final out = <RecommendedTrack>[];
    for (final row in raw) {
      if (row is! Map) continue;
      final id = row['video_id'];
      if (id is! String || id.isEmpty) continue;
      out.add(RecommendedTrack(
        videoId: id,
        title: (row['title'] as String?) ?? '',
        artist: (row['artist'] as String?) ?? '',
        thumbnail: ThumbUtil.get((row['thumbnail'] as String?) ?? '',
            ThumbnailSize.tile),
        duration: (row['duration'] as String?) ?? '',
      ));
    }
    return out;
  }

  // ── Contributing (opt-out) ───────────────────────────────────────────────

  /// Whether this user's synced library feeds the community summaries.
  /// Meaningful only when signed in — a signed-out user has nothing synced.
  static bool get contributes => _prefs.get(_contributeKey) != false;

  /// The Settings toggle. Writes the server row so the next nightly rebuild
  /// includes / excludes this user. Throws if the server write fails, so the
  /// UI can revert the switch instead of showing a choice that didn't stick.
  static Future<void> setContributes(bool value) async {
    final auth = AuthService.instance;
    if (!auth.isReady || !auth.isSignedIn) {
      throw StateError('Sign in to change this setting.');
    }
    final uid = auth.currentUser!.id;
    final table = Supabase.instance.client.from('community_opt_out');
    if (value) {
      await table.delete().eq('user_id', uid);
    } else {
      await table.upsert({'user_id': uid});
    }
    _prefs.put(_contributeKey, value);
  }

  /// Adopt the server's choice (called on every full sync). Silent on failure
  /// — e.g. before the SQL has been run, the table simply doesn't exist yet.
  static Future<void> pullOptOut() async {
    final auth = AuthService.instance;
    if (!auth.isReady || !auth.isSignedIn) return;
    try {
      final rows = await Supabase.instance.client
          .from('community_opt_out')
          .select('user_id')
          .eq('user_id', auth.currentUser!.id);
      _prefs.put(_contributeKey, (rows as List).isEmpty);
    } catch (e) {
      logD('community', 'pullOptOut failed — $e');
    }
  }

  // ── Internals ────────────────────────────────────────────────────────────

  /// Supabase is initialized after the first frame (see main.dart), so a
  /// Home built at cold start may ask before it's ready: wait briefly rather
  /// than giving up for the whole day.
  static Future<bool> _canCall() async {
    if (!SupabaseConfig.isConfigured) return false; // fork / offline build
    final last = _lastFailure;
    if (last != null && DateTime.now().difference(last) < _failureBackoff) {
      return false;
    }
    for (var i = 0; i < 30 && !AuthService.instance.isReady; i++) {
      await Future.delayed(const Duration(milliseconds: 300));
    }
    return AuthService.instance.isReady;
  }

  static void _noteFailure(String what, Object e) {
    _lastFailure = DateTime.now();
    logD('community', '$what failed — ${e.runtimeType}: $e');
  }
}
