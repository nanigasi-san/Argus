import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, compute, kIsWeb;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path_provider/path_provider.dart';

import 'geo/area_index.dart';
import 'geo/geo_model.dart';
import 'geo/geojson_validation_messages.dart';
import 'geo/geojson_validator.dart';
import 'io/config.dart';
import 'io/file_manager.dart';
import 'io/file_picker_cancellation.dart';
import 'io/log_entry.dart';
import 'io/logger.dart';
import 'platform/location_service.dart';
import 'platform/compass_service.dart';
import 'platform/notifier.dart';
import 'platform/permission_coordinator.dart';
import 'qr/geojson_qr_codec.dart';
import 'state_machine/state.dart';
import 'state_machine/state_machine.dart';

typedef QrImageAnalyzer = Future<String?> Function(String imagePath);

const double minRequiredAlarmVolumePercent = 0.5;

class CompassState {
  const CompassState({
    required this.headingDeg,
    required this.available,
  });

  const CompassState.unavailable()
      : headingDeg = null,
        available = false;

  final double? headingDeg;
  final bool available;

  @override
  bool operator ==(Object other) {
    return other is CompassState &&
        other.headingDeg == headingDeg &&
        other.available == available;
  }

  @override
  int get hashCode => Object.hash(headingDeg, available);
}

class _ValidatedGeoJson {
  const _ValidatedGeoJson({
    required this.validation,
    required this.areaIndex,
  });

  final GeoJsonValidationResult validation;
  final AreaIndex? areaIndex;
}

class _DecodedValidatedQr {
  const _DecodedValidatedQr({
    required this.decoded,
    required this.validation,
    required this.areaIndex,
  });

  final DecodedGeoJson decoded;
  final GeoJsonValidationResult validation;
  final AreaIndex? areaIndex;
}

_ValidatedGeoJson _validateGeoJsonInBackground(String raw) {
  final validation = const GeoJsonValidator().validate(raw);
  final model = validation.model;
  return _ValidatedGeoJson(
    validation: validation,
    areaIndex: validation.validForPhone && model != null
        ? AreaIndex.build(model.polygons)
        : null,
  );
}

Future<_DecodedValidatedQr> _decodeAndValidateQrInBackground(
  String qrText,
) async {
  final decoded = await _decodeGeoJsonQrText(qrText);
  final validated = _validateGeoJsonInBackground(decoded.geoJson);
  return _DecodedValidatedQr(
    decoded: decoded,
    validation: validated.validation,
    areaIndex: validated.areaIndex,
  );
}

/// アプリケーション全体の状態と動作を管理するコントローラ。
///
/// 位置情報の監視、GeoJSONの読み込み、設定管理、ログ記録などを統合的に処理します。
/// ChangeNotifierを継承しており、状態変更時にUIに通知します。
class AppController extends ChangeNotifier {
  AppController({
    required this.stateMachine,
    required this.locationService,
    required this.fileManager,
    required this.logger,
    required this.notifier,
    PermissionCoordinator? permissionCoordinator,
    QrImageAnalyzer? qrImageAnalyzer,
    AlarmVolumeClient? alarmVolumeClient,
    SnoozeReminderClient? snoozeReminderClient,
    CompassService? compassService,
    bool? isAndroid,
    bool? isIOS,
  })  : permissionCoordinator =
            permissionCoordinator ?? PermissionCoordinator(),
        _qrImageAnalyzer = qrImageAnalyzer ?? _defaultQrImageAnalyzer,
        alarmVolumeClient =
            alarmVolumeClient ?? const MethodChannelAlarmClient(),
        snoozeReminderClient =
            snoozeReminderClient ?? const MethodChannelAlarmClient(),
        compassService = compassService ?? const FlutterCompassService(),
        _isAndroidOverride = isAndroid,
        _isIOSOverride = isIOS;

  final PermissionCoordinator permissionCoordinator;
  final QrImageAnalyzer _qrImageAnalyzer;
  final AlarmVolumeClient alarmVolumeClient;
  final SnoozeReminderClient snoozeReminderClient;
  final CompassService compassService;
  final bool? _isAndroidOverride;
  final bool? _isIOSOverride;

  final StateMachine stateMachine;
  final LocationService locationService;
  final FileManager fileManager;
  final EventLogger logger;
  final Notifier notifier;

  AppConfig? _config;
  GeoModel _geoModel = GeoModel.empty();
  GeoJsonValidationResult? _geoJsonValidation;
  bool _developerMode = false;
  bool _navigationEnabled = true;
  AreaIndex _areaIndex = AreaIndex.empty();
  StateSnapshot _snapshot = StateSnapshot(
    status: LocationStateStatus.waitGeoJson,
    timestamp: DateTime.fromMillisecondsSinceEpoch(0),
    notes: 'Booting',
  );
  StreamSubscription<LocationFix>? _subscription;
  StreamSubscription<double?>? _compassSubscription;
  final ValueNotifier<CompassState> _compassNotifier =
      ValueNotifier<CompassState>(const CompassState.unavailable());
  final Stopwatch _compassThrottleClock = Stopwatch();
  Timer? _compassTrailingTimer;
  CompassState? _pendingCompassState;
  int _geoJsonLoadId = 0;
  static const double _compassMinDeltaDeg = 1.0;
  static const Duration _compassThrottleDuration = Duration(milliseconds: 50);
  static const double _compassImmediateJumpDeg = 15.0;
  static const int _geoJsonIsolateThresholdBytes = 4096;
  static const Duration forgottenMonitoringReminderDelay = Duration(hours: 3);
  Stopwatch? _monitoringElapsedClock;
  bool _forgottenReminderSent = false;
  String? _lastErrorMessage;
  String? _geoJsonFileName;
  String? _tempGeoJsonFilePath;
  bool get _isIOS => _isIOSOverride ?? (!kIsWeb && Platform.isIOS);
  bool _recommendIOS26 = false;
  DateTime? _snoozeDeadline;
  bool _snoozeDue = false;
  int _snoozeGeneration = 0;
  bool _resumingSnooze = false;
  bool _usesSystemAlarm = false;
  Timer? _alarmSnoozeTimer;
  bool _isAlarmSnoozed = false;
  int _monitoringRunId = 0;
  bool _isDisposed = false;
  final List<AppLogEntry> _logs = <AppLogEntry>[];
  MonitoringPermissionState _monitoringPermissionState =
      const MonitoringPermissionState.unknown();

