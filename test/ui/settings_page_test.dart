import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:argus/io/config.dart';
import 'package:argus/io/logger.dart';
import 'package:argus/platform/location_service.dart' show LocationFix;
import 'package:argus/state_machine/state.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import 'package:argus/app_controller.dart';
import 'package:argus/platform/notifier.dart';
import 'package:argus/platform/permission_coordinator.dart';
import 'package:argus/state_machine/state_machine.dart';
import 'package:argus/ui/settings_page.dart';

import '../support/notifier_fakes.dart';
import '../support/platform_mocks.dart';
import '../support/test_doubles.dart';

Future<void> _pumpSettings(
  WidgetTester tester,
  AppController controller, {
  bool settle = true,
  TargetPlatform platform = TargetPlatform.android,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: controller,
      child: MaterialApp(
        theme: ThemeData(platform: platform),
        home: SettingsPage(key: UniqueKey()),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<void> _scrollUntilVisible(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

Future<void> _enterFieldText(
  WidgetTester tester,
  Key key,
  String value,
) async {
  final finder = find.byKey(key);
  await _scrollUntilVisible(tester, finder);
  await tester.tap(finder);
  await tester.pump();
  await tester.enterText(finder, value);
  await tester.pump();
}

Future<void> _invokeSaveButton(WidgetTester tester) async {
  final finder = find.byKey(const Key('saveSettingsButton'));
  await _scrollUntilVisible(tester, finder);
  final button = tester.widget<ElevatedButton>(finder);
  expect(button.onPressed, isNotNull);
  button.onPressed!.call();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(() async {
    await mockDefaultConfigAsset();
    PackageInfo.setMockInitialValues(
      appName: 'ARGUS',
      packageName: 'com.argus.orienteering',
      version: '0.4.1',
      buildNumber: '1005',
      buildSignature: '',
    );
  });

  tearDown(() async {
    await clearUrlLauncherMock();
    await mockDefaultConfigAsset();
  });

  testWidgets('shows progress indicator when config is null', (tester) async {
    final config = createTestConfig();
    final controller = AppController(
      stateMachine: StateMachine(config: config),
      locationService: FakeLocationService(),
      fileManager: FakeFileManager(config: config),
      logger: FakeEventLogger(),
      notifier: Notifier(
        notificationsClient: FakeLocalNotificationsClient(),
        alarmPlayer: FakeAlarmPlayer(),
      ),
    );

    await _pumpSettings(tester, controller, settle: false);

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('renders form fields populated on the first frame',
      (tester) async {
    final controller = buildTestController(hasGeoJson: true);
    expect(controller.config, isNotNull);

    await _pumpSettings(tester, controller, settle: false);

    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('innerBufferField')))
          .controller
          ?.text,
      '5.0',
    );
    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('pollingIntervalField')))
          .controller
          ?.text,
      '1',
    );
    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('gpsAccuracyField')))
          .controller
          ?.text,
      '50.0',
    );
    expect(find.text('境界バッファ距離'), findsOneWidget);
    expect(find.text('プライバシーポリシー'), findsOneWidget);
    expect(find.textContaining('デフォルト:'), findsWidgets);
    await tester.pumpAndSettle();
    await _scrollUntilVisible(
      tester,
      find.byKey(const Key('appVersionLabel')),
    );
    expect(find.text('バージョン 0.4.1 (1005)'), findsOneWidget);
  });

  testWidgets('falls back when default config asset cannot load',
      (tester) async {
    await clearDefaultConfigAssetMock();
    addTearDown(mockDefaultConfigAsset);
    final controller = buildTestController(hasGeoJson: true);

    await _pumpSettings(tester, controller);

    expect(find.text('境界バッファ距離'), findsOneWidget);
    expect(find.textContaining('デフォルト:'), findsWidgets);
  });

  testWidgets('toggling developer mode switch calls controller',
      (tester) async {
    final controller = buildTestController(hasGeoJson: true);
    expect(controller.config, isNotNull);

    await _pumpSettings(tester, controller, settle: false);
    final switchFinder = find.byKey(const Key('developerModeSwitch'));
    final listFinder = find.byType(ListView);
    var attempts = 0;
    while (switchFinder.evaluate().isEmpty && attempts < 5) {
      await tester.drag(listFinder, const Offset(0, -300));
      await tester.pump();
      attempts += 1;
    }
    expect(switchFinder, findsOneWidget);

    await tester.ensureVisible(switchFinder);
    await tester.pumpAndSettle();
    await tester.tap(switchFinder);
    await tester.pumpAndSettle();

    expect(controller.developerMode, isTrue);
  });

  testWidgets('hides permission card when all permissions are granted',
      (tester) async {
    final controller = buildTestController(hasGeoJson: true);

    await _pumpSettings(tester, controller);

    expect(find.byKey(const Key('monitoring-permission-card')), findsNothing);
  });

  testWidgets('permission card shows only incomplete items and opens disclosure',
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

    await _pumpSettings(tester, controller);

    expect(find.byKey(const Key('monitoring-permission-card')), findsOneWidget);
    expect(find.byKey(const Key('permission-item-location-always')),
        findsOneWidget);
    expect(find.byKey(const Key('permission-item-location-services')),
        findsNothing);
    expect(find.byKey(const Key('permission-item-notification')), findsNothing);
    expect(find.text('位置情報：「常に許可」'), findsOneWidget);

    await tester.tap(find.byKey(const Key('permission-item-location-always')));
    await tester.pumpAndSettle();

    expect(find.text('バックグラウンド位置情報の開示'), findsOneWidget);
    expect(
      find.textContaining('画面ロック中や他のアプリ使用中'),
      findsWidgets,
    );
  });

  testWidgets('iOS permission card opens settings only after user taps it',
      (tester) async {
    final controller = _RecordingSettingsController(
      permissionState: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.granted,
        locationWhenInUseStatus: PermissionStatus.permanentlyDenied,
        locationAlwaysStatus: PermissionStatus.permanentlyDenied,
        locationServicesEnabled: true,
        shouldOfferSettings: true,
      ),
    );

    await _pumpSettings(
      tester,
      controller,
      platform: TargetPlatform.iOS,
    );

    expect(controller.openPermissionSettingsCalls, 0);
    await tester.tap(find.byKey(const Key('permission-item-location-always')));
    await tester.pumpAndSettle();

    expect(controller.openPermissionSettingsCalls, 1);
  });

  testWidgets('iOS permission settings failure shows guidance', (tester) async {
    final controller = _RecordingSettingsController(
      openPermissionSettingsResult: false,
      permissionState: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.granted,
        locationWhenInUseStatus: PermissionStatus.permanentlyDenied,
        locationAlwaysStatus: PermissionStatus.permanentlyDenied,
        locationServicesEnabled: true,
        shouldOfferSettings: true,
      ),
    );

    await _pumpSettings(
      tester,
      controller,
      platform: TargetPlatform.iOS,
    );
    await tester.tap(find.byKey(const Key('permission-item-location-always')));
    await tester.pumpAndSettle();

    expect(find.text('アプリ設定を開けませんでした。'), findsOneWidget);
  });

  testWidgets('location settings failure shows guidance', (tester) async {
    final controller = _RecordingSettingsController(
      openLocationSettingsResult: false,
      permissionState: const MonitoringPermissionState(
        notificationStatus: PermissionStatus.granted,
        locationWhenInUseStatus: PermissionStatus.granted,
        locationAlwaysStatus: PermissionStatus.granted,
        locationServicesEnabled: false,
      ),
    );

    await _pumpSettings(tester, controller);
    await tester
        .tap(find.byKey(const Key('permission-item-location-services')));
    await tester.pumpAndSettle();

    expect(find.text('位置情報設定を開けませんでした。'), findsOneWidget);
  });

  testWidgets('iOS alarm preview toggles and stops when settings closes',
      (tester) async {
    final controller = _RecordingSettingsController();

    await _pumpSettings(
      tester,
      controller,
      platform: TargetPlatform.iOS,
    );
    await _scrollUntilVisible(
      tester,
      find.byKey(const Key('alarmPreviewButton')),
    );

    await tester.tap(find.byKey(const Key('alarmPreviewButton')));
    await tester.pumpAndSettle();
    expect(controller.isAlarmPreviewPlaying, isTrue);
    expect(find.text('テストを停止'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    expect(controller.isAlarmPreviewPlaying, isFalse);
  });

  testWidgets('iOS alarm preview can be stopped with the same action',
      (tester) async {
    final controller = _RecordingSettingsController();

    await _pumpSettings(tester, controller, platform: TargetPlatform.iOS);
    await _scrollUntilVisible(
      tester,
      find.byKey(const Key('alarmPreviewButton')),
    );
    await tester.tap(find.byKey(const Key('alarmPreviewButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('alarmPreviewButton')));
    await tester.pumpAndSettle();

    expect(controller.isAlarmPreviewPlaying, isFalse);
  });

  testWidgets('iOS alarm preview failure shows guidance', (tester) async {
    final controller = _RecordingSettingsController(
      alarmPreviewStartResult: false,
    );

    await _pumpSettings(tester, controller, platform: TargetPlatform.iOS);
    await _scrollUntilVisible(
      tester,
      find.byKey(const Key('alarmPreviewButton')),
    );
    await tester.tap(find.byKey(const Key('alarmPreviewButton')));
    await tester.pumpAndSettle();

    expect(find.text('警告音を再生できませんでした。'), findsOneWidget);
  });

  testWidgets('saving settings stops an active alarm preview', (tester) async {
    final controller = _RecordingSettingsController();

    await _pumpSettings(tester, controller, platform: TargetPlatform.iOS);
    await _scrollUntilVisible(
      tester,
      find.byKey(const Key('alarmPreviewButton')),
    );
    await tester.tap(find.byKey(const Key('alarmPreviewButton')));
    await tester.pumpAndSettle();
    expect(controller.isAlarmPreviewPlaying, isTrue);

    await _invokeSaveButton(tester);

    expect(controller.isAlarmPreviewPlaying, isFalse);
  });

  testWidgets('active preview remains stoppable when monitoring is unavailable',
      (tester) async {
    final controller = _RecordingSettingsController(
      reportPreviewPlaying: true,
      reportCanPreview: false,
    );

    await _pumpSettings(tester, controller, platform: TargetPlatform.iOS);
    await _scrollUntilVisible(
      tester,
      find.byKey(const Key('alarmPreviewButton')),
    );

    expect(find.text('テストを停止'), findsOneWidget);
    expect(find.textContaining('ホーム画面へ移動しても'), findsOneWidget);
  });

  testWidgets('Android settings does not show the iOS alarm preview action',
      (tester) async {
    final controller = _RecordingSettingsController();

    await _pumpSettings(tester, controller);

    expect(find.byKey(const Key('alarmPreviewButton')), findsNothing);
  });

  testWidgets('privacy policy failure shows snackbar', (tester) async {
    await mockUrlLauncher(launchResult: false);
    final controller = _RecordingSettingsController();

    await _pumpSettings(tester, controller);

    await tester.tap(find.byKey(const Key('privacyPolicyTile')));
    await tester.pumpAndSettle();

    expect(find.text('プライバシーポリシーを開けませんでした。'), findsOneWidget);
  });

  testWidgets('export logs opens dialog and can close', (tester) async {
    final controller = _RecordingSettingsController();

    await _pumpSettings(tester, controller);
    await _scrollUntilVisible(
        tester, find.byKey(const Key('exportLogsButton')));
    await tester.tap(find.byKey(const Key('exportLogsButton')));
    await tester.pumpAndSettle();

    expect(find.text('ログ出力 (JSONL)'), findsOneWidget);
    expect(find.text('閉じる'), findsOneWidget);

    await tester.tap(find.text('閉じる'));
    await tester.pumpAndSettle();

    expect(find.text('ログ出力 (JSONL)'), findsNothing);
  });

  testWidgets('invalid values block save and show validation errors',
      (tester) async {
    final controller = _RecordingSettingsController();

    await _pumpSettings(tester, controller);
    await _enterFieldText(
      tester,
      const Key('pollingIntervalField'),
      '0',
    );
    await _enterFieldText(
      tester,
      const Key('leaveConfirmSamplesField'),
      '0',
    );
    await _enterFieldText(
      tester,
      const Key('leaveConfirmSecondsField'),
      '0',
    );
    await _invokeSaveButton(tester);
    await tester.pumpAndSettle();

    expect(find.textContaining('範囲で入力してください'), findsWidgets);
    expect(controller.updateConfigCalls, 0);
  });

  testWidgets('valid settings values are normalized and saved', (tester) async {
    final controller = _RecordingSettingsController();
    final originalVolume = controller.config!.alarmVolume;

    await _pumpSettings(tester, controller);
    await _enterFieldText(tester, const Key('innerBufferField'), '0');
    await _enterFieldText(tester, const Key('pollingIntervalField'), '2');
    await _enterFieldText(tester, const Key('gpsAccuracyField'), '55.5');
    await _enterFieldText(tester, const Key('leaveConfirmSamplesField'), '4');
    await _enterFieldText(tester, const Key('leaveConfirmSecondsField'), '12');
    await _invokeSaveButton(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(controller.updateConfigCalls, 1);
    expect(controller.savedConfig?.innerBufferM, 0);
    expect(controller.savedConfig?.alarmVolume, originalVolume);
    expect(controller.savedConfig?.effectiveFastSampleIntervalS, 2);
    expect(controller.savedConfig?.gpsAccuracyBadMeters, 55.5);
    expect(controller.savedConfig?.leaveConfirmSamples, 4);
    expect(controller.savedConfig?.leaveConfirmSeconds, 12);
    expect(find.text('設定を反映しました'), findsOneWidget);
  });

  testWidgets('empty fields save with defaults and slider updates volume',
      (tester) async {
    final controller = _RecordingSettingsController();

    await _pumpSettings(tester, controller);
    await _enterFieldText(tester, const Key('innerBufferField'), '');
    await _enterFieldText(tester, const Key('pollingIntervalField'), '');
    await _scrollUntilVisible(tester, find.byKey(const Key('alarmVolumeSlider')));
    await tester.drag(find.byKey(const Key('alarmVolumeSlider')), const Offset(100, 0));
    await tester.pump();
    await _invokeSaveButton(tester);

    expect(controller.updateConfigCalls, 1);
    expect(controller.savedConfig, isNotNull);
    expect(controller.savedConfig!.innerBufferM, AppConfig.defaultInnerBufferM);
    expect(controller.savedConfig!.alarmVolume, greaterThan(0.5));
    expect(find.text('設定を反映しました'), findsOneWidget);
  });

  testWidgets(
      'export logs distinguishes empty dev-off vs dev-on and renders real JSON records',
      (tester) async {
    final realLogger = EventLogger();
    final controller = _RecordingSettingsController(customLogger: realLogger);
    addTearDown(controller.dispose);

    await _pumpSettings(tester, controller);
    await _scrollUntilVisible(
      tester,
      find.byKey(const Key('exportLogsButton')),
    );

    // 1. Developer mode OFF + empty logs
    await tester.tap(find.byKey(const Key('exportLogsButton')));
    await tester.pumpAndSettle();
    expect(find.text('開発者モードがオンのときのみログを記録します。'), findsOneWidget);
    await tester.tap(find.text('閉じる'));
    await tester.pumpAndSettle();

    // 2. Developer mode ON + empty logs
    controller.setDeveloperMode(true);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('exportLogsButton')));
    await tester.pumpAndSettle();
    expect(find.text('ログはまだ記録されていません。'), findsOneWidget);
    await tester.tap(find.text('閉じる'));
    await tester.pumpAndSettle();

    // 3. Developer mode ON + actual recorded logs rendered in ListView.builder
    await realLogger.logLocationFix(
      LocationFix(
        latitude: 35.1234,
        longitude: 139.5678,
        accuracyMeters: 4.5,
        timestamp: DateTime.utc(2026, 12, 30, 0, 0, 1),
      ),
    );
    await realLogger.logStateChange(
      StateSnapshot(
        status: LocationStateStatus.inner,
        timestamp: DateTime.utc(2026, 12, 30, 0, 0, 2),
      ),
    );
    await tester.tap(find.byKey(const Key('exportLogsButton')));
    await tester.pumpAndSettle();
    expect(find.textContaining('GPS_FIX'), findsOneWidget);
    expect(find.textContaining('35.1234'), findsOneWidget);
    await tester.tap(find.text('閉じる'));
    await tester.pumpAndSettle();
  });

  testWidgets('export logs disables button while export is in flight',
      (tester) async {
    final delayedLogger = _DelayedExportLogger();
    final controller =
        _RecordingSettingsController(customLogger: delayedLogger);
    addTearDown(controller.dispose);

    await _pumpSettings(tester, controller);
    await _scrollUntilVisible(
      tester,
      find.byKey(const Key('exportLogsButton')),
    );

    await tester.tap(find.byKey(const Key('exportLogsButton')));
    await tester.pump();
    expect(delayedLogger.exportCalls, 1);
    expect(
      tester
          .widget<ElevatedButton>(find.byKey(const Key('exportLogsButton')))
          .onPressed,
      isNull,
    );

    delayedLogger.completer.complete('[{"status":"inner"}]');
    await tester.pumpAndSettle();
    expect(find.text('ログ出力 (JSONL)'), findsOneWidget);
    expect(find.textContaining('inner'), findsOneWidget);

    await tester.tap(find.text('閉じる'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ElevatedButton>(find.byKey(const Key('exportLogsButton')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('updates and saves mute duration in 10-second steps',
      (tester) async {
    final controller = _RecordingSettingsController();
    await _pumpSettings(tester, controller);

    final sliderFinder = find.byKey(const Key('alarmSnoozeSecondsSlider'));
    await _scrollUntilVisible(tester, sliderFinder);

    final slider = tester.widget<Slider>(sliderFinder);
    expect(slider.min, 10);
    expect(slider.max, 60);
    expect(slider.divisions, 5);
    expect(slider.value, 60);

    slider.onChanged?.call(20);
    await tester.pumpAndSettle();
    expect(find.textContaining('ミュート時間: 20秒'), findsOneWidget);

    await _invokeSaveButton(tester);
    expect(controller.savedConfig?.alarmSnoozeSeconds, 20);
  });
}

class _DelayedExportLogger extends EventLogger {
  final Completer<String> completer = Completer<String>();
  int exportCalls = 0;

  @override
  Future<String> exportJsonl() {
    exportCalls += 1;
    return completer.future;
  }
}

class _RecordingSettingsController extends AppController {
  _RecordingSettingsController({
    this.openPermissionSettingsResult = true,
    this.openLocationSettingsResult = true,
    this.alarmPreviewStartResult = true,
    this.reportPreviewPlaying,
    this.reportCanPreview,
    EventLogger? customLogger,
    this.permissionState = const MonitoringPermissionState(
      notificationStatus: PermissionStatus.granted,
      locationWhenInUseStatus: PermissionStatus.granted,
      locationAlwaysStatus: PermissionStatus.granted,
      locationServicesEnabled: true,
    ),
  }) : super(
          stateMachine: StateMachine(config: createTestConfig()),
          locationService: FakeLocationService(),
          fileManager: FakeFileManager(config: createTestConfig()),
          logger: customLogger ?? FakeEventLogger(),
          notifier: Notifier(
            notificationsClient: FakeLocalNotificationsClient(),
            alarmPlayer: FakeAlarmPlayer(),
            vibrationPlayer: FakeVibrationPlayer(),
          ),
        ) {
    debugSeed(
      config: createTestConfig(),
      permissionState: permissionState,
    );
  }
  final bool openPermissionSettingsResult;
  final bool openLocationSettingsResult;
  final bool alarmPreviewStartResult;
  final bool? reportPreviewPlaying;
  final bool? reportCanPreview;
  final MonitoringPermissionState permissionState;
  AppConfig? savedConfig;
  Object? updateConfigError;
  int updateConfigCalls = 0;
  int openPermissionSettingsCalls = 0;
  int openLocationSettingsCalls = 0;

  @override
  bool get isAlarmPreviewPlaying =>
      reportPreviewPlaying ?? super.isAlarmPreviewPlaying;

  @override
  bool get canPreviewAlarm => reportCanPreview ?? super.canPreviewAlarm;

  @override
  Future<bool> startAlarmPreview(double volume) async {
    if (!alarmPreviewStartResult) {
      return false;
    }
    return super.startAlarmPreview(volume);
  }

  @override
  Future<bool> openPermissionSettings() async {
    openPermissionSettingsCalls += 1;
    return openPermissionSettingsResult;
  }

  @override
  Future<bool> openLocationSettings() async {
    openLocationSettingsCalls += 1;
    return openLocationSettingsResult;
  }

  @override
  Future<void> updateConfig(AppConfig newConfig) async {
    updateConfigCalls += 1;
    if (updateConfigError != null) {
      throw updateConfigError!;
    }
    savedConfig = newConfig;
    debugSeed(config: newConfig);
  }
}
