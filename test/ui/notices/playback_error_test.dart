import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:saragama/ui/notices/playback_error.dart';

void main() {
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const GetMaterialApp(home: Scaffold()));
  }

  testWidgets('a second error replaces the first, and Report closes it',
      (tester) async {
    await start(tester);
    showPlaybackError('First', onRetry: () {});
    await settle(tester);
    showPlaybackError('Second', onRetry: () {});
    await settle(tester);
    expect(find.text('First'), findsNothing);
    expect(find.text('Second'), findsOneWidget);

    await tester.tap(find.text('Report'));
    await settle(tester);
    expect(find.byType(PlaybackErrorCard), findsNothing,
        reason: 'it used to stay on top of the feedback sheet');
    expect(find.text('Send feedback'), findsOneWidget);
  });

  testWidgets('Try again closes it; offline offers no Report', (tester) async {
    await start(tester);
    var retries = 0;
    showPlaybackError('Network error', onRetry: () => retries++);
    await settle(tester);
    expect(find.text('Check your internet connection.'), findsOneWidget);
    expect(find.text('Report'), findsNothing);
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(retries, 1);
    expect(find.byType(PlaybackErrorCard), findsNothing);
  });

  testWidgets('a song that can never play offers no Try again', (tester) async {
    await start(tester);
    showPlaybackError('It needs a sign-in',
        title: "This song can't be played", onRetry: null);
    await settle(tester);
    expect(find.text("This song can't be played"), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    expect(find.text('Report'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
    await settle(tester);
  });

  testWidgets('it leaves by itself, and the next one still works',
      (tester) async {
    await start(tester);
    showPlaybackError('First', onRetry: () {});
    await tester.pump(const Duration(seconds: 9));
    await settle(tester);
    expect(find.byType(PlaybackErrorCard), findsNothing);
    showPlaybackError('Second', onRetry: () {});
    await settle(tester);
    expect(find.text('Second'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
    await settle(tester);
  });
}