  StateSnapshot get snapshot => _snapshot;
  AppConfig? get config => _config;
  bool get geoJsonLoaded => _geoModel.hasGeometry;
  bool get isMonitoring => _subscription != null;
  GeoModel get geoModel => _geoModel;
  GeoJsonValidationResult? get geoJsonValidation => _geoJsonValidation;
  String? get lastErrorMessage => _lastErrorMessage;
  String? get geoJsonFileName => _geoJsonFileName;
  List<AppLogEntry> get logs => List.unmodifiable(_logs);
  bool get developerMode => _developerMode;
  bool get navigationEnabled => _navigationEnabled;
  bool get isAlarmSnoozed => _isAlarmSnoozed;
  int get alarmSnoozeSeconds =>
      _config?.alarmSnoozeSeconds ?? AppConfig.defaultAlarmSnoozeSeconds;
  bool get canSnoozeAlarm =>
      _snapshot.status == LocationStateStatus.outer && !_isAlarmSnoozed;
  bool get isAlarmPreviewPlaying => notifier.isAlarmPreviewPlaying;
  ValueListenable<CompassState> get compassListenable => _compassNotifier;
  double? get compassHeadingDeg => _compassNotifier.value.headingDeg;
  bool get compassAvailable => _compassNotifier.value.available;
  bool get canPreviewAlarm =>
      _subscription == null && _snapshot.status != LocationStateStatus.outer;
  MonitoringPermissionState get monitoringPermissionState =>
      _monitoringPermissionState;
  bool get isIOS => _isIOS;
  bool get recommendIOS26 => _recommendIOS26;
  bool get _isAndroid => _isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
  bool get canStartMonitoring =>
      geoJsonLoaded && _monitoringPermissionState.canStartMonitoring;
  bool get shouldShowPermissionSetupCard =>
      _monitoringPermissionState.hasIncompletePermissions;

  /// アプリケーションを初期化します。
  ///
  /// 権限状態の確認、設定ファイルの読み込み、状態マシンの初期化を行います。
  Future<void> initialize() async {
    final configFuture = _config != null
        ? Future<AppConfig>.value(_config!)
        : fileManager.readConfig();
    final results = await Future.wait<Object?>(<Future<Object?>>[
      notifier.initialize(),
      permissionCoordinator.refreshMonitoringPermissionState(),
      configFuture,
    ]);
    _monitoringPermissionState = results[1]! as MonitoringPermissionState;
    _config = (results[2]! as AppConfig).normalized();
    stateMachine.updateConfig(_config!);

    if (_isIOS) {
      await _cancelSnoozeReminder();
      try {
        _recommendIOS26 = !(await snoozeReminderClient.supportsAlarmKit());
      } catch (error) {
        _recommendIOS26 = false;
        _logWarning('ALERT', 'AlarmKit capability check failed: $error');
      }
    }
    // アラーム音量を設定
    notifier.setAlarmVolume(_config!.alarmVolume);

    _snapshot = _snapshot.copyWith(
      status: geoJsonLoaded
          ? LocationStateStatus.waitStart
          : LocationStateStatus.waitGeoJson,
      timestamp: DateTime.now(),
      geoJsonLoaded: geoJsonLoaded,
      notes: geoJsonLoaded
          ? 'Ready to monitor'
          : 'Load GeoJSON to start monitoring',
    );
    _logInfo(
      'APP',
      geoJsonLoaded
          ? 'Initialized with bundled GeoJSON.'
          : 'Initialization completed. Waiting for GeoJSON.',
      timestamp: _snapshot.timestamp,
    );
    notifyListeners();
  }

  /// エラーメッセージをクリアします。
  void clearError() {
    if (_lastErrorMessage != null) {
      _lastErrorMessage = null;
      notifyListeners();
    }
  }

  bool _standbyRequested = false;
  bool _foreground = true;
  StreamSubscription<LocationFix>? _standby;
  LocationFix? _latestFix;

  void _syncStandby() {
    final service = locationService;
    if (!_standbyRequested ||
        !_foreground ||
        _isDisposed ||
        !canStartMonitoring ||
        isMonitoring ||
        service is! StandbyLocationService) {
      unawaited(_cancelStandby());
      return;
    }
    if (_standby != null) return;
    try {
      _standby = service.standbyFixes().listen(
            (fix) => _latestFix = fix,
            onError: (Object error) {
              _latestFix = null;
              _logWarning('GPS', 'Standby location unavailable: $error');
            },
            onDone: () => _standby = null,
          );
    } catch (error) {
      _logWarning('GPS', 'Standby location unavailable: $error');
    }
  }

  Future<void> _cancelStandby() async {
    final subscription = _standby;
    _standby = null;
    _latestFix = null;
    await subscription?.cancel();
  }

  Future<void> handleAppPaused() async {
    _foreground = false;
    await Future.wait<void>(<Future<void>>[
      _cancelStandby(),
      _syncCompassAsync(),
    ]);
  }

  Future<void> startMonitoring() async {
    if (isAlarmPreviewPlaying) {
      await stopAlarmPreview();
    }
    if (_config == null || !geoJsonLoaded) {
      return;
    }
    _monitoringPermissionState =
        await permissionCoordinator.refreshMonitoringPermissionState();
    if (!_monitoringPermissionState.canStartMonitoring) {
      await _cancelStandby();
      _lastErrorMessage = _monitoringPermissionState.monitoringBlockedMessage;
      _logWarning('APP', _lastErrorMessage!);
      notifyListeners();
      return;
    }

    if (_isIOS && !_recommendIOS26) {
      try {
        final allowed = await snoozeReminderClient.prepareSnooze();
        if (!allowed) {
          _logWarning('ALERT', 'AlarmKit disabled. Using local notifications.');
        }
      } catch (error) {
        _logWarning('ALERT', 'AlarmKit permission failed: $error');
      }
    }
    final initial = _latestFix;
    _standbyRequested = false;
    await _cancelStandby();
    final result = await locationService.start(_config!);
    if (result.status != LocationServiceStartStatus.started) {
      _standbyRequested = true;
      _syncStandby();
      _lastErrorMessage = result.message ?? '位置情報の監視を開始できませんでした。';
      _logError('APP', _lastErrorMessage!);
      notifyListeners();
      return;
    }

    stateMachine.resetMonitoring();
    await _subscription?.cancel();
    final runId = ++_monitoringRunId;
    final subscription = locationService.stream.listen(
      (fix) => unawaited(_handleFix(fix, runId)),
    );
    _subscription = subscription;
    _syncCompass();
    _startForgottenMonitoringReminder();
    await notifier.showMonitoringNotification();
    _lastErrorMessage = null;
    _logInfo('APP', 'Monitoring started.');
    // A standby fix must not advance the race's hysteresis clock.
    if (initial != null) {
      final age = DateTime.now().difference(initial.timestamp);
      if (!age.isNegative && age <= const Duration(seconds: 2)) {
        // Buffer live fixes while the initial fix is being logged.
        subscription.pause();
        try {
          await _handleFix(
              LocationFix(
                latitude: initial.latitude,
                longitude: initial.longitude,
                timestamp: initial.timestamp,
                accuracyMeters: initial.accuracyMeters,
                monitoringElapsed: Duration.zero,
              ),
              runId);
        } finally {
          subscription.resume();
        }
      }
    }
    notifyListeners();
  }

