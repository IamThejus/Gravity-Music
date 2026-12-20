// stream_service.dart
// Resolves a video ID into playable audio stream formats.
//
// ── Why this is shaped the way it is ────────────────────────────────────────
// YouTube now returns HTTP 403 for any stream URL whose `n` query parameter has
// not been correctly deciphered (it used to merely throttle). Deciphering `n`
// means executing YouTube's player JavaScript, which we do not want to do
// on-device.
//
// The way out is to use clients that never emit an `n` parameter at all:
//   • VISIONOS (Apple Vision Pro) — audio-only formats at full quality.
//   • IOS_PRODUCER — needs neither a session nor a PO token, but only offers
//     itag 18 (a 360p MP4 with ~96 kbps AAC inside): more data, lower quality,
//     no loudness. Strictly the backup.
// ANDROID_VR used to sit here too. YouTube now wants a PO token for it (URLs
// come back "OK" and then 403), so it is gone; don't re-add it.
//
// ── "OK" does not mean playable ─────────────────────────────────────────────
// YouTube buckets SESSIONS (visitorData) into experiments. In an affected one
// `/player` still answers OK with normal-looking URLs, but googlevideo serves
// only the first ~1 MB and 403s everything else, for every song, until the
// visitorData changes. Because the app caches visitorData, one unlucky session
// used to break playback on that phone permanently: each song resolved "OK",
// failed in the player, was re-resolved, and buffered forever (Dec 2026).
// Hence two rules, both load-bearing:
//   1. [_refusal] checks a URL is really served before a client is accepted.
//      It must ask for an OPEN-ENDED range: small ranges at the start succeed
//      even in a blocked session.
//   2. A refused session is replaced, not reused: see [_maxFreshSessions].
//
// PRIMARY path — call youtubei `/player` ourselves with those clients:
//   • one small `sw.js_data` fetch for visitorData (cached by the caller, see
//     MyAudioHandler.checkNGetUrl) plus one `/player` POST and a header-only
//     check of the resulting URL
//   • NO 1.2 MB watch-page download, so it is fast and easy on rate limits
//   • the response carries per-format `loudnessDb`, which volume_mixer.dart
//     needs — youtube_explode_dart does not expose it
//   • visitorData is what stops YouTube answering LOGIN_REQUIRED; without it
//     many tracks fail even though the client itself is accepted
//
// FALLBACK path — youtube_explode_dart. It fetches the watch page, so it
// carries a fuller session and can recover tracks the direct path cannot. It is
// slower and yields no loudness (normalization degrades to a no-op for those
// tracks, which volume_mixer already handles), so it is genuinely a fallback.
//
// If playback breaks again, suspect in this order: (1) the client version
// strings below have gone stale — refresh them from Metrolist's innertubex
// repo (YouTubeClient.kt); (2) YouTube started requiring a PO token for these
// clients too (look for "not served" in the [stream] logs); (3) the `n`
// situation changed. Test from a PHONE on mobile data as well as a PC, and
// with several visitorData values — one working session proves nothing.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yed;

import '../util/log.dart';

/// The request for saving a whole audio file to disk. googlevideo sends a
/// plain GET at about 33 KB/s (roughly playback speed, so minutes per song);
/// the same URL with a Range header comes at full speed.
http.Request audioDownloadRequest(String url) =>
    http.Request('GET', Uri.parse(url))..headers['Range'] = 'bytes=0-';

/// How long a download may go without receiving anything before it counts as
/// failed. Without a limit one dead connection holds up a playlist forever.
const downloadStall = Duration(seconds: 30);

// ── youtubei clients ────────────────────────────────────────────────────────

/// A youtubei client context. Only clients needing neither signature
/// deciphering nor a PO token belong here — anything else yields URLs we cannot
/// play.
class _YtClient {
  final String name;
  final String version;
  final String id;
  final String userAgent;
  final String osName;
  final String osVersion;
  final String deviceMake;
  final String deviceModel;

