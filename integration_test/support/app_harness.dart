import 'dart:async';
import 'dart:convert';

import 'package:argus/app_controller.dart';
import 'package:argus/geo/area_index.dart';
import 'package:argus/geo/geo_model.dart';
import 'package:argus/io/config.dart';
import 'package:argus/io/file_manager.dart';
import 'package:argus/io/logger.dart';
import 'package:argus/main.dart';
import 'package:argus/platform/location_service.dart';
import 'package:argus/platform/compass_service.dart';
import 'package:argus/platform/notifier.dart';
import 'package:argus/platform/permission_coordinator.dart';
import 'package:argus/state_machine/state.dart';
import 'package:argus/state_machine/state_machine.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../test/support/test_doubles.dart' as shared;

class HarnessBuilder {
  const HarnessBuilder._();

  static AppConfig createConfig() {
    return shared.createTestConfig();
  }

  static GeoModel createSquareModel() {
    return shared.createSquareModel();
  }

  static AppController buildController({
    bool hasGeoJson = false,
    bool? developerMode,
    StateSnapshot? snapshot,
    MonitoringPermissionState? permissionState,
    PermissionCoordinator? permissionCoordinator,
    LocationService? locationService,
    CompassService? compassService,
    FileManager? fileManager,
  }) {
    final config = createConfig();
    final stateMachine = StateMachine(config: config);
    final files = fileManager ?? HarnessFileManager(config: config);
    final controller = AppController(
      stateMachine: stateMachine,
      locationService: locationService ?? HarnessLocationService(),
      fileManager: files,
      logger: HarnessEventLogger(),
      notifier: Notifier(
        notificationsClient: HarnessLocalNotificationsClient(),
        alarmPlayer: HarnessAlarmPlayer(),
        vibrationPlayer: HarnessVibrationPlayer(),
      ),
      permissionCoordinator: permissionCoordinator,
      compassService: compassService,
      snoozeReminderClient: const HarnessSnoozeReminderClient(),
    );

    GeoModel? geoModel;
    AreaIndex? areaIndex;
    if (hasGeoJson) {
      geoModel = createSquareModel();
      areaIndex = AreaIndex.build(geoModel.polygons);
    }

    controller.debugSeed(
      config: config,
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

  static Widget buildApp(AppController controller) {
    return ArgusApp(controller: controller);
  }
}

class HarnessFileManager extends FileManager {
  HarnessFileManager({required this.config});

  final AppConfig config;

  @override
  Future<AppConfig> readConfig() async => config;

  @override
  Future<XFile?> pickGeoJsonFile() async {
    return XFile.fromData(
      utf8.encode(shared.squareGeoJsonFixture),
      name: 'integration_square.geojson',
      mimeType: 'application/geo+json',
    );
  }
}

class HarnessEventLogger extends EventLogger {
  @override
  Future<String> logLocationFix(LocationFix fix) async => 'logged';

  @override
  Future<String> logStateChange(StateSnapshot snapshot) async =>
      snapshot.status.name;
}

class HarnessLocationService implements LocationService {
  final StreamController<LocationFix> _controller =
      StreamController<LocationFix>.broadcast();

  @override
  Stream<LocationFix> get stream => _controller.stream;

  @override
  Future<LocationServiceStartResult> start(AppConfig config) async {
    return const LocationServiceStartResult.started();
  }

  @override
  Future<void> stop() async {}
}

class HarnessLocalNotificationsClient implements LocalNotificationsClient {
  @override
  Future<void> cancel(int id) async {}

  @override
  Future<void> ensureAndroidChannel(AndroidNotificationChannel channel) async {}

  @override
  Future<void> initialize(InitializationSettings settings) async {}

  @override
  Future<void> show(
    int id,
    String? title,
    String? body,
    NotificationDetails details,
  ) async {}
}

class HarnessAlarmPlayer implements AlarmPlayer {
  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}
}

class HarnessVibrationPlayer implements VibrationPlayer {
  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}
}

class HarnessSnoozeReminderClient implements SnoozeReminderClient {
  const HarnessSnoozeReminderClient();

  @override
  Future<bool> supportsAlarmKit() async => true;

  @override
  Future<bool> prepareSnooze() async => true;

  @override
  Future<String?> scheduleSnooze({int durationSeconds = 60}) async =>
      'AlarmKit';

  @override
  Future<void> cancelSnooze() async {}
}

class HarnessPermissionGateway implements PermissionGateway {
  const HarnessPermissionGateway({
    this.notificationStatusValue = PermissionStatus.granted,
    this.locationWhenInUseStatusValue = PermissionStatus.granted,
    this.locationAlwaysStatusValue = PermissionStatus.granted,
    this.cameraStatusValue = PermissionStatus.granted,
  });

  final PermissionStatus notificationStatusValue;
  final PermissionStatus locationWhenInUseStatusValue;
  final PermissionStatus locationAlwaysStatusValue;
  final PermissionStatus cameraStatusValue;

  @override
  Future<PermissionStatus> cameraStatus() async => cameraStatusValue;

  @override
  Future<PermissionStatus> locationAlwaysStatus() async =>
      locationAlwaysStatusValue;

  @override
  Future<PermissionStatus> locationWhenInUseStatus() async =>
      locationWhenInUseStatusValue;

  @override
  Future<PermissionStatus> notificationStatus() async =>
      notificationStatusValue;

  @override
  Future<PermissionStatus> requestCamera() async => cameraStatusValue;

  @override
  Future<PermissionStatus> requestLocationAlways() async =>
      locationAlwaysStatusValue;

  @override
  Future<PermissionStatus> requestLocationWhenInUse() async =>
      locationWhenInUseStatusValue;

  @override
  Future<PermissionStatus> requestNotification() async =>
      notificationStatusValue;
}

class HarnessPermissionCoordinator extends PermissionCoordinator {
  HarnessPermissionCoordinator({
    PermissionGateway? gateway,
    bool locationServicesEnabled = true,
  }) : super(
          gateway: gateway ?? const HarnessPermissionGateway(),
          openSettings: () async => true,
          openLocationSettings: () async => true,
          locationServicesEnabled: () async => locationServicesEnabled,
        );
}
