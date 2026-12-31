import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:argus/app_controller.dart';
import 'package:argus/geo/area_index.dart';
import 'package:argus/geo/geo_model.dart';
import 'package:argus/io/config.dart';
import 'package:argus/io/file_manager.dart';
import 'package:argus/io/logger.dart';
import 'package:argus/platform/location_service.dart';
import 'package:argus/platform/compass_service.dart';
import 'package:argus/platform/notifier.dart';
import 'package:argus/platform/permission_coordinator.dart';
import 'package:argus/state_machine/state.dart';
import 'package:argus/state_machine/state_machine.dart';
import 'package:file_selector/file_selector.dart';
import 'package:permission_handler/permission_handler.dart';

import 'notifier_fakes.dart';

AppConfig createTestConfig() {
  return AppConfig(
    innerBufferM: 5,
    leaveConfirmSamples: 1,
    leaveConfirmSeconds: 1,
    gpsAccuracyBadMeters: 50,
    sampleIntervalS: const {'fast': 1},
    alarmVolume: 1.0,
  );
}

GeoModel createSquareModel() {
  return GeoModel.fromGeoJson(squareGeoJsonFixture);
}

class FakeFileManager extends FileManager {
  FakeFileManager({required this.config});

  AppConfig config;
  final List<AppConfig> savedConfigs = <AppConfig>[];

  GeoModel get _model => createSquareModel();

  @override
  Future<AppConfig> readConfig() async => config;

  @override
  Future<void> saveConfig(AppConfig next) async {
    config = next;
    savedConfigs.add(next);
  }

  Future<GeoModel?> pickAndLoadGeoJson() async => _model;

  Future<GeoModel> loadBundledGeoJson(String assetPath) async => _model;

  @override
  Future<XFile?> pickGeoJsonFile() async {
    return XFile.fromData(
      utf8.encode(squareGeoJsonFixture),
      name: 'test_square.geojson',
      mimeType: 'application/geo+json',
      path: 'test_square.geojson',
    );
  }

  @override
  Future<XFile?> pickQrImageFile() async {
    return XFile.fromData(
      Uint8List.fromList(const <int>[0]),
      name: 'qr.png',
      mimeType: 'image/png',
      path: 'qr.png',
    );
  }
}

class FakeEventLogger extends EventLogger {
  final List<StateSnapshot> stateChanges = <StateSnapshot>[];

  @override
  Future<String> logStateChange(StateSnapshot snapshot) async {
    stateChanges.add(snapshot);
    return snapshot.status.name;
  }

  @override
  Future<String> logLocationFix(LocationFix fix) async {
    return 'logged';
  }
}

class FakeLocationService implements LocationService {
  FakeLocationService();

  final StreamController<LocationFix> _controller =
      StreamController<LocationFix>.broadcast();

  bool hasStarted = false;
  bool hasStopped = false;

  @override
  Stream<LocationFix> get stream => _controller.stream;

  @override
  Future<LocationServiceStartResult> start(AppConfig config) async {
    hasStarted = true;
    return const LocationServiceStartResult.started();
  }

  @override
  Future<void> stop() async {
    hasStopped = true;
  }

  void add(LocationFix fix) {
    _controller.add(fix);
  }
}

class FakeCompassService implements CompassService {
  final StreamController<double?> _controller =
      StreamController<double?>.broadcast();

  @override
  Stream<double?> get headings => _controller.stream;

  void add(double? heading) => _controller.add(heading);

  void addError(Object error) => _controller.addError(error);

  Future<void> dispose() => _controller.close();
}

class RecordingAlarmVolumeClient implements AlarmVolumeClient {
  RecordingAlarmVolumeClient({
    this.states = const [
      AlarmVolumeState(current: 10, max: 10, percent: 1),
    ],
    this.throwOnCheck = false,
    this.openResult = true,
  });

  final List<AlarmVolumeState> states;
  final bool throwOnCheck;
  final bool openResult;
  final List<String> calls = <String>[];
  int checkCount = 0;
  int openSettingsCount = 0;

  @override
  Future<AlarmVolumeState> getAlarmVolumeState() async {
    calls.add('getAlarmVolumeState');
    checkCount += 1;
    if (throwOnCheck) {
      throw StateError('volume unavailable');
    }
    final index = (checkCount - 1).clamp(0, states.length - 1);
    return states[index];
  }

