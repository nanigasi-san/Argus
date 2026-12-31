import 'package:argus/main.dart';
import 'package:argus/platform/permission_coordinator.dart';
import 'package:argus/ui/garmin_transfer_page.dart';
import 'package:argus/ui/home_page.dart';
import 'package:argus/ui/usage_mode_selection_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';

import '../support/test_doubles.dart';

class _GrantedPermissionCoordinator extends PermissionCoordinator {
  @override
  Future<MonitoringPermissionState> refreshMonitoringPermissionState() async {
    return const MonitoringPermissionState(
      notificationStatus: PermissionStatus.granted,
      locationWhenInUseStatus: PermissionStatus.granted,
      locationAlwaysStatus: PermissionStatus.granted,
      locationServicesEnabled: true,
    );
  }
}

void main() {
  testWidgets('older iOS shows a nonblocking alarm warning', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: UsageModeSelectionPage(recommendIOS26: true),
    ));
    expect(find.textContaining('iOS 26以上'), findsOneWidget);
    expect(find.byKey(const Key('usageModeNextButton')), findsOneWidget);
  });

  testWidgets('reactively shows iOS 26 warning after controller initialize',
      (tester) async {
    final controller = buildTestController(
      isIOS: true,
      permissionCoordinator: _GrantedPermissionCoordinator(),
      snoozeReminderClient: RecordingSnoozeReminderClient(
        alarmKitSupported: false,
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(ArgusApp(controller: controller));
    await tester.pumpAndSettle();
    expect(find.textContaining('iOS 26以上'), findsNothing);

    await controller.initialize();
    await tester.pumpAndSettle();
    expect(find.textContaining('iOS 26以上'), findsOneWidget);
  });

  testWidgets('phone mode is selected by default and opens the existing home',
      (tester) async {
    await tester.pumpWidget(ArgusApp(controller: buildTestController()));
    await tester.pumpAndSettle();

    expect(find.byType(UsageModeSelectionPage), findsOneWidget);
    expect(
        find.descendant(
          of: find.byKey(const Key('phoneModeChoice')),
          matching: find.byIcon(Icons.radio_button_checked),
        ),
        findsOneWidget);
    expect(find.byType(HomePage), findsNothing);

    await tester.tap(find.byKey(const Key('usageModeNextButton')));
    await tester.pumpAndSettle();

    expect(find.byType(HomePage), findsOneWidget);
    expect(find.text('WAIT GEOJSON'), findsOneWidget);
  });

  testWidgets('Garmin mode opens the existing transfer page', (tester) async {
    await tester.pumpWidget(ArgusApp(controller: buildTestController()));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('garminModeChoice')));
    await tester.pumpAndSettle();
    expect(
        find.descendant(
          of: find.byKey(const Key('garminModeChoice')),
          matching: find.byIcon(Icons.radio_button_checked),
        ),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('usageModeNextButton')));
    await tester.pumpAndSettle();

    expect(find.byType(GarminTransferPage), findsOneWidget);
    expect(find.text('GARMINに送る'), findsOneWidget);
    expect(find.byType(HomePage), findsNothing);
  });

  testWidgets('mode choice remains usable on a small phone', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(ArgusApp(controller: buildTestController()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.byKey(const Key('garminModeChoice')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('garminModeChoice')));
    await tester.ensureVisible(find.byKey(const Key('usageModeNextButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('usageModeNextButton')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(GarminTransferPage), findsOneWidget);
  });
}
