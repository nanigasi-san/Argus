import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:argus/app_controller.dart';
import 'package:argus/io/config.dart';
import 'package:argus/geo/geo_model.dart';
import 'package:argus/io/log_entry.dart';
import 'package:argus/platform/location_service.dart' show LocationFix;
import 'package:argus/platform/notifier.dart';
import 'package:argus/platform/permission_coordinator.dart';
import 'package:argus/state_machine/state.dart';
import 'package:argus/state_machine/state_machine.dart';
import 'package:argus/ui/home_page.dart';
import 'package:argus/ui/compass_navigation_card.dart';
import 'package:permission_handler/permission_handler.dart';

import '../support/notifier_fakes.dart';
import '../support/platform_mocks.dart';
import '../support/test_doubles.dart';

Future<void> _pumpHome(
  WidgetTester tester,
  AppController controller, {
  TargetPlatform platform = TargetPlatform.android,
}) async {
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: controller,
      child: MaterialApp(
        theme: ThemeData(platform: platform),
        home: const HomePage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapWaitStart(WidgetTester tester) async {
  final statusTapTarget = find.ancestor(
    of: find.text('スタート待機'),
    matching: find.byType(InkWell),
  );
  await tester.tap(statusTapTarget.first);
}

void main() {
  tearDown(() async {
    await clearUrlLauncherMock();
  });

  testWidgets('hides navigation details when not developer and not outer',
      (tester) async {
    final controller = buildTestController(
      hasGeoJson: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.inner,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
    );

    await _pumpHome(tester, controller);

    expect(find.textContaining('境界までの距離'), findsNothing);
  });

  testWidgets('shows navigation details in developer mode', (tester) async {
    final controller = buildTestController(
      hasGeoJson: true,
      developerMode: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.inner,
        timestamp: DateTime.utc(2024, 1, 1),
        distanceToBoundaryM: 12.3,
        bearingToBoundaryDeg: 45,
        geoJsonLoaded: true,
      ),
    );

    await _pumpHome(tester, controller);

    expect(find.textContaining('境界までの距離'), findsWidgets);
    expect(find.textContaining('方角'), findsWidgets);
  });

  testWidgets('shows navigation details when state is OUTER', (tester) async {
    final controller = buildTestController(
      hasGeoJson: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.outer,
        timestamp: DateTime.utc(2024, 1, 1),
        distanceToBoundaryM: 5,
        bearingToBoundaryDeg: 180,
        geoJsonLoaded: true,
      ),
    );

    await _pumpHome(tester, controller);

    expect(find.textContaining('境界までの距離'), findsOneWidget);
    expect(find.byType(CompassStatusOverlay), findsOneWidget);
    expect(find.byType(CompassNavigationCard), findsNothing);
  });

  testWidgets('outer status and both buttons fit without scrolling',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = buildTestController(
      hasGeoJson: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.outer,
        timestamp: DateTime.utc(2024, 1, 1),
        distanceToBoundaryM: 457,
        bearingToBoundaryDeg: 180,
        geoJsonLoaded: true,
      ),
    );
    await _pumpHome(tester, controller);
    expect(find.byType(CompassNavigationCard), findsNothing);
    expect(find.text('境界までの距離: 457 m'), findsOneWidget);
    for (final label in ['長押しでレース終了', '1分間音を停止する']) {
      final bounds = tester.getRect(find.text(label));
      expect(bounds.top, greaterThan(0));
      expect(bounds.bottom, lessThan(844));
    }
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('uses large short guidance and highlights forward alignment',
      (tester) async {
    final compass = FakeCompassService();
    final controller = buildTestController(
      hasGeoJson: true,
      compassService: compass,
      snapshot: StateSnapshot(
        status: LocationStateStatus.outer,
        timestamp: DateTime.utc(2024, 1, 1),
        distanceToBoundaryM: 457,
        bearingToBoundaryDeg: 45,
        geoJsonLoaded: true,
      ),
    );
    controller.setDeveloperMode(true);
    await _pumpHome(tester, controller);
    compass.add(0);
    await tester.pumpAndSettle();
    expect(find.text('45度右を向いてください'), findsOneWidget);
    expect(tester.getCenter(find.byKey(const Key('compassStatusPointer'))).dx,
        greaterThan(tester.getCenter(find.byType(CompassStatusOverlay)).dx));
    compass.add(90);
    await tester.pumpAndSettle();
    expect(find.text('45度左を向いてください'), findsOneWidget);
    expect(tester.getCenter(find.byKey(const Key('compassStatusPointer'))).dx,
        lessThan(tester.getCenter(find.byType(CompassStatusOverlay)).dx));
    compass.add(15);
    await tester.pumpAndSettle();
    final forward = tester.widget<Text>(find.text('前へ'));
    expect(forward.style!.fontSize, 28);
    expect(forward.style!.color, Colors.white);
    final distance = tester.widget<Text>(find.text('境界までの距離: 457 m'));
    expect(distance.style!.color, Colors.black);
    controller.dispose();
    await compass.dispose();
  });

  testWidgets('shows snooze button only while OUTER', (tester) async {
    final outerController = buildTestController(
      hasGeoJson: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.outer,
        timestamp: DateTime.utc(2024, 1, 1),
        distanceToBoundaryM: 5,
        bearingToBoundaryDeg: 180,
        geoJsonLoaded: true,
      ),
    );

    await _pumpHome(tester, outerController);
    final ring = find.byKey(const Key('finish-race-ring'));
    final outerSize = tester.getSize(ring);
    expect(find.text('1分間音を停止する'), findsOneWidget);

    final innerController = buildTestController(
      hasGeoJson: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.inner,
        timestamp: DateTime.utc(2024, 1, 1),
        distanceToBoundaryM: 5,
        bearingToBoundaryDeg: 180,
        geoJsonLoaded: true,
      ),
    );

    await _pumpHome(tester, innerController);
    expect(tester.getSize(ring), outerSize);
    expect(find.text('1分間音を停止する'), findsNothing);
  });

  testWidgets('snooze button disables while keeping navigation visible',
      (tester) async {
    final controller = buildTestController(
      hasGeoJson: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.outer,
        timestamp: DateTime.utc(2024, 1, 1),
        distanceToBoundaryM: 5,
        bearingToBoundaryDeg: 180,
        geoJsonLoaded: true,
      ),
    );

    await _pumpHome(tester, controller);

    await tester.ensureVisible(find.text('1分間音を停止する'));
    await tester.tap(find.text('1分間音を停止する'));
    await tester.pump();

    expect(find.text('1分間ミュート中'), findsOneWidget);
    expect(find.textContaining('境界までの距離'), findsOneWidget);
    expect(find.byType(CompassStatusOverlay), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is FilledButton && widget.onPressed == null,
      ),
      findsOneWidget,
    );

    controller.dispose();
  });

  testWidgets('shows file name row above circle after loading via picker',
      (tester) async {
    final controller = buildTestController(hasGeoJson: false);
    await _pumpHome(tester, controller);

    // 初期は未ロードでファイル名は '-' 表示
    expect(find.textContaining('ファイル名:'), findsOneWidget);
    expect(find.textContaining('ファイル名: -'), findsOneWidget);

    // 画像のFakeFileManagerは test_square.geojson を返す
    await controller.reloadGeoJsonFromPicker();
    await tester.pumpAndSettle();

    // ファイル名行が更新され、Chipは使わない
    expect(find.textContaining('ファイル名:'), findsOneWidget);
    expect(find.textContaining('ファイル名: -'), findsNothing);
    expect(find.byType(Chip), findsNothing);
  });

  testWidgets(
      'bottom actions show file loader and QR camera buttons (no Start button)',
      (tester) async {
    final controller = buildTestController(
      hasGeoJson: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.waitStart,
        timestamp: DateTime.fromMillisecondsSinceEpoch(0),
        geoJsonLoaded: true,
      ),
    );

    await _pumpHome(tester, controller);

    expect(find.text('ファイルを\n読み込む'), findsOneWidget);
    expect(find.text('QRコードを\n読み込む'), findsOneWidget);
    expect(find.text('Created by Kaito YAMADA'), findsOneWidget);
    expect(find.text('Special thanks for K.M, R.M'), findsOneWidget);
    expect(find.text('公式サイト'), findsOneWidget);
    expect(find.text('お問い合わせ(メール)'), findsOneWidget);
    expect(find.textContaining('https://argus-lp.vercel.app/'), findsNothing);
    expect(find.textContaining('yamada.orien@gmail.com'), findsNothing);
    expect(find.text('Start monitoring'), findsNothing);
    expect(find.text('長押しでレース終了'), findsNothing);
  });

  testWidgets('bottom actions show file loaders while waiting for GeoJSON',
      (tester) async {
    final controller = buildTestController(
      hasGeoJson: false,
      snapshot: StateSnapshot(
        status: LocationStateStatus.waitGeoJson,
        timestamp: DateTime.fromMillisecondsSinceEpoch(0),
      ),
    );

    await _pumpHome(tester, controller);

    expect(find.text('ファイルを\n読み込む'), findsOneWidget);
    expect(find.text('QRコードを\n読み込む'), findsOneWidget);
    expect(find.text('長押しでレース終了'), findsNothing);
  });

  testWidgets('bottom actions show only finish button while monitoring',
      (tester) async {
    final controller = buildTestController(
      hasGeoJson: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.inner,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
    );

    await _pumpHome(tester, controller);

    expect(find.text('ファイルを\n読み込む'), findsNothing);
    expect(find.text('QRコードを\n読み込む'), findsNothing);
    expect(find.text('長押しでレース終了'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const Key('finish-race-button'))).dy,
      greaterThan(tester.getTopLeft(find.text('内側')).dy),
    );
  });

  testWidgets('finish button requires a full 5 second hold', (tester) async {
    final controller = buildTestController(
      hasGeoJson: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.inner,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
    );
    final locationService = controller.locationService as FakeLocationService;

    await _pumpHome(tester, controller);
    await tester.ensureVisible(find.text('長押しでレース終了'));
    final finishButton = find.byKey(const Key('finish-race-button'));

    final shortPress = await tester.startGesture(
      tester.getCenter(finishButton),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.byKey(const Key('finish-race-ring')), findsOneWidget);
    await shortPress.up();
    await tester.pumpAndSettle();

    expect(locationService.hasStopped, isFalse);
    expect(find.text('長押しでレース終了'), findsOneWidget);

    final fullHold = await tester.startGesture(
      tester.getCenter(finishButton),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await fullHold.up();
    await tester.pumpAndSettle();

    expect(locationService.hasStopped, isTrue);
    expect(find.text('スタート待機'), findsOneWidget);
    expect(find.text('ファイルを\n読み込む'), findsOneWidget);
    expect(find.text('QRコードを\n読み込む'), findsOneWidget);
  });

  for (final developer in [false, true]) {
    for (final reduced in [false, true]) {
      testWidgets(
          'finish stops live fixes after a full hold '
          '(developer=$developer, reduced motion=$reduced)', (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduced);
        addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
        final compass = FakeCompassService();
        final controller = buildTestController(
          hasGeoJson: true,
          developerMode: developer,
          compassService: compass,
          permissionCoordinator: _GrantedPermissionCoordinator(),
        );
        addTearDown(compass.dispose);
        addTearDown(controller.dispose);
        final location = controller.locationService as FakeLocationService;
        Future<void> fix(int second, double longitude) async {
          location.add(LocationFix(
            latitude: 0.5,
            longitude: longitude,
            accuracyMeters: 11.2,
            timestamp: DateTime.utc(2026, 1, 1, 0, 0, second),
            monitoringElapsed: Duration(seconds: second),
          ));
          compass.add(260 + second.toDouble());
          await tester.pump();
        }

        await _pumpHome(tester, controller);
        await _tapWaitStart(tester);
        await tester.pumpAndSettle();
        await fix(0, 0.0004);
        await tester.pumpAndSettle();
        expect(controller.isMonitoring, isTrue);
        expect(controller.snapshot.status, LocationStateStatus.inner);
        final button = find.byKey(const Key('finish-race-button'));
        final center = tester.getCenter(button);
        final fill = find.byKey(const Key('finish-race-ring'));
        double progress() =>
            1 - tester.widget<CircularProgressIndicator>(fill).value!;
        for (var i = 0; i < 2; i++) {
          final early = await tester.startGesture(center);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 900));
          expect(progress(), greaterThan(0));
          await early.up();
          await tester.pumpAndSettle();
          expect(progress(), 0);
          expect(controller.isMonitoring, isTrue);
        }

        final interrupted = await tester.startGesture(center);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 4900));
        await interrupted.cancel();
        await tester.pump();
        await tester.pumpAndSettle();
        await fix(1, 0.0006);
        expect(controller.isMonitoring, isTrue);
        expect(controller.snapshot.distanceToBoundaryM, closeTo(66.7, 1));

        final hold = await tester.startGesture(center);
        await tester.pump();
        for (var second = 2; second <= 5; second++) {
          await tester.pump(const Duration(seconds: 1));
          await fix(second, 0.0004 + second * 0.00001);
          expect(controller.snapshot.timestamp.second, second);
        }
        await tester.pump(const Duration(seconds: 2));
        await hold.up();
        // Broadcast stream cancellation can complete outside the fake clock.
        for (var i = 0; i < 2 && !location.hasStopped; i++) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(controller.isMonitoring, isFalse);
        expect(location.hasStopped, isTrue);
        final stopped = controller.snapshot;
        expect(stopped.status, LocationStateStatus.waitStart);
        await fix(8, 1.01);
        await fix(10, 1.01);
        await tester.pumpAndSettle();
        expect(controller.snapshot, same(stopped));
        expect(find.text('スタート待機'), findsOneWidget);
      });
    }
  }

  testWidgets('reduced motion keeps the five-second finish threshold',
      (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final controller = buildTestController(
      hasGeoJson: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.inner,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
    );
    addTearDown(controller.dispose);
    await _pumpHome(tester, controller);
    final button = find.byKey(const Key('finish-race-button'));
    final fill = find.byKey(const Key('finish-race-ring'));
    double progress() =>
        1 - tester.widget<CircularProgressIndicator>(fill).value!;
    await tester.ensureVisible(button);
    final center = tester.getCenter(button);
    final first = await tester.startGesture(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(progress(), closeTo(250 / 5100, .001));
    expect(controller.snapshot.status, LocationStateStatus.inner);
    await first.up();
    await tester.pumpAndSettle();
    expect(progress(), 0);
    expect(controller.snapshot.status, LocationStateStatus.inner);

    final retry = await tester.startGesture(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 4999));
    expect(progress(), closeTo(4999 / 5100, .001));
    expect(controller.snapshot.status, LocationStateStatus.inner);
    await tester.pump(const Duration(milliseconds: 1));
    await retry.up();
    await tester.pumpAndSettle();
    expect(controller.snapshot.status, LocationStateStatus.waitStart);
  });

  testWidgets('contact link shows snackbar when mail app cannot open',
      (tester) async {
    await mockUrlLauncher(launchResult: false);
    final controller = buildTestController(hasGeoJson: true);

    await _pumpHome(tester, controller);
    await tester.ensureVisible(find.text('お問い合わせ(メール)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('お問い合わせ(メール)'));
    await tester.pumpAndSettle();

    expect(find.text('メールアプリを開けませんでした。'), findsOneWidget);
  });

  testWidgets('file loader opens GeoJSON and QR image choices', (tester) async {
    final controller = buildTestController(hasGeoJson: true);

    await _pumpHome(tester, controller);

    await tester.ensureVisible(find.text('ファイルを\n読み込む'));
    await tester.tap(find.text('ファイルを\n読み込む'));
    await tester.pumpAndSettle();

    expect(find.text('GeoJSONファイルを読み込む'), findsOneWidget);
    expect(find.text('QRコード画像を読み込む'), findsOneWidget);
  });

  testWidgets('file loader GeoJSON choice loads selected file', (tester) async {
    final controller = buildTestController(hasGeoJson: false);

    await _pumpHome(tester, controller);
    expect(find.textContaining('ファイル名: -'), findsOneWidget);

    await tester.ensureVisible(find.text('ファイルを\n読み込む'));
    await tester.tap(find.text('ファイルを\n読み込む'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GeoJSONファイルを読み込む'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(controller.geoJsonLoaded, isTrue);
    expect(find.text('ファイル名: test_square'), findsOneWidget);
  });

  testWidgets('file loader QR image choice decodes selected image',
      (tester) async {
    String? analyzedPath;
    final controller = buildTestController(
      hasGeoJson: false,
      qrImageAnalyzer: (path) async {
        analyzedPath = path;
        return 'invalid:qr';
      },
    );

    await _pumpHome(tester, controller);

    await tester.ensureVisible(find.text('ファイルを\n読み込む'));
    await tester.tap(find.text('ファイルを\n読み込む'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('QRコード画像を読み込む'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(analyzedPath, 'qr.png');
    expect(controller.geoJsonLoaded, isFalse);
  });

  testWidgets('overflow menu shows QR generation notice before generator',
      (tester) async {
    final controller = buildTestController(hasGeoJson: true);

    await _pumpHome(tester, controller);

    await tester.tap(find.byType(PopupMenuButton<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('QRコードを生成'));
    await tester.pumpAndSettle();

    expect(find.text('大会でのご利用について'), findsOneWidget);
    expect(find.text('大会での利用の際はご相談ください。'), findsOneWidget);
    expect(find.text('このまま生成'), findsOneWidget);
    expect(find.text('お問い合わせ'), findsOneWidget);

    await tester.tap(find.text('このまま生成'));
    await tester.pumpAndSettle();

    expect(find.text('QRコードを生成'), findsOneWidget);
    expect(find.text('GeoJSONを選択'), findsOneWidget);
  });

  testWidgets('QR generation notice opens contact page', (tester) async {
    final calls = await mockUrlLauncher(launchResult: true);
    final controller = buildTestController(hasGeoJson: true);

    await _pumpHome(tester, controller);
    await tester.tap(find.byType(PopupMenuButton<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('QRコードを生成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('お問い合わせ'));
    await tester.pumpAndSettle();

    expect(
      calls.any((call) => call.arguments
          .toString()
          .contains('https://argus-lp.vercel.app/contact')),
      isTrue,
    );
    expect(find.text('GeoJSONを選択'), findsNothing);
  });

  testWidgets('QR generation notice reports contact page launch failure',
      (tester) async {
    await mockUrlLauncher(launchResult: false);
    final controller = buildTestController(hasGeoJson: true);

    await _pumpHome(tester, controller);
    await tester.tap(find.byType(PopupMenuButton<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('QRコードを生成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('お問い合わせ'));
    await tester.pumpAndSettle();

    expect(find.text('お問い合わせページを開けませんでした。'), findsOneWidget);
  });

  testWidgets(
      'tapping start opens background disclosure when always permission is missing',
      (tester) async {
    final controller = buildTestController(
      hasGeoJson: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.waitStart,
        timestamp: DateTime.fromMillisecondsSinceEpoch(0),
        geoJsonLoaded: true,
      ),
      permissionState: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.granted,
        locationWhenInUseStatus: PermissionStatus.granted,
        locationAlwaysStatus: PermissionStatus.denied,
        locationServicesEnabled: true,
      ),
    );

    await _pumpHome(tester, controller);

    await tester.tap(find.text('スタート待機'));
    await tester.pumpAndSettle();

    expect(find.text('バックグラウンド位置情報の開示'), findsOneWidget);
    expect(find.text('同意して位置情報の設定へ進む'), findsOneWidget);
    expect(
      find.textContaining('ARGUS はジオフェンス監視機能のために位置情報を使用します。'),
      findsOneWidget,
    );
  });

  testWidgets('does not show disclosure automatically on launch',
      (tester) async {
    final controller = buildTestController(
      hasGeoJson: true,
      permissionState: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.granted,
        locationWhenInUseStatus: PermissionStatus.granted,
        locationAlwaysStatus: PermissionStatus.denied,
        locationServicesEnabled: true,
      ),
    );

    await _pumpHome(tester, controller);

    expect(find.text('バックグラウンド位置情報の開示'), findsNothing);
  });

  testWidgets(
      'permission card shows only incomplete permission sections and opens disclosure',
      (tester) async {
    final controller = buildTestController(
      hasGeoJson: true,
      permissionState: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.denied,
        locationWhenInUseStatus: PermissionStatus.granted,
        locationAlwaysStatus: PermissionStatus.denied,
        locationServicesEnabled: true,
      ),
    );

    await _pumpHome(tester, controller);
    expect(find.byKey(const Key('permission-item-location-services')),
        findsNothing);
    expect(find.byKey(const Key('permission-item-location-always')),
        findsOneWidget);
    expect(find.byKey(const Key('permission-item-notification')),
        findsOneWidget);
    expect(find.text('位置情報：「常に許可」'), findsOneWidget);
    expect(find.text('通知：「許可」'), findsOneWidget);

    await tester.tap(find.byKey(const Key('permission-item-location-always')));
    await tester.pumpAndSettle();

    expect(find.text('バックグラウンド位置情報の開示'), findsOneWidget);
  });

  testWidgets('permission card opens location settings when services are off',
      (tester) async {
    final coordinator = _SettingsPermissionCoordinator();
    final controller = buildTestController(
      hasGeoJson: true,
      permissionCoordinator: coordinator,
      permissionState: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.granted,
        locationWhenInUseStatus: PermissionStatus.granted,
        locationAlwaysStatus: PermissionStatus.granted,
        locationServicesEnabled: false,
      ),
    );

    await _pumpHome(tester, controller);
    expect(find.byKey(const Key('permission-item-location-services')),
        findsOneWidget);
    expect(find.byKey(const Key('permission-item-location-always')),
        findsNothing);
    expect(find.byKey(const Key('permission-item-notification')), findsNothing);
    expect(find.text('端末の位置情報：「オン」'), findsOneWidget);

    await tester
        .tap(find.byKey(const Key('permission-item-location-services')));
    await tester.pumpAndSettle();

    expect(coordinator.openLocationSettingsCount, 1);
  });

  testWidgets('permission card shows snackbar when location settings fail',
      (tester) async {
    final coordinator = _SettingsPermissionCoordinator(locationResult: false);
    final controller = buildTestController(
      hasGeoJson: true,
      permissionCoordinator: coordinator,
      permissionState: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.granted,
        locationWhenInUseStatus: PermissionStatus.granted,
        locationAlwaysStatus: PermissionStatus.granted,
        locationServicesEnabled: false,
      ),
    );

    await _pumpHome(tester, controller);
    await tester
        .tap(find.byKey(const Key('permission-item-location-services')));
    await tester.pumpAndSettle();

    expect(find.text('位置情報設定を開けませんでした。'), findsOneWidget);
  });

  testWidgets('iOS permission card opens settings only after user action',
      (tester) async {
    final coordinator = _SettingsPermissionCoordinator();
    final controller = buildTestController(
      hasGeoJson: true,
      permissionCoordinator: coordinator,
      permissionState: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.granted,
        locationWhenInUseStatus: PermissionStatus.permanentlyDenied,
        locationAlwaysStatus: PermissionStatus.permanentlyDenied,
        locationServicesEnabled: true,
        shouldOfferSettings: true,
      ),
    );

    await _pumpHome(tester, controller, platform: TargetPlatform.iOS);
    expect(find.text('位置情報：「常に」'), findsOneWidget);
    expect(coordinator.openSettingsCount, 0);
    await tester.tap(find.byKey(const Key('permission-item-location-always')));
    await tester.pumpAndSettle();

    expect(coordinator.openSettingsCount, 1);
  });

  testWidgets('iOS permission settings failure shows guidance', (tester) async {
    final coordinator = _SettingsPermissionCoordinator(result: false);
    final controller = buildTestController(
      hasGeoJson: true,
      permissionCoordinator: coordinator,
      permissionState: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.granted,
        locationWhenInUseStatus: PermissionStatus.permanentlyDenied,
        locationAlwaysStatus: PermissionStatus.permanentlyDenied,
        locationServicesEnabled: true,
        shouldOfferSettings: true,
      ),
    );

    await _pumpHome(tester, controller, platform: TargetPlatform.iOS);
    await tester.tap(find.byKey(const Key('permission-item-location-always')));
    await tester.pumpAndSettle();

    expect(find.text('アプリ設定を開けませんでした。'), findsOneWidget);
  });

  testWidgets('permission card opens app settings when notifications permanently denied',
      (tester) async {
    final coordinator = _SettingsPermissionCoordinator();
    final controller = buildTestController(
      hasGeoJson: true,
      permissionCoordinator: coordinator,
      permissionState: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.permanentlyDenied,
        locationWhenInUseStatus: PermissionStatus.granted,
        locationAlwaysStatus: PermissionStatus.granted,
        locationServicesEnabled: true,
      ),
    );

    await _pumpHome(tester, controller);
    expect(find.text('通知の設定'), findsOneWidget);
    expect(find.byKey(const Key('permission-item-notification')),
        findsOneWidget);
    expect(find.byKey(const Key('permission-item-location-always')),
        findsNothing);
    expect(find.byKey(const Key('permission-item-location-services')),
        findsNothing);

    await tester.tap(find.byKey(const Key('permission-item-notification')));
    await tester.pumpAndSettle();

    expect(coordinator.openSettingsCount, 1);
  });

  testWidgets('permission card requests notification permission and hides once granted',
      (tester) async {
    final coordinator = _SettingsPermissionCoordinator(
      notificationAfterRequest: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.granted,
        locationWhenInUseStatus: PermissionStatus.granted,
        locationAlwaysStatus: PermissionStatus.granted,
        locationServicesEnabled: true,
      ),
    );
    final controller = buildTestController(
      hasGeoJson: true,
      permissionCoordinator: coordinator,
      permissionState: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.denied,
        locationWhenInUseStatus: PermissionStatus.granted,
        locationAlwaysStatus: PermissionStatus.granted,
        locationServicesEnabled: true,
      ),
    );

    await _pumpHome(tester, controller);
    expect(find.byKey(const Key('permission-item-notification')),
        findsOneWidget);

    await tester.tap(find.byKey(const Key('permission-item-notification')));
    await tester.pumpAndSettle();

    expect(coordinator.requestNotificationCount, 1);
    expect(find.byKey(const Key('monitoring-permission-card')), findsNothing);
  });

  testWidgets('second finger does not interrupt five-second finish hold',
      (tester) async {
    final controller = buildTestController(
      hasGeoJson: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.inner,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
    );
    addTearDown(controller.dispose);
    await _pumpHome(tester, controller);
    final button = find.byKey(const Key('finish-race-button'));
    await tester.ensureVisible(button);
    final center = tester.getCenter(button);

    final firstFinger = await tester.startGesture(center);
    await tester.pump(const Duration(seconds: 3));
    final secondFinger = await tester.startGesture(center + const Offset(8, 0));
    await tester.pump(const Duration(milliseconds: 200));
    await secondFinger.up();
    await tester.pump(const Duration(milliseconds: 1800));
    expect(controller.snapshot.status, LocationStateStatus.waitStart);
    await firstFinger.up();
    await tester.pumpAndSettle();
  });

  testWidgets('iOS opens disclosure before a permission request is denied',
      (tester) async {
    final coordinator = _SettingsPermissionCoordinator();
    final controller = buildTestController(
      hasGeoJson: true,
      permissionCoordinator: coordinator,
      permissionState: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.granted,
        locationWhenInUseStatus: PermissionStatus.denied,
        locationAlwaysStatus: PermissionStatus.denied,
        locationServicesEnabled: true,
      ),
    );

    await _pumpHome(tester, controller, platform: TargetPlatform.iOS);

    expect(find.text('位置情報：「常に」'), findsOneWidget);
    await tester.tap(find.byKey(const Key('permission-item-location-always')));
    await tester.pumpAndSettle();
    expect(coordinator.openSettingsCount, 0);
    expect(find.text('バックグラウンド位置情報の開示'), findsOneWidget);
  });

  testWidgets('tapping wait-start status starts monitoring when permitted',
      (tester) async {
    final alarmVolumeClient = RecordingAlarmVolumeClient(
      states: const [
        AlarmVolumeState(current: 5, max: 10, percent: 0.5),
      ],
    );
    final controller = buildTestController(
      hasGeoJson: true,
      permissionCoordinator: _GrantedPermissionCoordinator(),
      alarmVolumeClient: alarmVolumeClient,
      isAndroid: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.waitStart,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
    );
    final locationService = controller.locationService as FakeLocationService;

    await _pumpHome(tester, controller);
    final statusTapTarget = find.ancestor(
      of: find.text('スタート待機'),
      matching: find.byType(InkWell),
    );
    await tester.tap(statusTapTarget.first);
    await tester.pumpAndSettle();

    expect(locationService.hasStarted, isTrue);
    expect(alarmVolumeClient.checkCount, 1);
  });

  testWidgets('low Android alarm volume blocks monitoring and shows dialog',
      (tester) async {
    final controller = buildTestController(
      hasGeoJson: true,
      permissionCoordinator: _GrantedPermissionCoordinator(),
      alarmVolumeClient: RecordingAlarmVolumeClient(
        states: const [
          AlarmVolumeState(current: 4, max: 10, percent: 0.4),
        ],
      ),
      isAndroid: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.waitStart,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
    );
    final locationService = controller.locationService as FakeLocationService;

    await _pumpHome(tester, controller);
    await _tapWaitStart(tester);
    await tester.pumpAndSettle();

    expect(locationService.hasStarted, isFalse);
    expect(find.text('アラーム音量が低すぎます'), findsOneWidget);
    expect(
      find.text(
        '端末のアラーム音量が５０％未満です。警報音が聞こえない可能性があるため、５０％以上に上げてから開始してください。',
      ),
      findsOneWidget,
    );
    expect(find.text('音設定を開く'), findsOneWidget);
    expect(find.text('再確認'), findsOneWidget);
    expect(find.text('キャンセル'), findsOneWidget);
  });

  testWidgets('recheck starts monitoring after Android alarm volume is raised',
      (tester) async {
    final controller = buildTestController(
      hasGeoJson: true,
      permissionCoordinator: _GrantedPermissionCoordinator(),
      alarmVolumeClient: RecordingAlarmVolumeClient(
        states: const [
          AlarmVolumeState(current: 1, max: 10, percent: 0.1),
          AlarmVolumeState(current: 5, max: 10, percent: 0.5),
        ],
      ),
      isAndroid: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.waitStart,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
    );
    final locationService = controller.locationService as FakeLocationService;

    await _pumpHome(tester, controller);
    await _tapWaitStart(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('再確認'));
    await tester.pumpAndSettle();

    expect(locationService.hasStarted, isTrue);
    expect(find.text('アラーム音量が低すぎます'), findsNothing);
  });

  testWidgets('cancel keeps monitoring stopped after low alarm volume',
      (tester) async {
    final controller = buildTestController(
      hasGeoJson: true,
      permissionCoordinator: _GrantedPermissionCoordinator(),
      alarmVolumeClient: RecordingAlarmVolumeClient(
        states: const [
          AlarmVolumeState(current: 0, max: 10, percent: 0),
        ],
      ),
      isAndroid: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.waitStart,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
    );
    final locationService = controller.locationService as FakeLocationService;

    await _pumpHome(tester, controller);
    await _tapWaitStart(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('キャンセル'));
    await tester.pumpAndSettle();

    expect(locationService.hasStarted, isFalse);
    expect(find.text('アラーム音量が低すぎます'), findsNothing);
  });

  testWidgets('alarm volume check failure does not block monitoring',
      (tester) async {
    final controller = buildTestController(
      hasGeoJson: true,
      developerMode: true,
      permissionCoordinator: _GrantedPermissionCoordinator(),
      alarmVolumeClient: RecordingAlarmVolumeClient(throwOnCheck: true),
      isAndroid: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.waitStart,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
    );
    final locationService = controller.locationService as FakeLocationService;

    await _pumpHome(tester, controller);
    await _tapWaitStart(tester);
    await tester.pumpAndSettle();

    expect(locationService.hasStarted, isTrue);
    expect(
      controller.logs.any(
        (entry) => entry.message.startsWith('Failed to check alarm volume:'),
      ),
      isTrue,
    );
  });

  testWidgets('desktop start is not blocked by alarm volume check',
      (tester) async {
    final alarmVolumeClient = RecordingAlarmVolumeClient(
      states: const [
        AlarmVolumeState(current: 0, max: 10, percent: 0),
      ],
    );
    final controller = buildTestController(
      hasGeoJson: true,
      permissionCoordinator: _GrantedPermissionCoordinator(),
      alarmVolumeClient: alarmVolumeClient,
      isAndroid: false,
      isIOS: false,
      snapshot: StateSnapshot(
        status: LocationStateStatus.waitStart,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
    );
    final locationService = controller.locationService as FakeLocationService;

    await _pumpHome(tester, controller);
    await _tapWaitStart(tester);
    await tester.pumpAndSettle();

    expect(locationService.hasStarted, isTrue);
    expect(alarmVolumeClient.checkCount, 0);
  });

  testWidgets('low iOS media volume shows advisory dialog and allows starting',
      (tester) async {
    final alarmVolumeClient = RecordingAlarmVolumeClient(
      states: const [
        AlarmVolumeState(current: 20, max: 100, percent: 0.2),
      ],
    );
    final snoozeClient = RecordingSnoozeReminderClient();
    final controller = buildTestController(
      hasGeoJson: true,
      permissionCoordinator: _GrantedPermissionCoordinator(),
      alarmVolumeClient: alarmVolumeClient,
      snoozeReminderClient: snoozeClient,
      isAndroid: false,
      isIOS: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.waitStart,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
    );
    final locationService = controller.locationService as FakeLocationService;

    await _pumpHome(tester, controller, platform: TargetPlatform.iOS);
    await _tapWaitStart(tester);
    await tester.pumpAndSettle();

    expect(locationService.hasStarted, isFalse);
    expect(find.text('メディア音量が低くなっています'), findsOneWidget);

    await tester.tap(find.text('戻る'));
    await tester.pumpAndSettle();
    expect(locationService.hasStarted, isFalse);

    await _tapWaitStart(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('監視を開始'));
    await tester.pumpAndSettle();

    expect(locationService.hasStarted, isTrue);
    expect(snoozeClient.calls, contains('prepareSnooze'));
  });

  testWidgets(
      'starting with app alarm volume below 100% prompts and applies 100% on Yes',
      (tester) async {
    final config = AppConfig(
      innerBufferM: 5,
      leaveConfirmSamples: 1,
      leaveConfirmSeconds: 1,
      gpsAccuracyBadMeters: 50,
      sampleIntervalS: const {'fast': 1},
      alarmVolume: 0.5,
    );
    final controller = buildTestController(
      hasGeoJson: true,
      config: config,
      permissionCoordinator: _GrantedPermissionCoordinator(),
      isAndroid: false,
      isIOS: false,
      snapshot: StateSnapshot(
        status: LocationStateStatus.waitStart,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
    );
    final locationService = controller.locationService as FakeLocationService;
    final fileManager = controller.fileManager as FakeFileManager;

    await _pumpHome(tester, controller);
    await _tapWaitStart(tester);
    await tester.pumpAndSettle();

    expect(locationService.hasStarted, isFalse);
    expect(find.text('今の設定音量は50%です。100%にしますか？'), findsOneWidget);
    final yesButton = find.byKey(const Key('confirmFullVolumeYesButton'));
    final noButton = find.byKey(const Key('confirmFullVolumeNoButton'));
    expect(yesButton, findsOneWidget);
    expect(noButton, findsOneWidget);
    expect(find.text('はい'), findsOneWidget);
    expect(find.text('いいえ(動作テストでの利用)'), findsOneWidget);
    expect(
      tester.getSize(yesButton).height,
      greaterThan(tester.getSize(noButton).height),
    );

    await tester.tap(yesButton);
    await tester.pumpAndSettle();

    expect(controller.config?.alarmVolume, 1.0);
    expect(fileManager.savedConfigs.last.alarmVolume, 1.0);
    expect(locationService.hasStarted, isTrue);
  });

  testWidgets(
      'starting with app alarm volume below 100% keeps volume on No and starts',
      (tester) async {
    final config = AppConfig(
      innerBufferM: 5,
      leaveConfirmSamples: 1,
      leaveConfirmSeconds: 1,
      gpsAccuracyBadMeters: 50,
      sampleIntervalS: const {'fast': 1},
      alarmVolume: 0.3,
    );
    final controller = buildTestController(
      hasGeoJson: true,
      config: config,
      permissionCoordinator: _GrantedPermissionCoordinator(),
      isAndroid: false,
      isIOS: false,
      snapshot: StateSnapshot(
        status: LocationStateStatus.waitStart,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
    );
    final locationService = controller.locationService as FakeLocationService;
    final fileManager = controller.fileManager as FakeFileManager;

    await _pumpHome(tester, controller);
    await _tapWaitStart(tester);
    await tester.pumpAndSettle();

    expect(find.text('今の設定音量は30%です。100%にしますか？'), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirmFullVolumeNoButton')));
    await tester.pumpAndSettle();

    expect(controller.config?.alarmVolume, 0.3);
    expect(fileManager.savedConfigs, isEmpty);
    expect(locationService.hasStarted, isTrue);
  });

  testWidgets('snooze button reflects custom mute duration label',
      (tester) async {
    final config = AppConfig(
      innerBufferM: 5,
      leaveConfirmSamples: 1,
      leaveConfirmSeconds: 1,
      gpsAccuracyBadMeters: 50,
      sampleIntervalS: const {'fast': 1},
      alarmVolume: 1.0,
      alarmSnoozeSeconds: 20,
    );
    final controller = buildTestController(
      hasGeoJson: true,
      config: config,
      snapshot: StateSnapshot(
        status: LocationStateStatus.outer,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
    );

    await _pumpHome(tester, controller);
    expect(find.text('20秒間音を停止する'), findsOneWidget);

    await tester.ensureVisible(find.text('20秒間音を停止する'));
    await tester.tap(find.text('20秒間音を停止する'));
    await tester.pump();

    expect(find.text('20秒間ミュート中'), findsOneWidget);
    await tester.pump(const Duration(seconds: 20));
    await tester.pump();
  });

  testWidgets('sound settings failure shows snackbar', (tester) async {
    final alarmVolumeClient = RecordingAlarmVolumeClient(
      states: const [
        AlarmVolumeState(current: 1, max: 10, percent: 0.1),
      ],
      openResult: false,
    );
    final controller = buildTestController(
      hasGeoJson: true,
      permissionCoordinator: _GrantedPermissionCoordinator(),
      alarmVolumeClient: alarmVolumeClient,
      isAndroid: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.waitStart,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
    );

    await _pumpHome(tester, controller);
    await _tapWaitStart(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('音設定を開く'));
    await tester.pumpAndSettle();

    expect(alarmVolumeClient.openSettingsCount, 1);
    expect(find.text('音設定を開けませんでした。'), findsOneWidget);
  });

  testWidgets('QR action opens scanner page', (tester) async {
    final controller = buildTestController(hasGeoJson: true);

    await _pumpHome(tester, controller);
    await tester.ensureVisible(find.text('QRコードを\n読み込む'));
    await tester.tap(find.text('QRコードを\n読み込む'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('QRコードを読み込む'), findsOneWidget);
  });

  testWidgets('overflow menu opens settings page and omits Garmin transfer',
      (tester) async {
    final controller = buildTestController(hasGeoJson: true);

    await _pumpHome(tester, controller);
    await tester.tap(find.byType(PopupMenuButton<int>));
    await tester.pumpAndSettle();
    expect(find.text('GARMINに送る'), findsNothing);
    expect(find.text('QRコードを生成'), findsOneWidget);
    await tester.tap(find.text('設定'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('設定'), findsWidgets);
    expect(find.text('プライバシーポリシー'), findsOneWidget);
  });

  testWidgets('developer details render logs and nearest boundary point',
      (tester) async {
    final controller = _DisplayOnlyHomeController(
      logs: [
        AppLogEntry.warning(tag: 'WARN', message: 'warn'),
        AppLogEntry.error(tag: 'ERR', message: 'err'),
        AppLogEntry.debug(tag: 'DBG', message: ''),
      ],
      snapshot: StateSnapshot(
        status: LocationStateStatus.inner,
        timestamp: DateTime.utc(2024, 1, 1),
        distanceToBoundaryM: 12,
        horizontalAccuracyM: 3,
        bearingToBoundaryDeg: 45,
        nearestBoundaryPoint: const LatLng(35.123456, 139.654321),
        geoJsonLoaded: true,
        notes: 'note',
      ),
    );

    await _pumpHome(tester, controller);

    expect(find.textContaining('35.12346, 139.65432'), findsOneWidget);
    expect(find.text('(no message)'), findsOneWidget);
    expect(find.text('WARN'), findsOneWidget);
    expect(find.text('ERR'), findsOneWidget);
    expect(find.text('DBG'), findsOneWidget);
  });

  testWidgets('developer details show and clear controller errors',
      (tester) async {
    final controller = _DisplayOnlyHomeController(
      logs: const [],
      snapshot: StateSnapshot(
        status: LocationStateStatus.inner,
        timestamp: DateTime.utc(2024, 1, 1),
        geoJsonLoaded: true,
      ),
      lastErrorMessage: '監視を開始するには位置情報の使用中許可が必要です。',
      ignoreFirstClear: true,
    );

    await _pumpHome(tester, controller);

    expect(find.text('監視を開始するには位置情報の使用中許可が必要です。'), findsWidgets);

    final errorTile = find.ancestor(
      of: find.text('監視を開始するには位置情報の使用中許可が必要です。'),
      matching: find.byType(ListTile),
    );
    final closeButton = find.descendant(
      of: errorTile,
      matching: find.byType(IconButton),
    );
    expect(closeButton, findsOneWidget);
    await tester.ensureVisible(closeButton);
    await tester.tap(closeButton);
    await tester.pumpAndSettle();

    expect(controller.lastErrorMessage, isNull);
    expect(find.byIcon(Icons.close), findsNothing);
  });

  testWidgets('dismissing file loader sheet leaves controller unchanged',
      (tester) async {
    final controller = buildTestController(hasGeoJson: true);

    await _pumpHome(tester, controller);
    await tester.ensureVisible(find.text('ファイルを\n読み込む'));
    await tester.tap(find.text('ファイルを\n読み込む'));
    await tester.pumpAndSettle();

    expect(find.text('GeoJSONファイルを読み込む'), findsOneWidget);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(controller.geoJsonFileName, isNull);
    expect(find.text('GeoJSONファイルを読み込む'), findsNothing);
  });

  testWidgets('renders remaining status display variants', (tester) async {
    for (final status in <LocationStateStatus>[
      LocationStateStatus.outerPending,
      LocationStateStatus.gpsBad,
      LocationStateStatus.waitGeoJson,
    ]) {
      final controller = buildTestController(
        hasGeoJson: status != LocationStateStatus.waitGeoJson,
        snapshot: StateSnapshot(
          status: status,
          timestamp: DateTime.utc(2024, 1, 1),
          geoJsonLoaded: status != LocationStateStatus.waitGeoJson,
        ),
      );

      await _pumpHome(tester, controller);
      expect(find.text(status.name), findsNothing);
    }
  });

  testWidgets(
      'official site link launches external URL and shows error on failure',
      (tester) async {
    final calls = await mockUrlLauncher(launchResult: true);
    final controller = buildTestController(hasGeoJson: true);
    await _pumpHome(tester, controller);

    await tester.tap(find.byKey(const Key('officialSiteLink')));
    await tester.pumpAndSettle();

    expect(
      calls.any((call) =>
          call.method.toLowerCase().contains('launch') &&
          call.arguments.toString().contains('https://argus-lp.vercel.app/')),
      isTrue,
    );
    controller.dispose();

    await mockUrlLauncher(launchResult: false);
    final failController = buildTestController(hasGeoJson: true);
    await _pumpHome(tester, failController);

    await tester.tap(find.byKey(const Key('officialSiteLink')));
    await tester.pumpAndSettle();

    expect(find.text('公式サイトを開けませんでした。'), findsOneWidget);
    failController.dispose();
  });

  testWidgets(
      'phone home hides Garmin compatibility errors and collapses warnings into modal',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Wide polygon (>100km) that fails Garmin local coord bounds AND triggers W_LONG_EDGE warning
    const wideGeoJson = '''
{
  "type": "FeatureCollection",
  "features": [
    {
      "type": "Feature",
      "properties": {},
      "geometry": {
        "type": "Polygon",
        "coordinates": [[[139.0, 35.0], [140.5, 35.0], [140.5, 36.5], [139.0, 36.5], [139.0, 35.0]]]
      }
    }
  ]
}
''';
    final config = createTestConfig();
    final controller = AppController(
      stateMachine: StateMachine(config: config),
      locationService: FakeLocationService(),
      fileManager: _CustomGeoJsonFileManager(
        config: config,
        geoJsonText: wideGeoJson,
      ),
      logger: FakeEventLogger(),
      notifier: Notifier(
        notificationsClient: FakeLocalNotificationsClient(),
        alarmPlayer: FakeAlarmPlayer(),
        vibrationPlayer: FakeVibrationPlayer(),
      ),
    );
    controller.debugSeed(
      config: config,
      permissionState: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.granted,
        locationWhenInUseStatus: PermissionStatus.granted,
        locationAlwaysStatus: PermissionStatus.granted,
        locationServicesEnabled: true,
      ),
    );
    addTearDown(controller.dispose);
    await controller.reloadGeoJsonFromPicker();

    await _pumpHome(tester, controller);

    // No Garmin compatibility check or message in standalone phone mode
    expect(find.textContaining('Garmin非対応'), findsNothing);
    expect(find.textContaining('Garmin'), findsNothing);
    // Warnings are collapsed into a compact single-line trigger, not expanded inline
    expect(find.byKey(const Key('validation-summary-trigger')), findsOneWidget);
    expect(find.textContaining('辺の長さが'), findsNothing);

    // Entire screen including footer fits without scrolling
    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    expect(scrollable.position.maxScrollExtent, 0);
    for (final label in [
      'ファイルを\n読み込む',
      'Created by Kaito YAMADA',
      '公式サイト',
      'お問い合わせ(メール)',
    ]) {
      final bounds = tester.getRect(find.text(label));
      expect(bounds.top, greaterThan(0));
      expect(bounds.bottom, lessThanOrEqualTo(844));
    }

    // Tapping collapsed pill opens modal with full warning details
    await tester.tap(find.byKey(const Key('validation-summary-trigger')));
    await tester.pumpAndSettle();
    expect(find.text('コースデータの注意'), findsOneWidget);
    expect(find.textContaining('辺の長さが'), findsWidgets);

    await tester.tap(find.text('閉じる'));
    await tester.pumpAndSettle();
    expect(find.text('コースデータの注意'), findsNothing);
  });

  testWidgets(
      'all elements including footer fit without scrolling when permissions are granted (waitStart and outer)',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final waitController = buildTestController(
      hasGeoJson: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.waitStart,
        timestamp: DateTime.utc(2026, 12, 29),
        geoJsonLoaded: true,
      ),
    );
    addTearDown(waitController.dispose);
    await _pumpHome(tester, waitController);

    expect(
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .maxScrollExtent,
      0,
    );
    for (final label in [
      'スタート待機',
      'ファイルを\n読み込む',
      'Created by Kaito YAMADA',
      '公式サイト',
      'お問い合わせ(メール)',
    ]) {
      final rect = tester.getRect(find.text(label));
      expect(rect.top, greaterThan(0));
      expect(rect.bottom, lessThanOrEqualTo(844));
    }

    final outerController = buildTestController(
      hasGeoJson: true,
      snapshot: StateSnapshot(
        status: LocationStateStatus.outer,
        timestamp: DateTime.utc(2026, 12, 29),
        distanceToBoundaryM: 457,
        bearingToBoundaryDeg: 180,
        geoJsonLoaded: true,
      ),
    );
    addTearDown(outerController.dispose);
    await _pumpHome(tester, outerController);

    expect(
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .maxScrollExtent,
      0,
    );
    for (final label in [
      '長押しでレース終了',
      '1分間音を停止する',
      'Created by Kaito YAMADA',
      '公式サイト',
      'お問い合わせ(メール)',
    ]) {
      final rect = tester.getRect(find.text(label));
      expect(rect.top, greaterThan(0));
      expect(rect.bottom, lessThanOrEqualTo(844));
    }
  });

  testWidgets(
      'normal warning-free course hides validation chip, fits small phones, and survives tiny split-screen sizes',
      (tester) async {
    // 1. iPhone SE (375x667) fits waitStart without scrolling and shows no warning chip
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Realistic ~500m x ~500m course (edges > 1m and < 50km, area > 100m^2 -> 0 warnings)
    const normalCourseGeoJson = '''
{
  "type": "FeatureCollection",
  "features": [
    {
      "type": "Feature",
      "properties": {},
      "geometry": {
        "type": "Polygon",
        "coordinates": [[[139.0, 35.0], [139.005, 35.0], [139.005, 35.005], [139.0, 35.005], [139.0, 35.0]]]
      }
    }
  ]
}
''';
    final config = createTestConfig();
    final controller = AppController(
      stateMachine: StateMachine(config: config),
      locationService: FakeLocationService(),
      fileManager: _CustomGeoJsonFileManager(
        config: config,
        geoJsonText: normalCourseGeoJson,
      ),
      logger: FakeEventLogger(),
      notifier: Notifier(
        notificationsClient: FakeLocalNotificationsClient(),
        alarmPlayer: FakeAlarmPlayer(),
        vibrationPlayer: FakeVibrationPlayer(),
      ),
    );
    controller.debugSeed(
      config: config,
      permissionState: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.granted,
        locationWhenInUseStatus: PermissionStatus.granted,
        locationAlwaysStatus: PermissionStatus.granted,
        locationServicesEnabled: true,
      ),
    );
    addTearDown(controller.dispose);
    await controller.reloadGeoJsonFromPicker();
    await _pumpHome(tester, controller);

    expect(find.byKey(const Key('validation-summary-trigger')), findsNothing);
    expect(
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .maxScrollExtent,
      0,
    );
    expect(
      tester.getRect(find.text('公式サイト')).bottom,
      lessThanOrEqualTo(667),
    );

    // 2. Tiny split-screen / floating window (<200dp wide) does not throw clamp ArgumentError
    tester.view.physicalSize = const Size(180, 320);
    await _pumpHome(tester, controller);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'iOS permission card opens app settings when location services are disabled',
      (tester) async {
    final coordinator = _SettingsPermissionCoordinator();
    final controller = buildTestController(
      hasGeoJson: true,
      permissionCoordinator: coordinator,
      permissionState: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.granted,
        locationWhenInUseStatus: PermissionStatus.granted,
        locationAlwaysStatus: PermissionStatus.granted,
        locationServicesEnabled: false,
      ),
    );
    addTearDown(controller.dispose);

    await _pumpHome(tester, controller, platform: TargetPlatform.iOS);
    expect(find.byKey(const Key('permission-item-location-services')),
        findsOneWidget);

    await tester
        .tap(find.byKey(const Key('permission-item-location-services')));
    await tester.pumpAndSettle();

    expect(coordinator.openSettingsCount, 1);
    expect(coordinator.openLocationSettingsCount, 0);
  });
}

class _CustomGeoJsonFileManager extends FakeFileManager {
  _CustomGeoJsonFileManager({
    required super.config,
    required this.geoJsonText,
  });

  final String geoJsonText;

  @override
  Future<XFile?> pickGeoJsonFile() async {
    return XFile.fromData(
      utf8.encode(geoJsonText),
      name: 'wide.geojson',
      mimeType: 'application/geo+json',
      path: 'wide.geojson',
    );
  }
}

class _DisplayOnlyHomeController extends AppController {
  _DisplayOnlyHomeController({
    required List<AppLogEntry> logs,
    required StateSnapshot snapshot,
    String? lastErrorMessage,
    bool ignoreFirstClear = false,
  })  : _logs = logs,
        _snapshot = snapshot,
        _lastErrorMessage = lastErrorMessage,
        _ignoreNextClear = ignoreFirstClear,
        super(
          stateMachine: StateMachine(config: createTestConfig()),
          locationService: FakeLocationService(),
          fileManager: FakeFileManager(config: createTestConfig()),
          logger: FakeEventLogger(),
          notifier: Notifier(
            notificationsClient: FakeLocalNotificationsClient(),
            alarmPlayer: FakeAlarmPlayer(),
            vibrationPlayer: FakeVibrationPlayer(),
          ),
        ) {
    debugSeed(config: createTestConfig(), geoJson: createSquareModel());
  }

  final List<AppLogEntry> _logs;
  final StateSnapshot _snapshot;
  String? _lastErrorMessage;
  bool _ignoreNextClear;

  @override
  StateSnapshot get snapshot => _snapshot;

  @override
  bool get developerMode => true;

  @override
  bool get navigationEnabled => true;

  @override
  bool get geoJsonLoaded => true;

  @override
  List<AppLogEntry> get logs => _logs;

  @override
  String? get lastErrorMessage => _lastErrorMessage;

  @override
  void clearError() {
    if (_ignoreNextClear) {
      _ignoreNextClear = false;
      return;
    }
    _lastErrorMessage = null;
    notifyListeners();
  }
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

class _SettingsPermissionCoordinator extends PermissionCoordinator {
  _SettingsPermissionCoordinator({
    this.result = true,
    this.locationResult = true,
    this.notificationAfterRequest,
  });

  final bool result;
  final bool locationResult;
  final MonitoringPermissionState? notificationAfterRequest;
  int openSettingsCount = 0;
  int openLocationSettingsCount = 0;
  int requestNotificationCount = 0;

  @override
  Future<bool> openSettings() async {
    openSettingsCount += 1;
    return result;
  }

  @override
  Future<bool> openLocationSettings() async {
    openLocationSettingsCount += 1;
    return locationResult;
  }

  @override
  Future<MonitoringPermissionState> requestNotificationPermission() async {
    requestNotificationCount += 1;
    return notificationAfterRequest ??
        const MonitoringPermissionState(
          notificationStatus: PermissionStatus.granted,
          locationWhenInUseStatus: PermissionStatus.granted,
          locationAlwaysStatus: PermissionStatus.granted,
          locationServicesEnabled: true,
        );
  }
}