  const _YtClient({
    required this.name,
    required this.version,
    required this.id,
    required this.userAgent,
    required this.osName,
    required this.osVersion,
    required this.deviceMake,
    required this.deviceModel,
  });

  Map<String, dynamic> context(String? visitorData) => {
        'clientName': name,
        'clientVersion': version,
        'deviceMake': deviceMake,
        'deviceModel': deviceModel,
        'userAgent': userAgent,
        'osName': osName,
        'osVersion': osVersion,
        'hl': 'en',
        'timeZone': 'UTC',
        'utcOffsetMinutes': 0,
        if (visitorData != null) 'visitorData': visitorData,
      };
}

const _visionOsUserAgent =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 '
    '(KHTML, like Gecko) Version/26.0 Safari/605.1.15';

const _visionOs = _YtClient(
  name: 'VISIONOS',
  version: '1.02',
  id: '101',
  userAgent: _visionOsUserAgent,
  osName: 'visionOS',
  osVersion: '26.5.23O471',
  deviceMake: 'Apple',
  deviceModel: 'RealityDevice17,1',
);

/// Backup: no session, PO token or deciphering needed, but muxed itag 18 only.
const _iosProducer = _YtClient(
  name: 'IOS_PRODUCER',
  version: '0.10',
  id: '92',
  userAgent: 'com.google.ios.youtubeproducer/0.10 '
      '(iPhone16,2; U; CPU iOS 18_6_2 like Mac OS X;)',
  osName: 'iPhone',
  osVersion: '18.6.2.22G100',
  deviceMake: 'Apple',
  deviceModel: 'iPhone16,2',
);

/// How many brand-new sessions to try after the first one is refused. Roughly
/// a third of fresh sessions were affected when this was written, so two more
/// draws nearly always find a good one, and the good one is then cached.
const _maxFreshSessions = 2;

const _playerUrl =
    'https://www.youtube.com/youtubei/v1/player?prettyPrint=false';
const _swJsDataUrl = 'https://www.youtube.com/sw.js_data';

class StreamProvider {
  final bool playable;
  final List<Audio>? audioFormats;
  final String statusMSG;

  /// Raw playabilityStatus from the last client that refused the video
  /// ('UNPLAYABLE', 'LOGIN_REQUIRED', …), or '' when the failure wasn't a
  /// refusal. [statusMSG] is user-facing prose and is deliberately lossy —
  /// when the direct chain says UNPLAYABLE but the fallback then trips a rate
  /// limit, statusMSG describes the rate limit and the real cause is gone.
  /// Callers that need to *act* on the cause (see TrackRematchService) must
  /// read this instead.
  final String lastStatus;

  /// visitorData actually used for this fetch, so the caller can cache it and
  /// hand it back next time instead of re-fetching sw.js_data every track.
  final String? visitorData;

  /// What was tried, for the activity log in user reports: wording and status
  /// codes only (see ActivityLog for the rules). The log itself lives in the
  /// main isolate, so the steps travel back with the result.
  final List<String> trace;

  StreamProvider({
    required this.playable,
    this.audioFormats,
    this.statusMSG = '',
    this.lastStatus = '',
    this.visitorData,
    this.trace = const [],
  });

  /// Resolve [videoId]. Pass a previously returned [visitorData] to skip the
  /// sw.js_data round-trip. [client] is injectable for tests.
  static Future<StreamProvider> fetch(String videoId,
      {String? visitorData, http.Client? client}) async {
    final web = client ?? http.Client();
    final trace = <String>[];
    try {
      final r = await _fetch(videoId, visitorData, web, trace);
      return StreamProvider(
        playable: r.playable,
        audioFormats: r.audioFormats,
        statusMSG: r.statusMSG,
        lastStatus: r.lastStatus,
        visitorData: r.visitorData,
        trace: trace,
      );
    } finally {
      if (client == null) web.close();
    }
  }

