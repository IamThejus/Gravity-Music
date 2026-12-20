// controllers/status_controller.dart
//
// The maintainer's service message, as shown on Home (StatusCard). Checked
// when the app opens and when it returns to the foreground, at most every
// [_interval]: the website tells clients to reuse a copy for that long anyway.

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';

import '../models/status_message.dart';
import '../services/activity_log.dart';
import '../services/notification_service.dart';
import '../services/status_service.dart';
import '../services/update_service.dart';
import '../ui/notices/notification_prompt.dart';
import '../ui/shell/root_shell.dart';
import 'update_controller.dart';

class StatusController extends GetxController with WidgetsBindingObserver {
  static StatusController get to => Get.find();

  static const _interval = Duration(minutes: 10);
  static const _dismissedKey = 'dismissedStatusId';

  /// The message to show, already filtered by date, version and dismissal.
  final message = Rxn<StatusMessage>();

  DateTime? _lastCheck;
  DateTime? _startedAt;

  @override
  void onInit() {
    super.onInit();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    super.onClose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _logOpened('Returned to the app');
      check();
      UpdateController.to.checkQuietly();
      _askOnReturn();
    } else if (state == AppLifecycleState.paused) {
      ActivityLog.add('Left the app');
      ActivityLog.save();
    }
  }

  static Future<void> _logOpened(String what) async {
    final net = await NotificationService.connection();
    ActivityLog.add(net == null ? what : '$what ($net)');
  }

  /// Android keeps a music app's process alive for days, so waiting for a
  /// fresh launch could mean never asking. The minute skips the return from
  /// the battery question's system dialog on the very first launch.
  void _askOnReturn() {
    final started = _startedAt;
    if (started == null ||
        DateTime.now().difference(started) < const Duration(minutes: 1)) {
      return;
    }
    maybeAskForNotifications(delay: const Duration(seconds: 2));
  }

  /// First check after launch.
  void start() {
    _startedAt = DateTime.now();
    _logOpened('App opened');
    check();
  }

  Future<void> check() async {
    final last = _lastCheck;
    if (last != null && DateTime.now().difference(last) < _interval) return;
    _lastCheck = DateTime.now();
    final StatusMessage? found;
    try {
      found = await StatusService.fetch();
    } catch (_) {
      _lastCheck = null; // offline: try again next time, keep what we have
      return;
    }
    final version = await UpdateService.currentVersion();
    final show = found != null &&
        found.isActive(now: DateTime.now(), appVersion: version) &&
        Hive.box('AppPrefs').get(_dismissedKey) != found.id;
    message.value = show ? found : null;
    if (show) NotificationService.markSeen(statusId: found.id);
  }

  /// The message's notification was tapped while the app was open: show the
  /// card now, wherever the user was and however recent the last check is.
  Future<void> openFromNotification() {
    Get.key.currentState?.popUntil((route) => route.isFirst);
    ShellNav.goToTab?.call(0);
    _lastCheck = null;
    return check();
  }

  /// Hidden until a message with a new id is published.
  void dismiss() {
    final id = message.value?.id;
    if (id != null) Hive.box('AppPrefs').put(_dismissedKey, id);
    message.value = null;
  }
}