  @override
  Future<bool> openSoundSettings() async {
    calls.add('openSoundSettings');
    openSettingsCount += 1;
    return openResult;
  }
}

class RecordingSnoozeReminderClient implements SnoozeReminderClient {
  RecordingSnoozeReminderClient({
    this.alarmKitSupported = true,
    this.prepareResult = true,
    this.scheduleMethod = 'AlarmKit',
    this.throwOnSupportsAlarmKit = false,
    this.throwOnSchedule = false,
    this.onCall,
  });

  final bool alarmKitSupported;
  final bool prepareResult;
  final String? scheduleMethod;
  final bool throwOnSupportsAlarmKit;
  final bool throwOnSchedule;
  final void Function(String method)? onCall;
  final List<String> calls = <String>[];
  final List<int> scheduledDurations = <int>[];

  @override
  Future<bool> supportsAlarmKit() async {
    calls.add('supportsAlarmKit');
    onCall?.call('supportsAlarmKit');
    if (throwOnSupportsAlarmKit) {
      throw StateError('supportsAlarmKit unavailable');
    }
    return alarmKitSupported;
  }

  @override
  Future<bool> prepareSnooze() async {
    calls.add('prepareSnooze');
    onCall?.call('prepareSnooze');
    return prepareResult;
  }

  @override
  Future<String?> scheduleSnooze({int durationSeconds = 60}) async {
    calls.add('scheduleSnooze');
    scheduledDurations.add(durationSeconds);
    onCall?.call('scheduleSnooze');
    if (throwOnSchedule) {
      throw StateError('scheduleSnooze failed');
    }
    return scheduleMethod;
  }

  @override
  Future<void> cancelSnooze() async {
    calls.add('cancelSnooze');
    onCall?.call('cancelSnooze');
  }
}

AppController buildTestController({
  bool hasGeoJson = false,
  AppConfig? config,
  Notifier? notifier,
  StateSnapshot? snapshot,
  bool? developerMode,
  MonitoringPermissionState? permissionState,
  PermissionCoordinator? permissionCoordinator,
  QrImageAnalyzer? qrImageAnalyzer,
  AlarmVolumeClient? alarmVolumeClient,
  SnoozeReminderClient? snoozeReminderClient,
  CompassService? compassService,
  bool? isAndroid,
  bool? isIOS,
}) {
  final effectiveConfig = config ?? createTestConfig();
  final stateMachine = StateMachine(config: effectiveConfig);
  final fileManager = FakeFileManager(config: effectiveConfig);
  final controller = AppController(
    stateMachine: stateMachine,
    locationService: FakeLocationService(),
    fileManager: fileManager,
    logger: FakeEventLogger(),
    notifier: notifier ??
        Notifier(
          notificationsClient: FakeLocalNotificationsClient(),
          alarmPlayer: FakeAlarmPlayer(),
          vibrationPlayer: FakeVibrationPlayer(),
        ),
    permissionCoordinator: permissionCoordinator,
    qrImageAnalyzer: qrImageAnalyzer,
    alarmVolumeClient: alarmVolumeClient,
    snoozeReminderClient: snoozeReminderClient,
    compassService: compassService,
    isAndroid: isAndroid,
    isIOS: isIOS,
  );

  GeoModel? geoModel;
  AreaIndex? areaIndex;
  if (hasGeoJson) {
    geoModel = createSquareModel();
    areaIndex = AreaIndex.build(geoModel.polygons);
  }

  controller.debugSeed(
    config: effectiveConfig,
    geoJson: geoModel,
    areaIndex: areaIndex,
    snapshot: snapshot,
    developerMode: developerMode,
    permissionState: permissionState ??
        const MonitoringPermissionState(
          notificationStatus: PermissionStatus.granted,
          locationWhenInUseStatus: PermissionStatus.granted,
          locationAlwaysStatus: PermissionStatus.granted,
          locationServicesEnabled: true,
        ),
  );

  return controller;
}

const String squareGeoJsonFixture = '''
{
  "type": "FeatureCollection",
  "features": [
    {
      "type": "Feature",
      "properties": {"name": "Test Area"},
      "geometry": {
        "type": "Polygon",
        "coordinates": [[[0,0],[1,0],[1,1],[0,1],[0,0]]]
      }
    }
  ]
}
''';