  static Future<StreamProvider> _fetch(String videoId, String? visitorData,
      http.Client web, List<String> trace) async {
    logD('stream', 'fetch($videoId): requesting manifest…');

    var visitor = visitorData;
    if (visitor == null) {
      visitor = await _fetchVisitorData(web);
      logD(
          'stream',
          'fetch($videoId): visitorData '
              '${visitor == null ? "unavailable" : "acquired"}');
    }

    // ── Primary: direct youtubei /player ────────────────────────────────────
    var lastStatus = '';

    StreamProvider networkError() => StreamProvider(
        playable: false,
        statusMSG: 'Network error',
        lastStatus: lastStatus,
        visitorData: visitor);

    // VISIONOS, replacing the session only when the failure is about the
    // session rather than the video.
    for (var replaced = 0;; replaced++) {
      final _Attempt attempt;
      try {
        attempt = await _attempt(videoId, _visionOs, visitor, web, trace);
      } on SocketException {
        trace.add('Main source: no connection');
        return networkError();
      }
      if (attempt.formats != null) return _ok(attempt.formats!, visitor);
      if (attempt.status.isNotEmpty) lastStatus = attempt.status;
      if (!attempt.sessionRefused || replaced >= _maxFreshSessions) break;

      final fresh = await _fetchVisitorData(web);
      if (fresh == null) {
        trace.add('Could not get a new session');
        break;
      }
      trace.add('Trying a new session');
      logD('stream', 'fetch($videoId): session refused — trying a fresh one');
      visitor = fresh;
    }

    // Backup client. Its own UNPLAYABLE is never reported as the cause: it
    // supports fewer videos than VISIONOS, and TrackRematchService rewrites the
    // user's library on that status.
    try {
      final attempt =
          await _attempt(videoId, _iosProducer, visitor, web, trace);
      if (attempt.formats != null) return _ok(attempt.formats!, visitor);
      if (lastStatus.isEmpty && attempt.status != 'UNPLAYABLE') {
        lastStatus = attempt.status;
      }
    } on SocketException {
      return networkError();
    }

    // ── Fallback: youtube_explode_dart (watch page = fuller session) ────────
    //
    // Skipped for a flat UNPLAYABLE. The distinction matters: LOGIN_REQUIRED
    // means "this session isn't trusted", which the watch page can genuinely
    // fix by carrying a fuller session — that's the whole reason the fallback
    // exists. UNPLAYABLE is YouTube answering about the *video*, and every
    // client agreeing on it is a definitive answer, not a session problem.
    // Escalating anyway cost ~19s per attempt and a full 1.2MB watch-page
    // fetch for a video that was never going to play, which is exactly how a
    // single bad track in a playlist snowballed into an IP-level rate limit.
    // An age restriction is about the video in exactly the same way.
    if (lastStatus == 'UNPLAYABLE' || lastStatus == ageRestricted) {
      logD('stream',
          'fetch($videoId): $lastStatus — definitive, '
              'skipping the watch-page fallback');
      return StreamProvider(
        playable: false,
        statusMSG: lastStatus == ageRestricted
            ? _needsSignIn
            : 'This track is unavailable',
        lastStatus: lastStatus,
        visitorData: visitor,
      );
    }

    logD(
        'stream',
        'fetch($videoId): direct path exhausted (last="$lastStatus") — '
            'falling back to youtube_explode_dart');
    final last = await _fetchViaExplode(videoId, visitor, lastStatus, web);
    trace.add('Last resort: ${last.playable ? 'OK' : 'failed'}');
    if (!last.playable && lastStatus == signInRequired) {
      return StreamProvider(
        playable: false,
        statusMSG: _needsSignIn,
        lastStatus: lastStatus,
        visitorData: visitor,
      );
    }
    return last;
  }

  /// [lastStatus] values for a LOGIN_REQUIRED that is about the video, not the
  /// session: only a signed-in account could play it, and the app has none.
  static const ageRestricted = 'AGE_RESTRICTED';

