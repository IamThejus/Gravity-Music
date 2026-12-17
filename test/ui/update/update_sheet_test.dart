import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:saragama/controllers/update_controller.dart';
import 'package:saragama/models/github_release.dart';
import 'package:saragama/ui/update/update_dialog.dart';

GitHubRelease _release(String body, {String version = '3.0.2'}) =>
    GitHubRelease(
      tagName: 'v$version',
      version: version,
      body: body,
      publishedAt: DateTime(2026, 12, 18, 12),
      assets: const [
        GitHubReleaseAsset(
            name: 'gravity-music.apk',
            downloadUrl: 'https://example.com/a.apk',
            size: 64 * 1024 * 1024),
      ],
    );

void main() {
  late Directory dir;
  late UpdateController c;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('gm_update_test');
    Hive.init(dir.path);
    await Hive.openBox('AppPrefs');
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });
  setUp(() {
    c = Get.put(UpdateController());
    c.currentVersion.value = '3.0.1';
  });
  tearDown(() {
    Get.reset();
    Hive.box('AppPrefs').delete('ignoredUpdateVersion');
  });

  Future<void> pump(WidgetTester tester, GitHubRelease rel) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: Align(
            alignment: Alignment.bottomCenter,
            child: UpdateSheet(release: rel))));
  }

  testWidgets('shows version, size, date and formatted notes', (tester) async {
    await pump(tester, _release('**Songs play again**\nNo more buffering.'));
    expect(find.text('Version 3.0.2 · 64 MB · 18 Dec 2026'), findsOneWidget);
    expect(find.text('3.0.1'), findsOneWidget);
    expect(find.text('Songs play again'), findsOneWidget);
    expect(find.text('No more buffering.'), findsOneWidget);
    expect(find.text('Skip this version'), findsOneWidget);
  });

  testWidgets('an important release leads with the fix and has no skip',
      (tester) async {
    await pump(tester,
        _release('<!-- important -->\n**Songs play again**\nPlease update.'));
    expect(find.text('IMPORTANT UPDATE'), findsOneWidget);
    expect(find.text('Songs play again'), findsOneWidget);
    expect(find.text("What's new"), findsNothing);
    expect(find.text('Remind me later'), findsOneWidget);
    expect(find.text('Skip this version'), findsNothing);
  });

  testWidgets('very long notes scroll and keep the buttons on screen',
      (tester) async {
    await pump(
        tester,
        _release([
          for (var i = 0; i < 40; i++) '### Part $i\n- one\n- two'
        ].join('\n')));
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.text('Update now')).bottom, lessThan(800));
  });

  testWidgets('download progress counts up in MB', (tester) async {
    await pump(tester, _release('**Fix**\nDone.'));
    c.phase.value = UpdatePhase.downloading;
    c.progress.value = 0.5;
    await tester.pump();
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('32 of 64 MB'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
  });

  test('skipping hides the Home card, unless the release is important', () {
    final rel = _release('**Fix**');
    c.available.value = rel;
    expect(c.cardRelease, rel);
    c.ignoreVersion();
    expect(c.cardRelease, isNull);
    expect(c.isSkipped(rel), isTrue);
    expect(c.isSkipped(_release('**Fix**', version: '3.0.3')), isFalse);
    expect(c.isSkipped(_release('<!-- important -->\n**Fix**')), isFalse);
  });
}
