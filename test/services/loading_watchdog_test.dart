import 'package:flutter_test/flutter_test.dart';
import 'package:saragama/services/loading_watchdog.dart';

// testWidgets only for its fake clock.
void main() {
  late int alerts;
  late LoadingWatchdog dog;
  setUp(() {
    alerts = 0;
    dog = LoadingWatchdog(() => alerts++);
  });
  Future<void> wait(WidgetTester t, int seconds) =>
      t.pump(Duration(seconds: seconds));

  testWidgets('speaks up after 20 seconds, and again while it lasts',
      (t) async {
    dog.loading();
    await wait(t, 19);
    expect(alerts, 0);
    await wait(t, 1);
    expect(alerts, 1);
    await wait(t, 20);
    expect(alerts, 2);
    dog.cancel();
  });

  testWidgets('a retry in between does not restart the clock', (t) async {
    dog.loading();
    await wait(t, 15);
    dog.paused();
    await wait(t, 1);
    dog.loading();
    await wait(t, 4);
    expect(alerts, 1);
    dog.cancel();
  });

  testWidgets('silent once it plays, or stays paused', (t) async {
    dog.loading();
    await wait(t, 5);
    dog.cancel();
    await wait(t, 60);
    dog.loading();
    dog.paused();
    await wait(t, 60);
    expect(alerts, 0);
  });
}