  /// Mostly private videos ("Please sign in").
  static const signInRequired = 'SIGN_IN_REQUIRED';

  static const _needsSignIn =
      "This song needs a YouTube sign-in, so Gravity can't play it.";

  static StreamProvider _ok(List<Audio> formats, String? visitor) =>
      StreamProvider(
        playable: true,
        statusMSG: 'OK',
        audioFormats: formats,
        visitorData: visitor,
      );

  /// One client, one session: ask for the formats, then check they are served.
  /// Only [SocketException] escapes; every other failure is in the result.
  static Future<_Attempt> _attempt(String videoId, _YtClient client,
      String? visitor, http.Client web, List<String> trace) async {
    final source =
        identical(client, _visionOs) ? 'Main source' : 'Backup source';
    final label = 'fetch($videoId): ${client.name} ${client.version}';
    try {
      final formats = await _playerFormats(videoId, client, visitor, web);
      if (formats.isEmpty) {
        logD('stream', '$label -> OK but no direct URLs');
        trace.add('$source: no usable link');
        return const _Attempt.failed();
      }
      final refusal = await _refusal(formats, web);
      if (refusal != null) {
        logD('stream', '$label -> OK but URL not served ($refusal)');
        trace.add('$source: link refused ($refusal)');
        return const _Attempt.failed(sessionRefused: true);
      }
      logD(
          'stream',
          '$label -> OK, ${formats.length} audio formats '
              '(itags: ${formats.map((e) => e.itag).toList()})');
      trace.add('$source: OK');
      return _Attempt.ok(formats);
    } on _PlayerStatusException catch (e) {
      logD('stream', '$label -> ${e.status}');
      trace.add('$source: ${e.cause}${e.isBotCheck ? ' (bot check)' : ''}');
      return _Attempt.failed(status: e.cause, sessionRefused: e.isBotCheck);
    } on SocketException {
      rethrow;
    } catch (e) {
      logD('stream', '$label failed — ${e.runtimeType}: $e');
      trace.add('$source: ${e.runtimeType}');
      return const _Attempt.failed();
    }
  }

  /// The HTTP status when googlevideo refuses these streams, or null when it
  /// will really hand them over. Reads only the
  /// response headers. The range is open-ended on purpose: that is what the
  /// player asks for, and a blocked session still serves short ranges.
  /// Tests the largest format, since one under ~1 MB can pass when the rest
  /// would not. Anything but a clear refusal counts as served, so a slow
  /// network can't condemn a good session.
  static Future<int?> _refusal(List<Audio> formats, http.Client web) async {
    final largest = formats.reduce((a, b) => b.size > a.size ? b : a);
    try {
      final req = http.Request('GET', Uri.parse(largest.url))
        ..headers['Range'] = 'bytes=0-';
      final res = await web.send(req).timeout(const Duration(seconds: 8));
      // Drop the body: cancelling closes the connection.
      unawaited(res.stream.listen((_) {}, onError: (_) {}).cancel());
      return res.statusCode < 400 ? null : res.statusCode;
    } catch (e) {
      logD('stream', 'serve check inconclusive — ${e.runtimeType}: $e');
      return null;
    }
  }

