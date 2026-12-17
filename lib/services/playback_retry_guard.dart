// playback_retry_guard.dart
//
// Caps how often a failing track is re-fetched and replayed.
//
// The handler recovers from a player error by resolving a fresh URL and
// starting the track again. That is right for a one-off (an expired URL), but
// with no limit a track that keeps failing loops forever: the user sees
// endless buffering with no explanation, and every lap hits YouTube again.

class PlaybackRetryGuard {
  PlaybackRetryGuard({
    this.maxRetries = 2,
    this.window = const Duration(seconds: 60),
  });

  /// Automatic retries allowed before giving up on a track.
  final int maxRetries;

  /// Failures further apart than this are unrelated (say, two network drops
  /// in one long episode), so the count starts over.
  final Duration window;

  String? _trackId;
  DateTime? _lastFailure;
  int _failures = 0;

  /// Record a playback failure of [trackId]. True means retry; false means
  /// stop and tell the user. Giving up clears the count, so a manual replay
  /// gets its full set of retries again.
  bool shouldRetry(String trackId, {DateTime? now}) {
    final at = now ?? DateTime.now();
    final last = _lastFailure;
    if (trackId != _trackId || last == null || at.difference(last) > window) {
      _failures = 0;
    }
    _trackId = trackId;
    _lastFailure = at;
    _failures++;
    if (_failures <= maxRetries) return true;
    _trackId = null;
    _lastFailure = null;
    _failures = 0;
    return false;
  }
}
