import 'package:argus/ui/launch_splash_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows animated splash for 3 seconds then dismisses',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: LaunchSplashOverlay(
          duration: Duration(seconds: 3),
          child: Scaffold(body: Center(child: Text('HOME'))),
        ),
      ),
    );

    expect(find.byKey(const Key('launchSplashOverlay')), findsOneWidget);
    expect(find.text('ORIENTEERING SAFETY'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('launchSplashOverlay')), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('launchSplashOverlay')), findsNothing);
    expect(find.text('HOME'), findsOneWidget);
  });

  testWidgets('tap dismisses splash immediately', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: LaunchSplashOverlay(
          duration: Duration(seconds: 3),
          child: Scaffold(body: Center(child: Text('HOME'))),
        ),
      ),
    );

    expect(find.byKey(const Key('launchSplashOverlay')), findsOneWidget);
    await tester.tap(find.byKey(const Key('launchSplashOverlay')));
    await tester.pump();
    expect(find.byKey(const Key('launchSplashOverlay')), findsNothing);
    expect(find.text('HOME'), findsOneWidget);
  });

  testWidgets('skips splash when duration is zero', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: LaunchSplashOverlay(
          duration: Duration.zero,
          child: Scaffold(body: Center(child: Text('HOME'))),
        ),
      ),
    );

    expect(find.byKey(const Key('launchSplashOverlay')), findsNothing);
    expect(find.text('HOME'), findsOneWidget);
  });
}