  Future<bool> canStartWithCurrentAlarmVolume() async {
    if (!_isAndroid && !_isIOS) {
      return true;
    }

    try {
      final volumeState = await alarmVolumeClient.getAlarmVolumeState();
      return volumeState.percent >= minRequiredAlarmVolumePercent;
    } catch (error) {
      _logWarning('APP', 'Failed to check alarm volume: $error');
      return true;
    }
  }

  Future<bool> openAlarmSoundSettings() async {
    try {
      return await alarmVolumeClient.openSoundSettings();
    } catch (error) {
      _logWarning('APP', 'Failed to open sound settings: $error');
      return false;
    }
  }

  Future<bool> startAlarmPreview(double volume) async {
    if (!canPreviewAlarm) {
      return false;
    }

    try {
      notifier.setAlarmVolume(volume);
      await notifier.startAlarmPreview();
      _logInfo('ALERT', 'Alarm preview started.');
      notifyListeners();
      return notifier.isAlarmPreviewPlaying;
    } catch (error) {
      notifier.setAlarmVolume(
        _config?.alarmVolume ?? AppConfig.defaultAlarmVolume,
      );
      _logWarning('ALERT', 'Failed to start alarm preview: $error');
      notifyListeners();
      return false;
    }
  }

  Future<void> stopAlarmPreview() async {
    final wasPlaying = notifier.isAlarmPreviewPlaying;
    await notifier.stopAlarmPreview();
    notifier.setAlarmVolume(
      _config?.alarmVolume ?? AppConfig.defaultAlarmVolume,
    );
    if (wasPlaying) {
      _logInfo('ALERT', 'Alarm preview stopped.');
    }
    notifyListeners();
  }

  /// 位置情報の監視を停止します。
  Future<void> stopMonitoring() async {
    _monitoringRunId += 1;
    _clearAlarmSnooze();
    final hadForgottenReminder = _clearForgottenMonitoringReminder();
    _standbyRequested = false;
    await _cancelStandby();
    await notifier.dismissMonitoringNotification();
    if (hadForgottenReminder) {
      await notifier.dismissForgottenMonitoringReminder();
    }
    await notifier.dismissOuterAlert();
    await _subscription?.cancel();
    _subscription = null;
    await _syncCompassAsync();
    await locationService.stop();
    stateMachine.updateGeometry(_geoModel, _areaIndex);
    _snapshot = StateSnapshot(
      status: geoJsonLoaded
          ? LocationStateStatus.waitStart
          : LocationStateStatus.waitGeoJson,
      timestamp: DateTime.now(),
      geoJsonLoaded: geoJsonLoaded,
      notes: geoJsonLoaded
          ? 'Monitoring stopped. Ready to restart.'
          : 'Monitoring stopped. Load GeoJSON to start monitoring.',
    );
    _logInfo('APP', 'Monitoring stopped.');
    notifyListeners();
  }

  Future<void> handleAppTermination() async {
    _monitoringRunId += 1;
    _clearAlarmSnooze();
    final hadForgottenReminder = _clearForgottenMonitoringReminder();
    _standbyRequested = false;
    await _cancelStandby();
    if (isAlarmPreviewPlaying) {
      await stopAlarmPreview();
    }
    await notifier.dismissMonitoringNotification();
    if (hadForgottenReminder) {
      await notifier.dismissForgottenMonitoringReminder();
    }
    await notifier.dismissOuterAlert();
    await _subscription?.cancel();
    _subscription = null;
    await _stopCompass();
    await locationService.stop();
    await cleanupTempGeoJsonFile();
    _logInfo('APP', 'Application terminated. Monitoring and alert stopped.');
  }

  Future<void> handleAppResumed() async {
    _foreground = true;
    _syncCompass();
    if (isMonitoring &&
        !_forgottenReminderSent &&
        (_monitoringElapsedClock?.elapsed ?? Duration.zero) >=
            forgottenMonitoringReminderDelay) {
      unawaited(_triggerForgottenMonitoringReminder(_monitoringRunId));
    }
    await refreshMonitoringPermissionState();
    if (!_foreground || _isDisposed) return;
    if (_isAlarmSnoozed) {
      await _checkSnoozeDeadline();
      return;
    }
    if (_snapshot.status != LocationStateStatus.outer) {
      return;
    }
    try {
      await notifier.reassertAlarm();
      _logInfo('ALERT', 'Alarm playback reasserted after app resume.');
    } catch (error) {
      _logWarning('ALERT', 'Failed to reassert alarm after app resume: $error');
    }
  }

  /// 開発者モードの有効/無効を切り替えます。
  ///
  /// 開発者モードが有効な場合、UIに詳細な状態情報が表示されます。
  void setDeveloperMode(bool enabled) {
    if (_developerMode == enabled) {
      return;
    }
    _developerMode = enabled;
    if (!enabled) {
      _logs.clear();
      logger.clear();
    }
    _syncCompass();
    if (enabled) {
      _logInfo('APP', 'Developer mode enabled.');
    }
    notifyListeners();
  }