  /// Anonymous session id. Without it YouTube answers LOGIN_REQUIRED for many
  /// tracks even when the client itself is accepted. Best-effort: a null result
  /// just means we try without one.
  static Future<String?> _fetchVisitorData(http.Client web) async {
    try {
      final res = await web.get(Uri.parse(_swJsDataUrl), headers: {
        'User-Agent': _visionOsUserAgent,
        'Content-Type': 'application/json',
      }).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) return null;
      var body = res.body;
      if (body.startsWith(")]}'")) body = body.substring(4);
      final decoded = jsonDecode(body);
      return decoded[0][2][0][0][13] as String?;
    } catch (e) {
      logD('stream', 'visitorData fetch failed — ${e.runtimeType}: $e');
      return null;
    }
  }

  /// One `/player` POST. Throws [_PlayerStatusException] when YouTube refuses
  /// the video (LOGIN_REQUIRED, UNPLAYABLE, …) so the caller tries the next
  /// client.
  static Future<List<Audio>> _playerFormats(
      String videoId, _YtClient client, String? visitorData,
      http.Client web) async {
    final res = await web
        .post(
          Uri.parse(_playerUrl),
          headers: {
            'Content-Type': 'application/json',
            'User-Agent': client.userAgent,
            'X-Youtube-Client-Name': client.id,
            'X-Youtube-Client-Version': client.version,
            'Origin': 'https://www.youtube.com',
            'Sec-Fetch-Mode': 'navigate',
            if (visitorData != null) 'X-Goog-Visitor-Id': visitorData,
          },
          body: jsonEncode({
            'context': {'client': client.context(visitorData)},
            'videoId': videoId,
          }),
        )
        .timeout(const Duration(seconds: 30));

    if (res.statusCode == 429) {
      throw const _PlayerStatusException('Rate limited');
    }
    if (res.statusCode != 200) {
      throw _PlayerStatusException('HTTP ${res.statusCode}');
    }

    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final status =
        (json['playabilityStatus'] as Map?)?['status']?.toString() ?? 'UNKNOWN';

    final streaming = json['streamingData'] as Map?;
    final adaptive = (streaming?['adaptiveFormats'] as List?) ?? const [];

    final formats = <Audio>[];
    for (final raw in adaptive) {
      if (raw is! Map) continue;
      final mime = raw['mimeType']?.toString() ?? '';
      if (!mime.startsWith('audio')) continue;
      final url = raw['url']?.toString();
      // No `url` means this format is SABR-only (server-side ABR) and cannot be
      // played from a plain URL — skip it rather than crash on it.
      if (url == null || url.isEmpty) continue;

      formats.add(Audio(
        itag: (raw['itag'] as num?)?.toInt() ?? 0,
        audioCodec: mime.contains('mp4a') ? Codec.mp4a : Codec.opus,
        bitrate: (raw['bitrate'] as num?)?.toInt() ?? 0,
        duration: int.tryParse(raw['approxDurationMs']?.toString() ?? '') ?? 0,
        loudnessDb: (raw['loudnessDb'] as num?)?.toDouble() ?? 0.0,
        url: url,
        size: int.tryParse(raw['contentLength']?.toString() ?? '') ?? 0,
      ));
    }

    // No audio-only formats: take itag 18, a small muxed MP4 whose AAC track
    // the player can use on its own. Its bitrate/size describe the video too,
    // so report the audio's ~96 kbps rather than mislead the quality picker.
    if (formats.isEmpty) {
      for (final raw in (streaming?['formats'] as List?) ?? const []) {
        if (raw is! Map || raw['itag'] != 18) continue;
        final url = raw['url']?.toString();
        if (url == null || url.isEmpty) continue;
        formats.add(Audio(
          itag: 18,
          audioCodec: Codec.mp4a,
          bitrate: 96000,
          duration: int.tryParse(raw['approxDurationMs']?.toString() ?? '') ?? 0,
          loudnessDb: 0.0,
          url: url,
          size: 0,
        ));
      }
    }

    if (formats.isEmpty && status != 'OK') {
      throw _PlayerStatusException(
          status, (json['playabilityStatus'] as Map?)?['reason']?.toString());
    }
    return formats;
  }

  /// Fallback resolver — same client preference, but routed through
  /// youtube_explode_dart so the watch page supplies a fuller session.
  static Future<StreamProvider> _fetchViaExplode(
      String videoId, String? visitor, String lastStatus,
      http.Client web) async {
    final yt = yed.YoutubeExplode();
    try {
      final manifest = await yt.videos.streamsClient.getManifest(
        videoId,
        ytClients: [_explodeVisionOs],
      );
      final formats = manifest.audioOnly
          .map((e) => Audio(
                itag: e.tag,
                audioCodec:
                    e.audioCodec.contains('mp') ? Codec.mp4a : Codec.opus,
                bitrate: e.bitrate.bitsPerSecond,
                duration: 0,
                // Not exposed by youtube_explode_dart. 0 dB means "unknown",
                // which volume_mixer treats as no attenuation.
                loudnessDb: 0.0,
                url: e.url.toString(),
                size: e.size.totalBytes,
              ))
          .toList();
      if (formats.isEmpty || await _refusal(formats, web) != null) {
        logD('stream', 'fetch($videoId): fallback URLs not served');
        return StreamProvider(
            playable: false,
            statusMSG: 'YouTube is refusing this song right now — '
                'try again in a moment',
            lastStatus: lastStatus,
            visitorData: visitor);
      }
      logD('stream', 'fetch($videoId): fallback OK — ${formats.length} formats');
      return _ok(formats, visitor);
    } catch (e, st) {
      logD('stream', 'fetch($videoId): FALLBACK FAILED — ${e.runtimeType}: $e');
      logD('stream', st.toString());
      return StreamProvider(
          playable: false,
          statusMSG: _describe(e, lastStatus),
          lastStatus: lastStatus,
          visitorData: visitor);
    } finally {
      yt.close();
    }
  }

  /// User-facing failure text. Deliberately also covers [Error] and not just
  /// [Exception]: the extraction library can throw TypeError internally when
  /// YouTube changes shape, and "Null check operator used on a null value" is
  /// not something a listener should ever be shown.
  static String _describe(Object e, String lastStatus) {
    if (e is SocketException) return 'Network error';
    if (e is yed.VideoRequiresPurchaseException) {
      return 'This track requires purchase';
    }
    if (e is yed.VideoUnplayableException) {
      return lastStatus == 'LOGIN_REQUIRED'
          ? 'YouTube is asking this device to sign in — try again shortly'
          : 'This track is unavailable';
    }
    if (e is yed.VideoUnavailableException) return 'This track is unavailable';
    if (e is yed.RequestLimitExceededException) {
      return 'Too many requests to YouTube — wait a moment and retry';
    }
    if (e is yed.YoutubeExplodeException) {
      return lastStatus.isNotEmpty
          ? 'Playback source unavailable ($lastStatus)'
          : 'Playback source unavailable';
    }
    // Includes TypeError and friends thrown inside the extraction library.
    return 'Playback source unavailable — try again';
  }

  // ── Quality ranking ───────────────────────────────────────────────────────

  /// All audio formats, deduped to one entry per (codec, kbps) tier and sorted
  /// by bitrate descending — index 0 is the best stream. At equal bitrates Opus
  /// wins (160kbps Opus is perceptually better than 128kbps AAC). YouTube often
  /// returns duplicate/DRC variants at the same bitrate; collapsing them keeps
  /// the user-facing quality list clean.
  List<Audio> get rankedFormats {
    final list = audioFormats;
    if (list == null || list.isEmpty) return const [];
    final seen = <String>{};
    final unique = <Audio>[];
    for (final a in list) {
      final key = '${a.audioCodec}_${(a.bitrate / 1000).round()}';
      if (seen.add(key)) unique.add(a);
    }
    unique.sort((a, b) {
      final cmp = b.bitrate.compareTo(a.bitrate);
      if (cmp != 0) return cmp;
      // Same bitrate: Opus > AAC
      if (a.audioCodec == Codec.opus && b.audioCodec != Codec.opus) return -1;
      if (b.audioCodec == Codec.opus && a.audioCodec != Codec.opus) return 1;
      return 0;
    });
    return unique;
  }

  /// Serialised form used for Hive caching & Isolate return value. Stores the
  /// full ranked format list so the player can offer a per-track quality picker
  /// and pick any tier on demand (not just a pre-baked low/high pair).
  Map<String, dynamic> get hmStreamingData => {
        'playable': playable,
        'statusMSG': statusMSG,
        'lastStatus': lastStatus,
        // Marks URLs that passed [_refusal]. Cache entries written by older
        // versions lack it and are re-resolved instead of trusted.
        'verified': playable,
        'formats': rankedFormats.map((a) => a.toJson()).toList(),
        if (visitorData != null) 'visitorData': visitorData,
        'trace': trace,
      };
}

