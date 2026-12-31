// ignore_for_file: prefer_const_constructors

import 'package:argus/theme/app_theme.dart';
import 'package:argus/ui/compass_navigation_card.dart';
import 'package:argus/platform/location_service.dart' show LocationFix;
import 'package:argus/platform/permission_coordinator.dart';
import 'package:argus/state_machine/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';

import '../support/test_doubles.dart';

void main() {
  setUpAll(() async {
    final regular = FontLoader('BIZ UDPGothic')
      ..addFont(rootBundle.load('assets/fonts/BIZUDPGothic-Regular.ttf'));
    final bold = FontLoader('BIZ UDPGothic')
      ..addFont(rootBundle.load('assets/fonts/BIZUDPGothic-Bold.ttf'));
    await Future.wait([regular.load(), bold.load()]);
  });

  test('calculates direction relative to the device heading', () {
    expect(
      relativeBearingDegrees(targetBearingDeg: 90, deviceHeadingDeg: 0),
      90,
    );
    expect(
      relativeBearingDegrees(targetBearingDeg: 10, deviceHeadingDeg: 350),
      20,
    );
    expect(
      relativeBearingDegrees(targetBearingDeg: 0, deviceHeadingDeg: 90),
      270,
    );
  });

  testWidgets('cardinal labels follow the device heading', (tester) async {
    Future<void> showHeading(double heading) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: CompassNavigationCard(
            targetBearingDeg: 90,
            deviceHeadingDeg: heading,
            distanceToBoundaryM: 72,
            compassAvailable: true,
          ),
        ),
      ));
    }

    await showHeading(0);
    expect(tester.getCenter(find.text('北')).dy,
        lessThan(tester.getCenter(find.text('東')).dy));

    await showHeading(90);
    expect(tester.getCenter(find.text('北')).dx,
        lessThan(tester.getCenter(find.text('東')).dx));
    expect(tester.getCenter(find.text('東')).dy,
        lessThan(tester.getCenter(find.text('北')).dy));

    await showHeading(359);
    final beforeNorth = tester.getCenter(find.text('北'));
    await showHeading(1);
    expect(
        (tester.getCenter(find.text('北')) - beforeNorth).distance, lessThan(5));
  });

  testWidgets(
      'status pointer and Japanese labels rotate together under fixed range',
      (tester) async {
    Future<void> showHeading(double heading) async {
      await tester.pumpWidget(MaterialApp(
          home: Center(
              child: SizedBox(
        width: 292,
        height: 292,
        child: CompassStatusOverlay(
            targetBearingDeg: 0,
            deviceHeadingDeg: heading,
            compassAvailable: true),
      ))));
    }

    await showHeading(0);
    final rangeBefore =
        tester.getRect(find.byKey(const Key('compassForwardRange')));
    final northBefore = tester.getCenter(find.text('北'));
    final pointerBefore =
        tester.getCenter(find.byKey(const Key('compassStatusPointer')));
    expect(pointerBefore.dx, closeTo(northBefore.dx, 0.01));
    expect(pointerBefore.dy, greaterThan(northBefore.dy));
    await showHeading(90);
    final northAfter = tester.getCenter(find.text('北'));
    final pointerAfter =
        tester.getCenter(find.byKey(const Key('compassStatusPointer')));
    expect(pointerAfter.dy, closeTo(northAfter.dy, 0.01));
    expect(pointerAfter.dx, greaterThan(northAfter.dx));
    expect(
        tester.getRect(find.text('北')).right,
        lessThan(tester
            .getRect(find.byKey(const Key('compassStatusPointer')))
            .left));
    expect(tester.getRect(find.byKey(const Key('compassForwardRange'))),
        rangeBefore);
    expect(find.text('N'), findsNothing);
    expect(find.text('東'), findsOneWidget);
    expect(find.text('南'), findsOneWidget);
    expect(find.text('西'), findsOneWidget);
  });

  testWidgets('renders an active compass direction', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: CompassNavigationCard(
            targetBearingDeg: 90,
            deviceHeadingDeg: 0,
            distanceToBoundaryM: 72,
            compassAvailable: true,
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('compassTargetArrow')), findsOneWidget);
    expect(find.text('72 m'), findsOneWidget);
    expect(find.text('端末を右へあと 90° 回してください'), findsOneWidget);
  });

  testWidgets('tells the user to move forward within 30 degrees',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: CompassNavigationCard(
            targetBearingDeg: 30,
            deviceHeadingDeg: 0,
            distanceToBoundaryM: 100,
            compassAvailable: true,
          ),
        ),
      ),
    );

    expect(find.text('そのまま画面上方向へ進んでください'), findsOneWidget);
    expect(find.text('進行方向の範囲内（±30°）です'), findsOneWidget);
  });

  testWidgets('tells the user to turn left for a left-side target',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: CompassNavigationCard(
            targetBearingDeg: 270,
            deviceHeadingDeg: 0,
            distanceToBoundaryM: 100,
            compassAvailable: true,
          ),
        ),
      ),
    );

    expect(find.text('端末を左へあと 90° 回してください'), findsOneWidget);
  });

  testWidgets('formats a long boundary distance in kilometers', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: CompassNavigationCard(
            targetBearingDeg: 0,
            deviceHeadingDeg: 0,
            distanceToBoundaryM: 1234,
            compassAvailable: true,
          ),
        ),
      ),
    );

    expect(find.text('1.23 km'), findsOneWidget);
  });

  testWidgets('explains when a compass reading is unavailable', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: CompassNavigationCard(
            targetBearingDeg: 90,
            deviceHeadingDeg: null,
            distanceToBoundaryM: 72,
            compassAvailable: false,
          ),
        ),
      ),
    );

    expect(find.text('端末コンパスを取得中です'), findsOneWidget);
  });

  test('uses simulated location and compass readings for navigation', () async {
    final compass = FakeCompassService();
    final controller = buildTestController(
      hasGeoJson: true,
      compassService: compass,
      permissionCoordinator: _GrantedPermissionCoordinator(),
    );
    final location = controller.locationService as FakeLocationService;

    await controller.startMonitoring();
    // Compass stays idle during normal waitStart/inner monitoring.
    final timestamp = DateTime.now();
    location.add(
      LocationFix(
        latitude: 0.5,
        longitude: 0.5,
        timestamp: timestamp,
        accuracyMeters: 4,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.snapshot.status, LocationStateStatus.inner);
    expect(controller.compassAvailable, isFalse);

    location.add(
      LocationFix(
        latitude: 2,
        longitude: 2,
        timestamp: timestamp.add(const Duration(seconds: 1)),
        accuracyMeters: 4,
      ),
    );
    location.add(
      LocationFix(
        latitude: 2,
        longitude: 2,
        timestamp: timestamp.add(const Duration(seconds: 3)),
        accuracyMeters: 4,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.snapshot.status, LocationStateStatus.outer);

    var controllerNotifications = 0;
    controller.addListener(() => controllerNotifications += 1);
    compass.add(450);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(controller.compassHeadingDeg, 90);
    expect(controller.compassAvailable, isTrue);
    expect(controllerNotifications, 0);
    expect(controller.snapshot.bearingToBoundaryDeg, isNotNull);

    // Recovering to inner stops the on-demand compass subscription.
    location.add(
      LocationFix(
        latitude: 0.5,
        longitude: 0.5,
        timestamp: timestamp.add(const Duration(seconds: 5)),
        accuracyMeters: 4,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.snapshot.status, LocationStateStatus.inner);
    expect(controller.compassAvailable, isFalse);
    expect(controller.compassHeadingDeg, isNull);

    controller.dispose();
    await compass.dispose();
  });

  test('clears the navigation heading when the compass reports an error',
      () async {
    final compass = FakeCompassService();
    final controller = buildTestController(
      hasGeoJson: true,
      compassService: compass,
    );

    controller.setDeveloperMode(true);
    compass.add(90);
    await Future<void>.delayed(Duration.zero);
    compass.addError(StateError('sensor unavailable'));
    await Future<void>.delayed(Duration.zero);

    expect(controller.compassHeadingDeg, isNull);
    expect(controller.compassAvailable, isFalse);

    controller.dispose();
    await compass.dispose();
  });
}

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