  /// アプリケーション設定を更新します。
  ///
  /// 監視中の場合は一時停止してから設定を更新し、再開します。
  Future<void> updateConfig(AppConfig newConfig) async {
    if (_config == null) {
      return;
    }

    final wasMonitoring = _subscription != null;

    // 監視中であれば一時停止
    if (wasMonitoring) {
      await stopMonitoring();
    }

    // 設定を更新
    final normalizedConfig = newConfig.normalized();
    _config = normalizedConfig;
    stateMachine.updateConfig(normalizedConfig);

    // アラーム音量を設定
    notifier.setAlarmVolume(normalizedConfig.alarmVolume);

    // 設定をファイルに保存
    await fileManager.saveConfig(normalizedConfig);

    _logInfo(
      'APP',
      'Config updated: innerBuffer=${normalizedConfig.innerBufferM}m, '
          'polling=${normalizedConfig.effectiveFastSampleIntervalS}s, '
          'gpsThreshold=${normalizedConfig.gpsAccuracyBadMeters}m',
    );

    // 監視中だった場合は新しい設定で再開
    if (wasMonitoring && geoJsonLoaded) {
      await startMonitoring();
    }

    notifyListeners();
  }

  /// アラーム設定音量のみを更新して保存・反映します。
  Future<void> updateAlarmVolume(double alarmVolume) async {
    final currentConfig = _config;
    if (currentConfig == null) {
      return;
    }
    await updateConfig(
      AppConfig(
        innerBufferM: currentConfig.innerBufferM,
        leaveConfirmSamples: currentConfig.leaveConfirmSamples,
        leaveConfirmSeconds: currentConfig.leaveConfirmSeconds,
        gpsAccuracyBadMeters: currentConfig.gpsAccuracyBadMeters,
        sampleIntervalS: Map<String, int>.from(currentConfig.sampleIntervalS),
        alarmVolume: alarmVolume,
        alarmSnoozeSeconds: currentConfig.alarmSnoozeSeconds,
      ),
    );
  }

  /// ファイルピッカーからGeoJSONファイルを読み込みます。
  ///
  /// ファイルが正常に読み込まれた場合、状態マシンとエリアインデックスを更新します。
  /// エラーが発生した場合は、エラーメッセージを設定します。
  Future<void> reloadGeoJsonFromPicker() async {
    try {
      // ファイル名を取得するために、file_selectorを直接使用
      final file = await fileManager.pickGeoJsonFile();
      if (file == null) {
        // キャンセル時は何もしない（ログも出さない）
        return;
      }

      final loadId = ++_geoJsonLoadId;
      final raw = await file.readAsString();
      final validated = raw.length >= _geoJsonIsolateThresholdBytes
          ? await compute(_validateGeoJsonInBackground, raw)
          : _validateGeoJsonInBackground(raw);
      if (_isDisposed || loadId != _geoJsonLoadId) {
        return;
      }
      final validation = validated.validation;
      if (!validation.validForPhone) {
        throw FormatException(
            GeoJsonValidationMessages.describe(validation.errors.first));
      }
      final model = validation.model!;
      await stopMonitoring();
      if (_isDisposed || loadId != _geoJsonLoadId) {
        return;
      }

      _geoModel = model;
      _geoJsonValidation = validation;
      // ファイル名をpathから抽出し、拡張子を.geojsonに統一
      final extractedName = _extractFileName(file.path) ?? file.name;
      _geoJsonFileName = _normalizeToGeoJson(extractedName);
      _areaIndex = validated.areaIndex ?? AreaIndex.build(model.polygons);
      stateMachine.updateGeometry(_geoModel, _areaIndex);

      // waitStart状態に戻し、距離・方位角などの情報をクリア
      _snapshot = StateSnapshot(
        status: LocationStateStatus.waitStart,
        timestamp: DateTime.now(),
        geoJsonLoaded: true,
        distanceToBoundaryM: null,
        bearingToBoundaryDeg: null,
        nearestBoundaryPoint: null,
        notes: 'GeoJSON loaded',
      );
      // 新しいファイルをセットしたらナビゲーション表示を一旦オフ
      _navigationEnabled = false;
      _lastErrorMessage = null;
      _logInfo('APP', 'GeoJSON loaded.', timestamp: _snapshot.timestamp);
      _standbyRequested = true;
      _syncStandby();
      notifyListeners();
    } on FormatException catch (e) {
      _lastErrorMessage = 'Failed to parse GeoJSON: ${e.message}';
      _logError('APP', _lastErrorMessage!);
      notifyListeners();
    } catch (e) {
      // ファイルピッカーをキャンセルした場合などはエラーログを出さない
      if (isFilePickerCancellation(e)) {
        return;
      }
      _lastErrorMessage = 'Unable to open file: ${e.toString()}';
      _logError('APP', _lastErrorMessage!);
      notifyListeners();
    }
  }