/// VISIONOS for the fallback library, which takes its own client type.
const _explodeVisionOs = yed.YoutubeApiClient({
  'context': {
    'client': {
      'clientName': 'VISIONOS',
      'clientVersion': '1.02',
      'deviceMake': 'Apple',
      'deviceModel': 'RealityDevice17,1',
      'userAgent': _visionOsUserAgent,
      'osName': 'visionOS',
      'osVersion': '26.5.23O471',
      'hl': 'en',
      'timeZone': 'UTC',
      'utcOffsetMinutes': 0,
    },
  },
}, _playerUrl);

/// Outcome of one client + session try. See [StreamProvider._attempt].
class _Attempt {
  /// Playable formats, or null when the attempt failed.
  final List<Audio>? formats;

  /// playabilityStatus behind a refusal, or ''.
  final String status;

  /// The failure is about the session, so a fresh visitorData may fix it.
  final bool sessionRefused;

  const _Attempt.ok(List<Audio> this.formats)
      : status = '',
        sessionRefused = false;
  const _Attempt.failed({this.status = '', this.sessionRefused = false})
      : formats = null;
}

/// YouTube refused the video for this client (LOGIN_REQUIRED, UNPLAYABLE, …).
class _PlayerStatusException implements Exception {
  final String status;
  final String? reason;
  const _PlayerStatusException(this.status, [this.reason]);

