import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:saragama/services/activity_log.dart';
import 'package:saragama/services/cloud/feedback_service.dart';
import 'package:saragama/ui/app_theme.dart';
import 'package:saragama/ui/settings/feedback_dialog.dart';
import 'package:saragama/ui/widgets/app_sheet.dart';

const _keyboard = EdgeInsets.only(bottom: 340); // logical px

void main() {
  Future<void> pumpWith(WidgetTester tester,
      {EdgeInsets viewInsets = EdgeInsets.zero,
      Widget sheet = const FeedbackSheet(),
      double textScale = 1}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.view.viewInsets = FakeViewPadding(bottom: viewInsets.bottom * 3);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    // Through showAppSheet, as the app does: GetX adds layout of its own.
    await tester.pumpWidget(const GetMaterialApp(home: Scaffold()));
    showAppSheet(sheet);
    await tester.pumpAndSettle();
  }

  bool logsOn(WidgetTester tester) =>
      tester.widget<AppToggle>(find.byType(AppToggle)).value;

  // Regression: "the feedback form shortens when the keyboard is engaged, I
  // need to scroll the form to click Send."
  for (final scale in [1.0, 1.3]) {
    testWidgets('Send and Cancel stay above the keyboard (text $scale×)',
        (tester) async {
      await pumpWith(tester, viewInsets: _keyboard, textScale: scale);
      for (final f in [
        find.widgetWithText(FilledButton, 'Send'),
        find.widgetWithText(TextButton, 'Cancel'),
      ]) {
        final r = tester.getRect(f);
        expect(r.top, greaterThanOrEqualTo(0));
        expect(r.bottom, lessThanOrEqualTo(800 - _keyboard.bottom));
      }
      // Right on top of the keyboard, not floating above it.
      expect(tester.getRect(find.byType(AppSheet)).bottom,
          800 - _keyboard.bottom);
    });
  }

  testWidgets('only the fields scroll', (tester) async {
    await pumpWith(tester, viewInsets: _keyboard);
    final header = tester.getRect(find.text('Send feedback'));
    final scroll = tester.getRect(find.byType(SingleChildScrollView));
    final send = tester.getRect(find.widgetWithText(FilledButton, 'Send'));
    expect(header.bottom, lessThanOrEqualTo(scroll.top));
    expect(scroll.bottom, lessThanOrEqualTo(send.top));
    expect(scroll.height, greaterThan(80), reason: 'still room to type');
  });

  testWidgets('offers every category, none required', (tester) async {
    await pumpWith(tester);
    for (final c in FeedbackCategory.values) {
      expect(find.text(c.label), findsOneWidget);
    }
    expect(find.text('What would you like to tell us?'), findsOneWidget);
  });

  testWidgets('activity is on for every category, and stays off once off',
      (tester) async {
    await pumpWith(tester);
    for (final c in FeedbackCategory.values) {
      await tester.tap(find.text(c.label));
      await tester.pumpAndSettle();
      expect(logsOn(tester), isTrue, reason: c.label);
    }

    await tester.tap(find.byType(AppToggle));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bug'));
    await tester.pumpAndSettle();
    expect(logsOn(tester), isFalse, reason: 'switched off by hand stays off');
  });

  testWidgets('Report opens it filled in', (tester) async {
    await pumpWith(tester,
        sheet: const FeedbackSheet(
            category: FeedbackCategory.bug, message: "A song won't play"));
    expect(find.text("A song won't play"), findsOneWidget);
    expect(logsOn(tester), isTrue);
  });

  testWidgets('"What will be sent" lists every step', (tester) async {
    ActivityLog.clear();
    ActivityLog.add('Opened Search', at: DateTime(2026, 1, 1, 9, 5, 7));
    ActivityLog.add('Searched', at: DateTime(2026, 1, 1, 9, 5, 9));
    await pumpWith(tester, sheet: ActivitySheet(logs: ActivityLog.export()));
    expect(find.text('09:05:07'), findsOneWidget);
    expect(find.text('Opened Search'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Opened Search')).dy,
        lessThan(tester.getTopLeft(find.text('Searched')).dy));
  });
}