  /// QRコードからGeoJSONを読み込みます。
  ///
  /// QRテキストからGeoJSONを復元し、一時ファイルとして保存してから
  /// 状態マシンとエリアインデックスを更新します。
  /// エラーが発生した場合は、エラーメッセージを設定します。
  Future<bool> reloadGeoJsonFromQr(String qrText) async {
    try {
      // QRテキストが対応スキームで始まることを確認
      if (!isSupportedGeoJsonQrText(qrText)) {
        _lastErrorMessage =
            'Invalid QR code format. Expected gjz1: or agz1: scheme.';
        _logError('APP', _lastErrorMessage!);
        notifyListeners();
        return false;
      }

      // QRテキストからGeoJSONを復元・検証・インデックス構築を別Isolateで一括実行
      final loadId = ++_geoJsonLoadId;
      final result = await compute(_decodeAndValidateQrInBackground, qrText);
      if (_isDisposed || loadId != _geoJsonLoadId) {
        return false;
      }
      final decoded = result.decoded;
      final restoredGeoJson = decoded.geoJson;
      final validation = result.validation;
      if (!validation.validForPhone) {
        throw FormatException(
            GeoJsonValidationMessages.describe(validation.errors.first));
      }
      final model = validation.model!;

      // 一時ディレクトリに保存
      final tempDir = await getTemporaryDirectory();
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final tempFile =
          File('${tempDir.path}/temp_geojson_${timestamp}_$loadId.geojson');
      await tempFile.writeAsString(restoredGeoJson);
      if (_isDisposed || loadId != _geoJsonLoadId) {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
        return false;
      }
      await stopMonitoring();
      if (_isDisposed || loadId != _geoJsonLoadId) {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
        return false;
      }

      // 既存の一時ファイルがあれば削除
      await cleanupTempGeoJsonFile();

      // 新しい一時ファイルパスを保存
      _tempGeoJsonFilePath = tempFile.path;

      _geoModel = model;
      _geoJsonValidation = validation;
      _geoJsonFileName = decoded.fileName ?? 'temp_geojson_$timestamp.geojson';
      _areaIndex = result.areaIndex ?? AreaIndex.build(model.polygons);
      stateMachine.updateGeometry(_geoModel, _areaIndex);

      // waitStart状態に戻し、距離・方位角などの情報をクリア
      _snapshot = StateSnapshot(
        status: LocationStateStatus.waitStart,
        timestamp: DateTime.now(),
        geoJsonLoaded: true,
        distanceToBoundaryM: null,
        bearingToBoundaryDeg: null,
        nearestBoundaryPoint: null,
        notes: 'GeoJSON loaded from QR code',
      );
      // 新しいファイルをセットしたらナビゲーション表示を一旦オフ
      _navigationEnabled = false;
      _lastErrorMessage = null;
      _logInfo('APP', 'GeoJSON loaded from QR code.',
          timestamp: _snapshot.timestamp);
      _standbyRequested = true;
      _syncStandby();
      notifyListeners();
      return true;
    } on GeoJsonQrException catch (e) {
      _lastErrorMessage = 'Failed to decode QR code: ${e.message}';
      _logError('APP', _lastErrorMessage!);
      notifyListeners();
      return false;
    } on FormatException catch (e) {
      _lastErrorMessage = 'Failed to parse GeoJSON: ${e.message}';
      _logError('APP', _lastErrorMessage!);
      notifyListeners();
      return false;
    } catch (e) {
      _lastErrorMessage =
          'Unable to load GeoJSON from QR code: ${e.toString()}';
      _logError('APP', _lastErrorMessage!);
      notifyListeners();
      return false;
    }
  }

  /// 画像からQRテキストを取り出す。スマホの監視範囲は変更しない。
  Future<String?> pickQrTextFromImage() async {
    try {
      final file = await fileManager.pickQrImageFile();
      if (file == null) return null;
      final qrText = await _qrImageAnalyzer(file.path);
      if (qrText == null || qrText.trim().isEmpty) {
        throw const FormatException('QRコード画像からQRコードを読み取れませんでした。');
      }
      return qrText;
    } catch (e) {
      if (isFilePickerCancellation(e)) {
        return null;
      }
      rethrow;
    }
  }

  /// QRコード画像ファイルからGeoJSONを読み込みます。
  Future<bool> reloadGeoJsonFromQrImagePicker() async {
    try {
      final qrText = await pickQrTextFromImage();
      if (qrText == null) return false;
      return await reloadGeoJsonFromQr(qrText);
    } on FormatException catch (e) {
      _lastErrorMessage = e.message;
      _logError('APP', _lastErrorMessage!);
      notifyListeners();
      return false;
    } catch (e) {
      if (isFilePickerCancellation(e)) {
        return false;
      }
      _lastErrorMessage =
          'Unable to load GeoJSON from QR image: ${e.toString()}';
      _logError('APP', _lastErrorMessage!);
      notifyListeners();
      return false;
    }
  }

  /// 一時GeoJSONファイルを削除します。
  ///
  /// アプリ終了時や新しいQRコードを読み込む際に呼び出されます。
  Future<void> cleanupTempGeoJsonFile() async {
    if (_tempGeoJsonFilePath != null) {
      try {
        final file = File(_tempGeoJsonFilePath!);
        if (await file.exists()) {
          await file.delete();
          _logInfo(
              'APP', 'Temporary GeoJSON file deleted: $_tempGeoJsonFilePath');
        }
      } catch (e) {
        // coverage:ignore-start
        // File.delete failures depend on the host filesystem and permissions.
        _logError('APP', 'Failed to delete temporary GeoJSON file: $e');
        // coverage:ignore-end
      }
      _tempGeoJsonFilePath = null;
    }
  }

  /// パスからファイル名を抽出します。
  String? _extractFileName(String path) {
    if (path.isEmpty) return null;
    // パスセパレータで分割して最後の要素（ファイル名）を取得
    final parts = path.split(RegExp(r'[/\\]'));
    final fileName = parts.last;
    // クエリパラメータやフラグメントを除去
    final cleanFileName = fileName.split('?').first.split('#').first;
    return cleanFileName.isNotEmpty ? cleanFileName : null;
  }

  /// ファイル名の拡張子を.geojsonに正規化します。
  String _normalizeToGeoJson(String fileName) {
    // 拡張子を除去
    final nameWithoutExt = fileName.replaceAll(RegExp(r'\.[^.]+$'), '');
    // .geojson拡張子を追加
    return '$nameWithoutExt.geojson';
  }

  bool _isCurrentMonitoringRun(int runId) {
    return _subscription != null && runId == _monitoringRunId;
  }

  bool get _needsCompass =>
      _foreground &&
      !_isDisposed &&
      (_developerMode ||
          (_subscription != null &&
              _snapshot.status == LocationStateStatus.outer &&
              _navigationEnabled));

  void _syncCompass() {
    if (_needsCompass) {
      if (_compassSubscription == null) {
        _startCompass();
      }
    } else if (_compassSubscription != null) {
      unawaited(_stopCompass());
    }
  }

  Future<void> _syncCompassAsync() async {
    if (_needsCompass) {
      if (_compassSubscription == null) {
        _startCompass();
      }
    } else if (_compassSubscription != null) {
      await _stopCompass();
    }
  }

  void _startCompass() {
    final previousSubscription = _compassSubscription;
    _compassSubscription = null;
    if (previousSubscription != null) {
      unawaited(previousSubscription.cancel());
    }

    _clearCompassThrottle();
    _updateCompassState(const CompassState.unavailable());
    _compassSubscription = compassService.headings.listen(
      (heading) {
        if (_isDisposed) {
          return;
        }
        final normalized = (heading == null || !heading.isFinite)
            ? null
            : _normalizeBearing(heading);
        final next = CompassState(
          headingDeg: normalized,
          available: normalized != null,
        );
        final current = _compassNotifier.value;
        if (current.available == next.available &&
            current.headingDeg != null &&
            next.headingDeg != null) {
          final delta =
              _shortestAngleDiff(current.headingDeg!, next.headingDeg!);
          if (delta < _compassMinDeltaDeg) {
            return;
          }
          if (delta < _compassImmediateJumpDeg &&
              _compassThrottleClock.isRunning &&
              _compassThrottleClock.elapsed < _compassThrottleDuration) {
            _pendingCompassState = next;
            _compassTrailingTimer ??= Timer(
              _compassThrottleDuration - _compassThrottleClock.elapsed,
              _flushPendingCompassState,
            );
            return;
          }
        }
        _emitCompassState(next);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (_isDisposed) {
          return;
        }
        _clearCompassThrottle();
        _updateCompassState(const CompassState.unavailable());
        _logWarning('COMPASS', 'Compass unavailable: $error');
      },
      onDone: () {
        _compassSubscription = null;
        _clearCompassThrottle();
        _updateCompassState(const CompassState.unavailable());
      },
    );
  }