  /// "Sign in to confirm you're not a bot": the session isn't trusted.
  /// Age-restricted and private videos are LOGIN_REQUIRED too, but that is
  /// about the video, and no new session will change it.
  bool get isBotCheck =>
      status == 'LOGIN_REQUIRED' && (reason ?? '').contains('bot');

  /// [status], with LOGIN_REQUIRED split by what it is actually about. Requests
  /// are sent with hl=en, so the wording is always English.
  String get cause {
    final why = reason ?? '';
    if (status != 'LOGIN_REQUIRED' || isBotCheck || why.isEmpty) return status;
    return RegExp(r'\bage\b').hasMatch(why)
        ? StreamProvider.ageRestricted
        : StreamProvider.signInRequired;
  }

  @override
  String toString() => 'PlayerStatus($status)';
}

// ── Audio model ────────────────────────────────────────────────────────────

class Audio {
  final int itag;
  final Codec audioCodec;
  final int bitrate;
  final int duration; // milliseconds
  final int size;
  final double loudnessDb;
  final String url;

  Audio({
    required this.itag,
    required this.audioCodec,
    required this.bitrate,
    required this.duration,
    required this.loudnessDb,
    required this.url,
    required this.size,
  });

  Map<String, dynamic> toJson() => {
        'itag': itag,
        'audioCodec': audioCodec.toString(),
        'bitrate': bitrate,
        'loudnessDb': loudnessDb,
        'url': url,
        'approxDurationMs': duration,
        'size': size,
      };

  factory Audio.fromJson(Map<String, dynamic> json) => Audio(
        itag: json['itag'],
        audioCodec: (json['audioCodec'] as String).contains('mp4a')
            ? Codec.mp4a
            : Codec.opus,
        bitrate: json['bitrate'] ?? 0,
        duration: json['approxDurationMs'] ?? 0,
        loudnessDb: (json['loudnessDb'] as num?)?.toDouble() ?? 0.0,
        url: json['url'],
        size: json['size'] ?? 0,
      );
}

enum Codec { mp4a, opus }
