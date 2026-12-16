import 'dart:async';
import 'dart:io';

import 'package:geolocator/geolocator.dart';

import '../io/config.dart';

/// 位置情報のスナップショットを表すクラス。
class LocationFix {
  const LocationFix({
    required this.latitude,
    required this.longitude,
    required this.timestamp,
    this.accuracyMeters,
    this.monitoringElapsed,
  });

  final double latitude;
  final double longitude;
  final DateTime timestamp;
  final double? accuracyMeters;
  final Duration? monitoringElapsed;
}

/// 位置情報サービスへの抽象インターフェース。
///
/// プラットフォーム固有の実装はこのインターフェースを実装します。
abstract class LocationService {
  Stream<LocationFix> get stream;
  Future<LocationServiceStartResult> start(AppConfig config);
  Future<void> stop();
}

/// Foreground-only fixes while a course is loaded, before race monitoring.
abstract interface class StandbyLocationService implements LocationService {
  Stream<LocationFix> standbyFixes();
}

enum LocationServiceStartStatus {
  started,
  servicesDisabled,
  permissionMissing,
  error,
}

class LocationServiceStartResult {
  const LocationServiceStartResult({
    required this.status,
    this.message,
  });

  const LocationServiceStartResult.started()
      : status = LocationServiceStartStatus.started,
        message = null;

  final LocationServiceStartStatus status;
  final String? message;
}

class LocationSettingsFactory {
  const LocationSettingsFactory();

  LocationSettings buildStreamSettings({
    required RuntimePlatform runtimePlatform,
    required Duration interval,
  }) {
    if (runtimePlatform.isAndroid) {
      return AndroidSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 0,
        intervalDuration: interval,
        forceLocationManager: false,
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'ARGUSが位置情報を監視中です',
          notificationText: '画面を消しても位置情報の追跡は継続されます。',
          notificationChannelName: 'ARGUSバックグラウンド監視',
          enableWakeLock: true,
          setOngoing: true,
        ),
      );
    }
    if (runtimePlatform.isApple) {
      return AppleSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 0,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
        allowBackgroundLocationUpdates: true,
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.best,
      distanceFilter: 0,
    );
  }
}

// coverage:ignore-start
/// Geolocatorパッケージを使用した位置情報サービスの実装。
class GeolocatorLocationService implements StandbyLocationService {
  GeolocatorLocationService({
    RuntimePlatform? runtimePlatform,
    LocationSettingsFactory? settingsFactory,
  })  : _runtimePlatform = runtimePlatform ?? RuntimePlatform.current(),
        _settingsFactory = settingsFactory ?? const LocationSettingsFactory();

  final RuntimePlatform _runtimePlatform;
  final LocationSettingsFactory _settingsFactory;

  final StreamController<LocationFix> _controller =
      StreamController<LocationFix>.broadcast();
  StreamSubscription<Position>? _subscription;
  DateTime? _startedAt;
  Stopwatch? _monitoringStopwatch;

  @override
  Stream<LocationFix> get stream => _controller.stream;

  @override
  Stream<LocationFix> standbyFixes() {
    // No foreground service, background updates or wake lock during standby.
    final settings = _runtimePlatform.isApple
        ? AppleSettings(
            accuracy: LocationAccuracy.best,
            allowBackgroundLocationUpdates: false)
        : _runtimePlatform.isAndroid
            ? AndroidSettings(
                accuracy: LocationAccuracy.best,
                intervalDuration: const Duration(seconds: 1))
            : const LocationSettings(accuracy: LocationAccuracy.best);
    return Geolocator.getPositionStream(locationSettings: settings).map(
      (p) => LocationFix(
          latitude: p.latitude,
          longitude: p.longitude,
          timestamp: p.timestamp,
          accuracyMeters: p.accuracy),
    );
  }

  @override
  Future<LocationServiceStartResult> start(AppConfig config) async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      return const LocationServiceStartResult(
        status: LocationServiceStartStatus.servicesDisabled,
        message: '端末の位置情報サービスが無効です。',
      );
    }

    final permission = await Geolocator.checkPermission();
    if (permission != LocationPermission.always) {
      return const LocationServiceStartResult(
        status: LocationServiceStartStatus.permissionMissing,
        message: '位置情報を「常に許可」にしてください。',
      );
    }

    final normalizedConfig = config.normalized();
    final interval =
        Duration(seconds: normalizedConfig.effectiveFastSampleIntervalS);

    final settings = _settingsFactory.buildStreamSettings(
      runtimePlatform: _runtimePlatform,
      interval: interval,
    );
    try {
      await _subscription?.cancel();
      _startedAt = DateTime.now();
      _monitoringStopwatch = Stopwatch()..start();
      _subscription = Geolocator.getPositionStream(
        locationSettings: settings,
      ).listen(_emitPosition);
      return const LocationServiceStartResult.started();
    } catch (e) {
      return LocationServiceStartResult(
        status: LocationServiceStartStatus.error,
        message: e.toString(),
      );
    }
  }

  @override
  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
    _monitoringStopwatch?.stop();
    _monitoringStopwatch = null;
    _startedAt = null;
  }

  void _emitPosition(Position position) {
    final startedAt = _startedAt;
    final stopwatch = _monitoringStopwatch;
    if (startedAt == null ||
        stopwatch == null ||
        position.timestamp.isBefore(startedAt)) {
      return;
    }
    _controller.add(
      LocationFix(
        latitude: position.latitude,
        longitude: position.longitude,
        accuracyMeters: position.accuracy,
        timestamp: position.timestamp,
        monitoringElapsed: stopwatch.elapsed,
      ),
    );
  }
}
// coverage:ignore-end

class RuntimePlatform {
  const RuntimePlatform({
    required this.isAndroid,
    required this.isIOS,
    required this.isMacOS,
  });

  factory RuntimePlatform.current() {
    return RuntimePlatform(
      isAndroid: Platform.isAndroid,
      isIOS: Platform.isIOS,
      isMacOS: Platform.isMacOS,
    );
  }

  final bool isAndroid;
  final bool isIOS;
  final bool isMacOS;

  bool get isApple => isIOS || isMacOS;
}

class FakeLocationService implements LocationService {
  FakeLocationService(this._stream);

  final Stream<LocationFix> _stream;

  @override
  Stream<LocationFix> get stream => _stream;

  @override
  Future<LocationServiceStartResult> start(AppConfig config) async {
    return const LocationServiceStartResult.started();
  }

  @override
  Future<void> stop() async {}
}