  void _emitCompassState(CompassState next) {
    _compassTrailingTimer?.cancel();
    _compassTrailingTimer = null;
    _pendingCompassState = null;
    _compassThrottleClock
      ..reset()
      ..start();
    _updateCompassState(next);
  }

  void _flushPendingCompassState() {
    _compassTrailingTimer = null;
    final pending = _pendingCompassState;
    _pendingCompassState = null;
    if (_isDisposed || _compassSubscription == null || pending == null) {
      return;
    }
    _emitCompassState(pending);
  }

  void _clearCompassThrottle() {
    _compassTrailingTimer?.cancel();
    _compassTrailingTimer = null;
    _pendingCompassState = null;
    _compassThrottleClock
      ..stop()
      ..reset();
  }

  void _updateCompassState(CompassState next) {
    if (_isDisposed || _compassNotifier.value == next) {
      return;
    }
    _compassNotifier.value = next;
  }

  double _shortestAngleDiff(double a, double b) {
    final diff = (b - a).abs() % 360;
    return diff > 180 ? 360 - diff : diff;
  }

  Future<void> _stopCompass() async {
    final subscription = _compassSubscription;
    _compassSubscription = null;
    _clearCompassThrottle();
    _updateCompassState(const CompassState.unavailable());
    await subscription?.cancel();
  }

  double _normalizeBearing(double bearing) {
    return (bearing % 360 + 360) % 360;
  }

  Future<void> _handleFix(LocationFix fix, int runId) async {
    if (!_isCurrentMonitoringRun(runId)) {
      return;
    }

    final previous = _snapshot.status;
    if (!_forgottenReminderSent &&
        ((_monitoringElapsedClock?.elapsed ?? Duration.zero) >=
                forgottenMonitoringReminderDelay ||
            (fix.monitoringElapsed != null &&
                fix.monitoringElapsed! >= forgottenMonitoringReminderDelay))) {
      unawaited(_triggerForgottenMonitoringReminder(runId));
    }
    if (_developerMode) {
      await logger.logLocationFix(fix);
      if (!_isCurrentMonitoringRun(runId)) {
        return;
      }

      _logDebug(
        'GPS',
        'lat=${fix.latitude.toStringAsFixed(6)} '
            'lon=${fix.longitude.toStringAsFixed(6)} '
            'acc=${fix.accuracyMeters?.toStringAsFixed(1) ?? '-'}m',
        timestamp: fix.timestamp,
      );
    }
    final evaluation = stateMachine.evaluate(fix);
    _snapshot = evaluation.copyWith(
      geoJsonLoaded: geoJsonLoaded,
    );
    // OUTERに入ったらナビゲーション表示を再有効化
    if (_snapshot.status == LocationStateStatus.outer) {
      _navigationEnabled = true;
    }
    _syncCompass();
    if (_developerMode) {
      await logger.logStateChange(_snapshot);
      if (!_isCurrentMonitoringRun(runId)) {
        return;
      }

      _logInfo(
        'STATE',
        describeSnapshot(_snapshot),
        timestamp: _snapshot.timestamp,
      );
    }
    if (notifier.badgeState.value != _snapshot.status) {
      await notifier.updateBadge(_snapshot.status);
      if (!_isCurrentMonitoringRun(runId)) {
        return;
      }
    }

    if (previous != LocationStateStatus.outer &&
        _snapshot.status == LocationStateStatus.outer) {
      await notifier.notifyOuter();
      if (!_isCurrentMonitoringRun(runId)) {
        return;
      }
      _logWarning(
        'ALERT',
        'Safe zone exited.${_buildNavHint(_snapshot)}',
        timestamp: _snapshot.timestamp,
      );
    } else if (_snapshot.status == LocationStateStatus.outer &&
        _isAlarmSnoozed) {
      await _checkSnoozeDeadline();
    } else if (previous == LocationStateStatus.outer &&
        _snapshot.status != LocationStateStatus.outer) {
      _clearAlarmSnooze();
      await notifier.notifyRecover();
      if (!_isCurrentMonitoringRun(runId)) {
        return;
      }
      _logInfo(
        'ALERT',
        'Returned to safe zone.',
        timestamp: _snapshot.timestamp,
      );
    }
    notifyListeners();
  }

  Future<void> snoozeAlarmForOneMinute() async {
    if (!canSnoozeAlarm) {
      return;
    }

    final generation = ++_snoozeGeneration;
    _isAlarmSnoozed = true;
    final durationSeconds = alarmSnoozeSeconds;
    final durationLabel =
        durationSeconds == 60 ? '1分間' : '$durationSeconds秒間';
    final deadline = DateTime.now().add(Duration(seconds: durationSeconds));
    try {
      if (_isIOS) {
        final method = await snoozeReminderClient.scheduleSnooze(
          durationSeconds: durationSeconds,
        );
        if (generation != _snoozeGeneration) return;
        _usesSystemAlarm = method == 'AlarmKit';
        _logInfo('ALERT', 'Snooze scheduled via $method for $deadline');
        if (method == 'notification' && !_recommendIOS26) {
          _lastErrorMessage = 'アラームを予約できないため通常通知を使います。消音時は音が鳴らない場合があります。';
        }
      }
      await notifier.stopAlarm();
    } catch (error) {
      if (generation != _snoozeGeneration) return;
      _clearAlarmSnooze();
      _logWarning('ALERT', 'Snooze failed: $error');
      _lastErrorMessage = '$durationLabel停止できませんでした。警告を続けます。';
      notifyListeners();
      await notifier.resumeAlarm();
      return;
    }
    if (generation != _snoozeGeneration) return;
    _snoozeDeadline = deadline;
    _logInfo(
      'ALERT',
      'Alarm snoozed for $durationSeconds seconds.${_buildNavHint(_snapshot)}',
    );
    _alarmSnoozeTimer = Timer(deadline.difference(DateTime.now()), () {
      unawaited(_resumeAlarmAfterSnooze());
    });
    notifyListeners();
  }

