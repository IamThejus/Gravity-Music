// services/notification_service.dart
//
// Dart side of the `com.saragama/notices` MethodChannel (Notices.kt): the
// user's notification choices, the Android 13+ permission, and what was tapped.
// Android only; every call is a safe no-op elsewhere. The closed-app check
// itself runs natively, so nothing here is needed while the app is closed.

import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:hive/hive.dart';

import 'status_service.dart';

class NotificationService {
  static const _channel = MethodChannel('com.saragama/notices');

  static const updatesKey = 'notifyUpdates';
  static const serviceKey = 'notifyService';
  static const ignoredUpdateKey = 'ignoredUpdateVersion';

  static Box get _prefs => Hive.box('AppPrefs');

  static bool get isSupported => Platform.isAndroid;

  static bool get updatesOn => _prefs.get(updatesKey) != false;
  static bool get serviceOn => _prefs.get(serviceKey) != false;

  static Future<void> setUpdates(bool on) async {
    await _prefs.put(updatesKey, on);
    await configure();
  }

  static Future<void> setService(bool on) async {
    await _prefs.put(serviceKey, on);
    await configure();
  }

  /// Accepting the launch prompt means both kinds.
  static Future<void> turnOnAll() async {
    await _prefs.put(updatesKey, true);
    await _prefs.put(serviceKey, true);
    await configure();
    await request();
  }

  /// Hand the current choices to the native check and (un)schedule it.
  static Future<void> configure() => _call('configure', {
        'updates': updatesOn,
        'service': serviceOn,
        'ignoredVersion': _prefs.get(ignoredUpdateKey) as String?,
        'statusUrls': StatusService.urls,
      });

  /// Shown in the app already, so don't notify about it as well.
  static Future<void> markSeen({String? statusId, String? updateVersion}) =>
      _call('markSeen', {'statusId': statusId, 'updateVersion': updateVersion});

  static Future<bool> isAllowed() async =>
      await _call<bool>('isAllowed') ?? false;

  /// Ask for permission. Opens the system settings page when Android will no
  /// longer show its prompt. Returns whether notifications are allowed now.
  static Future<bool> request() async =>
      await _call<bool>('requestPermission') ?? false;

  static Future<void> openSettings() => _call('openSettings');

  /// 'update' / 'status' when the app was opened from a notification.
  static Future<String?> takeLaunchAction() =>
      _call<String>('takeLaunchAction');

  /// Called with the same values when one is tapped while the app is running.
  static void onTapped(void Function(String action) handler) {
    if (!isSupported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'opened') handler(call.arguments as String);
    });
  }

  /// 'wifi', 'mobile', 'offline' or 'other'; null when unknown.
  static Future<String?> connection() => _call<String>('connection');

  static Future<T?> _call<T>(String method, [Object? args]) async {
    if (!isSupported) return null;
    try {
      return await _channel.invokeMethod<T>(method, args);
    } catch (_) {
      return null; // best effort: notifications must never break the app
    }
  }
}
