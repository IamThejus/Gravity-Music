// services/loading_watchdog.dart
//
// Notices when playback has been "loading" for too long. A connection that
// hangs, rather than fails, gives no error for a minute or more; without this
// the user only sees a spinner and ends up closing the app.

import 'dart:async';

class LoadingWatchdog {
  LoadingWatchdog(
    this.onStuck, {
    this.after = const Duration(seconds: 20),
    this.settle = const Duration(seconds: 3),
  });

  /// Called each time another [after] passes without playback starting.
  final void Function() onStuck;
  final Duration after;

  /// The state drops out of "loading" for an instant between automatic
  /// retries, so only a pause that lasts this long ends the wait.
  final Duration settle;

  Timer? _stuck;
  Timer? _settled;

  void loading() {
    _settled?.cancel();
    _settled = null;
    _stuck ??= Timer.periodic(after, (_) => onStuck());
  }

  void paused() {
    if (_stuck != null) _settled ??= Timer(settle, cancel);
  }

  /// Playback started, or a different song was chosen.
  void cancel() {
    _stuck?.cancel();
    _settled?.cancel();
    _stuck = _settled = null;
  }
}