  Future<void> _checkSnoozeDeadline() async {
    final deadline = _snoozeDeadline;
    if (_snoozeDue ||
        (deadline != null && !DateTime.now().isBefore(deadline))) {
      await _resumeAlarmAfterSnooze();
    }
  }

  Future<void> _resumeAlarmAfterSnooze() async {
    if (!_isAlarmSnoozed ||
        _resumingSnooze ||
        _snapshot.status != LocationStateStatus.outer) {
      return;
    }
    // Let the system alert own playback on the lock screen. Otherwise a
    // background GPS fix could cancel the alarm just as it starts ringing.
    if (_usesSystemAlarm && !_foreground) {
      _snoozeDue = true;
      return;
    }
    final generation = _snoozeGeneration;
    _resumingSnooze = true;
    _alarmSnoozeTimer?.cancel();
    try {
      // Cancel any pending system alarm/notification before starting in-app
      // playback so AlarmKit cannot fire right as AVAudioPlayer starts.
      if (_isIOS) {
        await _cancelSnoozeReminder();
        if (generation != _snoozeGeneration) return;
      }
      await notifier.resumeAlarm();
      if (generation != _snoozeGeneration) return;
      _clearAlarmSnooze(cancelNative: false);
      _logWarning(
          'ALERT', 'Alarm resumed after snooze.${_buildNavHint(_snapshot)}');
      notifyListeners();
    } catch (error) {
      if (generation != _snoozeGeneration) return;
      _logWarning('ALERT', 'Alarm restart failed: $error');
      _snoozeDeadline = DateTime.now().add(const Duration(seconds: 3));
      _alarmSnoozeTimer = Timer(const Duration(seconds: 3), () {
        unawaited(_resumeAlarmAfterSnooze());
      });
    } finally {
      if (generation == _snoozeGeneration) _resumingSnooze = false;
    }
  }

  Future<void> _cancelSnoozeReminder() async {
    try {
      await snoozeReminderClient.cancelSnooze();
    } catch (error) {
      _logWarning('ALERT', 'Snooze cancellation failed: $error');
    }
  }

  void _clearAlarmSnooze({bool cancelNative = true}) {
    if (cancelNative && _isAlarmSnoozed && _isIOS) {
      unawaited(_cancelSnoozeReminder());
    }
    _snoozeGeneration++;
    _resumingSnooze = false;
    _snoozeDeadline = null;
    _snoozeDue = false;
    _usesSystemAlarm = false;
    _alarmSnoozeTimer?.cancel();
    _alarmSnoozeTimer = null;
    _isAlarmSnoozed = false;
  }

  @visibleForTesting
  void debugSeed({
    AppConfig? config,
    GeoModel? geoJson,
    AreaIndex? areaIndex,
    bool? developerMode,
    StateSnapshot? snapshot,
    MonitoringPermissionState? permissionState,
  }) {
    if (config != null) {
      _config = config.normalized();
      stateMachine.updateConfig(_config!);
    }

    if (geoJson != null) {
      _geoModel = geoJson;
      _geoJsonValidation = null;
    }

    if (areaIndex != null) {
      _areaIndex = areaIndex;
    } else if (geoJson != null) {
      _areaIndex = AreaIndex.build(geoJson.polygons);
    }

    if (geoJson != null || areaIndex != null) {
      stateMachine.updateGeometry(_geoModel, _areaIndex);
      _snapshot = _snapshot.copyWith(
        status: LocationStateStatus.waitStart,
        timestamp: DateTime.now(),
        geoJsonLoaded: geoJsonLoaded,
      );
    } else if (config != null) {
      _snapshot = _snapshot.copyWith(
        timestamp: DateTime.now(),
        geoJsonLoaded: geoJsonLoaded,
      );
    }

    if (developerMode != null) {
      _developerMode = developerMode;
    }

    if (snapshot != null) {
      _snapshot = snapshot;
    }

    if (permissionState != null) {
      _monitoringPermissionState = permissionState;
    }
  }

  void _startForgottenMonitoringReminder() {
    _clearForgottenMonitoringReminder();
    _monitoringElapsedClock = Stopwatch()..start();
  }

  bool _clearForgottenMonitoringReminder() {
    final hadSent = _forgottenReminderSent;
    _monitoringElapsedClock?.stop();
    _monitoringElapsedClock = null;
    _forgottenReminderSent = false;
    return hadSent;
  }

  Future<void> _triggerForgottenMonitoringReminder(int runId) async {
    if (_isDisposed ||
        _forgottenReminderSent ||
        !_isCurrentMonitoringRun(runId)) {
      return;
    }
    _forgottenReminderSent = true;
    await notifier.showForgottenMonitoringReminder();
    _logInfo('APP', 'Forgotten monitoring reminder sent after 3 hours.');
  }

  @override
  void dispose() {
    _isDisposed = true;
    unawaited(_cancelStandby());
    _clearAlarmSnooze();
    _clearForgottenMonitoringReminder();
    _clearCompassThrottle();
    _subscription?.cancel();
    _compassSubscription?.cancel();
    _compassNotifier.dispose();
    // dispose()は同期メソッドなので、非同期処理は実行しない
    // アプリ終了時のクリーンアップはmain.dartのWidgetsBindingObserverで処理
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) {
      super.notifyListeners();
    }
  }

  void _addLogEntry(AppLogEntry entry) {
    _logs.insert(0, entry);
    if (_logs.length > 200) {
      _logs.removeLast();
    }
  }

  // coverage:ignore-start
  static Future<AppController> bootstrap() async {
    final fileManager = FileManager();
    final locationService = GeolocatorLocationService();
    final logger = EventLogger();
    final notificationsPlugin = FlutterLocalNotificationsPlugin();
    final notifier = Notifier(
      plugin: notificationsPlugin,
      vibrationPlayer: const NativeVibrationPlayer(),
    );
    final initialConfig = AppConfig(
      innerBufferM: AppConfig.defaultInnerBufferM,
      leaveConfirmSamples: AppConfig.defaultLeaveConfirmSamples,
      leaveConfirmSeconds: AppConfig.defaultLeaveConfirmSeconds,
      gpsAccuracyBadMeters: AppConfig.defaultGpsAccuracyBadMeters,
      sampleIntervalS: const {'fast': AppConfig.defaultFastSampleIntervalS},
      alarmVolume: AppConfig.defaultAlarmVolume,
    );
    final controller = AppController(
      stateMachine: StateMachine(config: initialConfig),
      locationService: locationService,
      fileManager: fileManager,
      logger: logger,
      notifier: notifier,
    );
    await controller.initialize();
    return controller;
  }
  // coverage:ignore-end

  Future<void> refreshMonitoringPermissionState() async {
    _monitoringPermissionState =
        await permissionCoordinator.refreshMonitoringPermissionState();
    _syncStandby();
    notifyListeners();
  }

  Future<void> requestNotificationPermission() async {
    _monitoringPermissionState =
        await permissionCoordinator.requestNotificationPermission();
    notifyListeners();
  }

  Future<bool> openPermissionSettings() async {
    try {
      return await permissionCoordinator.openSettings();
    } catch (error) {
      _logWarning('APP', 'Failed to open permission settings: $error');
      return false;
    }
  }

  Future<bool> openLocationSettings() async {
    try {
      return await permissionCoordinator.openLocationSettings();
    } catch (error) {
      _logWarning('APP', 'Failed to open location settings: $error');
      return false;
    }
  }

  Future<void> completeMonitoringPermissionSetup() async {
    _monitoringPermissionState =
        await permissionCoordinator.completeMonitoringSetup();
    if (_monitoringPermissionState.canStartMonitoring) {
      _lastErrorMessage = null;
      _logInfo('APP', 'Monitoring permission setup completed.');
    } else {
      _lastErrorMessage = _monitoringPermissionState.monitoringBlockedMessage;
      _logWarning('APP', _lastErrorMessage!);
    }
    _syncStandby();
    notifyListeners();
  }

  void _log(
    String tag,
    String message, {
    AppLogLevel level = AppLogLevel.info,
    DateTime? timestamp,
  }) {
    if (!_developerMode) {
      return;
    }
    final entry = AppLogEntry(
      tag: tag,
      message: message,
      level: level,
      timestamp: timestamp ?? DateTime.now(),
    );
    _addLogEntry(entry);
  }

  void _logInfo(String tag, String message, {DateTime? timestamp}) {
    _log(tag, message, level: AppLogLevel.info, timestamp: timestamp);
  }

  void _logWarning(String tag, String message, {DateTime? timestamp}) {
    _log(tag, message, level: AppLogLevel.warning, timestamp: timestamp);
  }

  void _logError(String tag, String message, {DateTime? timestamp}) {
    _log(tag, message, level: AppLogLevel.error, timestamp: timestamp);
  }

  void _logDebug(String tag, String message, {DateTime? timestamp}) {
    _log(tag, message, level: AppLogLevel.debug, timestamp: timestamp);
  }

  @visibleForTesting
  String describeSnapshot(StateSnapshot snapshot) {
    final showNav = _developerMode ||
        (snapshot.status == LocationStateStatus.outer && _navigationEnabled);
    final dist = showNav && snapshot.distanceToBoundaryM != null
        ? '${snapshot.distanceToBoundaryM!.toStringAsFixed(2)}m'
        : '-';
    final accuracy = snapshot.horizontalAccuracyM != null
        ? '${snapshot.horizontalAccuracyM!.toStringAsFixed(1)}m'
        : '-';
    final bearing = showNav && snapshot.bearingToBoundaryDeg != null
        ? '${snapshot.bearingToBoundaryDeg!.toStringAsFixed(0)}deg'
        : '-';
    final nearest = showNav && snapshot.nearestBoundaryPoint != null
        ? ' (${snapshot.nearestBoundaryPoint!.latitude.toStringAsFixed(5)},'
            '${snapshot.nearestBoundaryPoint!.longitude.toStringAsFixed(5)})'
        : '';
    final notes = (snapshot.notes ?? '').isEmpty ? '' : ' (${snapshot.notes})';
    return 'status=${snapshot.status.name} dist=$dist acc=$accuracy '
        'bearing=$bearing$nearest$notes';
  }

  String _buildNavHint(StateSnapshot snapshot) {
    final distance = snapshot.distanceToBoundaryM;
    final bearing = snapshot.bearingToBoundaryDeg;
    final target = snapshot.nearestBoundaryPoint;
    if (distance == null || bearing == null || target == null) {
      return '';
    }
    final cardinal = _cardinalFromBearing(bearing);
    final formattedBearing = '${bearing.toStringAsFixed(0)}deg';
    final formattedTarget =
        'lat=${target.latitude.toStringAsFixed(5)}, lon=${target.longitude.toStringAsFixed(5)}';
    return ' Move ${distance.toStringAsFixed(0)}m toward $cardinal '
        '($formattedBearing) heading to $formattedTarget.';
  }

  String _cardinalFromBearing(double bearing) {
    const labels = <String>[
      'N',
      'NE',
      'E',
      'SE',
      'S',
      'SW',
      'W',
      'NW',
    ];
    final normalized = (bearing % 360 + 360) % 360;
    final index = ((normalized + 22.5) ~/ 45) % labels.length;
    return labels[index];
  }
}

Future<DecodedGeoJson> _decodeGeoJsonQrText(String qrText) {
  return decodeGeoJsonWithMetadata(
    GeoJsonQrDecodeInput(
      qrTexts: [qrText],
      verifyHash: true,
    ),
  );
}

// coverage:ignore-start
Future<String?> _defaultQrImageAnalyzer(String imagePath) async {
  final controller = MobileScannerController(
    autoStart: false,
    formats: const [BarcodeFormat.qrCode],
  );
  try {
    final capture = await controller.analyzeImage(
      imagePath,
      formats: const [BarcodeFormat.qrCode],
    );
    for (final barcode in capture?.barcodes ?? const <Barcode>[]) {
      final rawValue = barcode.rawValue;
      if (rawValue != null && rawValue.trim().isNotEmpty) {
        return rawValue;
      }
    }
    return null;
  } finally {
    await controller.dispose();
  }
}
// coverage:ignore-end
