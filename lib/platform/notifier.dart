import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/services.dart';

import '../state_machine/state.dart';

class Notifier {
  Notifier({
    FlutterLocalNotificationsPlugin? plugin,
    LocalNotificationsClient? notificationsClient,
    AlarmPlayer? alarmPlayer,
    VibrationPlayer? vibrationPlayer,
    bool Function()? isAndroid,
  })  : _notifications = notificationsClient ??
            FlutterLocalNotificationsClient(
              plugin ?? FlutterLocalNotificationsPlugin(),
            ),
        _alarmPlayer = alarmPlayer ?? const NativeAlarmPlayer(),
        _vibrationPlayer = vibrationPlayer ?? const NativeVibrationPlayer(),
        _isAndroid = isAndroid ?? (() => !kIsWeb && Platform.isAndroid);

  final LocalNotificationsClient _notifications;
  AlarmPlayer _alarmPlayer;
  final VibrationPlayer _vibrationPlayer;
  final bool Function() _isAndroid;

  final ValueNotifier<LocationStateStatus> badgeState =
      ValueNotifier<LocationStateStatus>(
    LocationStateStatus.waitGeoJson,
  );

  static const _channelId = 'argus_alerts_visual_v2';
  static const _channelName = 'ARGUS警告';
  static const _channelDescription = 'ジオフェンスの安全エリアから離れたときに通知します。';
  static const int outerNotificationId = 1001;
  static const _garminChannelId = 'argus_garmin_transfer_v1';
  static const _garminChannelName = 'GARMINへの転送';
  static const _garminChannelDescription = 'GARMINへの境界データ転送が完了したときに通知します。';
  static const int _garminNotificationId = 1002;
  static const _monitoringChannelId = 'argus_monitoring_ongoing_v1';
  static const _monitoringChannelName = 'ARGUSレース監視中';
  static const _monitoringChannelDescription =
      'レース監視中であることをロック画面と通知欄に表示します。';
  static const int monitoringNotificationId = 1003;
  static const _reminderChannelId = 'argus_monitoring_reminder_v1';
  static const _reminderChannelName = 'ARGUS切り忘れ通知';
  static const _reminderChannelDescription = '長時間の監視継続時に停止し忘れをお知らせします。';
  static const int forgottenReminderNotificationId = 1004;

  bool _initialized = false;
  bool _isAlarming = false;
  bool _isAlarmPreviewPlaying = false;
  int _generation = 0;

  bool get isAlarmPreviewPlaying => _isAlarmPreviewPlaying;

  /// アラーム音量を設定します（0.0～1.0）。
  void setAlarmVolume(double volume) {
    if (_alarmPlayer is NativeAlarmPlayer) {
      final player = _alarmPlayer as NativeAlarmPlayer;
      _alarmPlayer = player.copyWith(
        volume: volume.clamp(0.0, 1.0).toDouble(),
      );
    }
  }

  Future<void> startAlarmPreview() async {
    final generation = ++_generation;
    _isAlarmPreviewPlaying = false;
    _isAlarming = false;
    await _alarmPlayer.stop();
    await _vibrationPlayer.stop();
    if (generation != _generation) {
      return;
    }

    try {
      await _alarmPlayer.start();
      if (generation != _generation) {
        await _alarmPlayer.stop();
        return;
      }
      _isAlarmPreviewPlaying = true;
    } catch (_) {
      _isAlarmPreviewPlaying = false;
      await _alarmPlayer.stop();
      rethrow;
    }
  }

  Future<void> stopAlarmPreview() async {
    _generation += 1;
    _isAlarmPreviewPlaying = false;
    await _alarmPlayer.stop();
  }

  Future<void> initialize() async {
    if (_initialized) {
      return;
    }

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosInit = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const initSettings = InitializationSettings(
      android: androidInit,
      iOS: iosInit,
    );
    await _notifications.initialize(initSettings);
    await _notifications.ensureAndroidChannel(
      const AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: _channelDescription,
        importance: Importance.max,
        playSound: false,
        enableVibration: false,
      ),
    );
    await _notifications.ensureAndroidChannel(
      const AndroidNotificationChannel(
        _garminChannelId,
        _garminChannelName,
        description: _garminChannelDescription,
        importance: Importance.high,
      ),
    );
    await _notifications.ensureAndroidChannel(
      const AndroidNotificationChannel(
        _monitoringChannelId,
        _monitoringChannelName,
        description: _monitoringChannelDescription,
        importance: Importance.defaultImportance,
        playSound: false,
        enableVibration: false,
        showBadge: false,
      ),
    );
    await _notifications.ensureAndroidChannel(
      const AndroidNotificationChannel(
        _reminderChannelId,
        _reminderChannelName,
        description: _reminderChannelDescription,
        importance: Importance.high,
      ),
    );

    _initialized = true;
  }

  /// ロック画面と通知欄に、レース監視中の通知を表示します。
  ///
  /// Android では geolocator の ForegroundNotificationConfig が常設通知を
  /// 単独で表示するため、二重表示を防ぐ目的でここではスキップします。
  Future<void> showMonitoringNotification() async {
    if (_isAndroid()) {
      return;
    }
    await initialize();
    const androidDetails = AndroidNotificationDetails(
      _monitoringChannelId,
      _monitoringChannelName,
      channelDescription: _monitoringChannelDescription,
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      ongoing: true,
      autoCancel: false,
      playSound: false,
      enableVibration: false,
      onlyAlertOnce: true,
      visibility: NotificationVisibility.public,
      category: AndroidNotificationCategory.service,
      usesChronometer: true,
    );
    const iosDetails = DarwinNotificationDetails(
      presentBanner: false,
      presentList: true,
      presentSound: false,
      presentBadge: false,
      interruptionLevel: InterruptionLevel.passive,
    );
    await _notifications.show(
      monitoringNotificationId,
      'レース中',
      'ARGUSが位置情報を監視しています',
      const NotificationDetails(
        android: androidDetails,
        iOS: iosDetails,
      ),
    );
  }

  /// レース監視中の通知を消去します。
  Future<void> dismissMonitoringNotification() async {
    if (_isAndroid()) {
      return;
    }
    await initialize();
    await _notifications.cancel(monitoringNotificationId);
  }

  /// 長時間の監視継続時に、アプリの切り忘れを知らせる通知を表示します。
  Future<void> showForgottenMonitoringReminder() async {
    await initialize();
    const androidDetails = AndroidNotificationDetails(
      _reminderChannelId,
      _reminderChannelName,
      channelDescription: _reminderChannelDescription,
      importance: Importance.high,
      priority: Priority.high,
      visibility: NotificationVisibility.public,
      autoCancel: true,
    );
    const iosDetails = DarwinNotificationDetails(
      presentBanner: true,
      presentList: true,
      presentSound: true,
      interruptionLevel: InterruptionLevel.active,
    );
    await _notifications.show(
      forgottenReminderNotificationId,
      'アプリを切り忘れていませんか？',
      'レース監視を開始してから3時間が経過しました。終了している場合はアプリから停止してください。',
      const NotificationDetails(
        android: androidDetails,
        iOS: iosDetails,
      ),
    );
  }

  /// 切り忘れ防止リマインダー通知を消去します。
  Future<void> dismissForgottenMonitoringReminder() async {
    await initialize();
    await _notifications.cancel(forgottenReminderNotificationId);
  }

  Future<void> notifyGarminTransferComplete({
    required String deviceName,
    required String fileName,
  }) async {
    await initialize();
    await _notifications.show(
      _garminNotificationId,
      'GARMINへの送信完了',
      '$deviceNameに$fileNameを保存しました。',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          _garminChannelId,
          _garminChannelName,
          channelDescription: _garminChannelDescription,
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(presentAlert: true),
      ),
    );
  }

  Future<void> notifyOuter() async {
    if (_isAlarmPreviewPlaying) {
      await stopAlarmPreview();
    }
    await initialize();
    final generation = _generation;
    const androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDescription,
      importance: Importance.max,
      priority: Priority.max,
      playSound: false,
      enableVibration: false,
      category: AndroidNotificationCategory.alarm,
      ticker: 'ARGUS警告',
    );
    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      // Foreground playback uses AVAudioPlayer. The bundled notification
      // sound remains set so iOS can alert while the screen is locked.
      presentSound: false,
      sound: 'alarm.caf',
      interruptionLevel: InterruptionLevel.timeSensitive,
    );
    const notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );
    await _notifications.show(
      outerNotificationId,
      'ARGUS警告',
      '競技エリアから離れています。',
      notificationDetails,
    );
    if (generation != _generation) {
      return;
    }
    await _resumeAlarm(generation);
  }

  Future<void> notifyRecover() async {
    await dismissOuterAlert();
    debugPrint('Argus: re-entered safe zone');
  }

  Future<void> updateBadge(LocationStateStatus status) async {
    badgeState.value = status;
  }

  Future<void> stopAlarm() async {
    _generation += 1;
    _isAlarming = false;
    _isAlarmPreviewPlaying = false;
    await _alarmPlayer.stop();
    await _vibrationPlayer.stop();
  }

  Future<void> resumeAlarm() async {
    await _resumeAlarm(_generation);
  }

  Future<void> reassertAlarm() async {
    if (!_isAlarming) {
      await _resumeAlarm(_generation);
      return;
    }

    final generation = _generation;
    try {
      await _alarmPlayer.start();
      if (generation != _generation) {
        await _alarmPlayer.stop();
        return;
      }
      await _vibrationPlayer.stop();
      await _vibrationPlayer.start();
    } catch (_) {
      _isAlarming = false;
      rethrow;
    }
  }

  Future<void> _resumeAlarm(int generation) async {
    var activeGeneration = generation;
    if (_isAlarmPreviewPlaying) {
      await stopAlarmPreview();
      activeGeneration = _generation;
    }
    if (_isAlarming || activeGeneration != _generation) {
      return;
    }
    _isAlarming = true;
    try {
      await _alarmPlayer.start();
      if (activeGeneration != _generation) {
        await _alarmPlayer.stop();
        _isAlarming = false;
        return;
      }
      await _vibrationPlayer.start();
      if (activeGeneration != _generation) {
        await _alarmPlayer.stop();
        await _vibrationPlayer.stop();
        _isAlarming = false;
      }
    } catch (_) {
      _isAlarming = false;
      try {
        await _alarmPlayer.stop();
      } catch (_) {}
      try {
        await _vibrationPlayer.stop();
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> dismissOuterAlert() async {
    _generation += 1;
    _isAlarming = false;
    _isAlarmPreviewPlaying = false;
    await initialize();
    await _notifications.cancel(outerNotificationId);
    await _alarmPlayer.stop();
    await _vibrationPlayer.stop();
  }
}

abstract class LocalNotificationsClient {
  Future<void> initialize(InitializationSettings settings);
  Future<void> ensureAndroidChannel(AndroidNotificationChannel channel);
  Future<void> show(
    int id,
    String? title,
    String? body,
    NotificationDetails details,
  );
  Future<void> cancel(int id);
}

// coverage:ignore-start
// Thin wrapper around the Flutter plugin. Behavior is covered through
// LocalNotificationsClient fakes; plugin integration is verified by builds.
class FlutterLocalNotificationsClient implements LocalNotificationsClient {
  FlutterLocalNotificationsClient(this._plugin);

  final FlutterLocalNotificationsPlugin _plugin;

  @override
  Future<void> initialize(InitializationSettings settings) async {
    await _plugin.initialize(settings);
  }

  @override
  Future<void> ensureAndroidChannel(
    AndroidNotificationChannel channel,
  ) async {
    final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin != null) {
      await androidPlugin.createNotificationChannel(channel);
    }
  }

  @override
  Future<void> show(
    int id,
    String? title,
    String? body,
    NotificationDetails details,
  ) {
    return _plugin.show(
      id,
      title,
      body,
      details,
    );
  }

  @override
  Future<void> cancel(int id) {
    return _plugin.cancel(id);
  }
}
// coverage:ignore-end

abstract class AlarmPlayer {
  Future<void> start();
  Future<void> stop();
}

abstract class AlarmPlatformClient {
  Future<void> play({
    required double volume,
  });

  Future<void> stop();
}

class AlarmVolumeState {
  const AlarmVolumeState({
    required this.current,
    required this.max,
    required this.percent,
  });

  factory AlarmVolumeState.fromMap(Map<Object?, Object?> map) {
    final current = map['current'];
    final max = map['max'];
    final percent = map['percent'];
    if (current is! int || max is! int || percent is! num) {
      throw const FormatException('Invalid alarm volume state.');
    }
    return AlarmVolumeState(
      current: current,
      max: max,
      percent: percent.toDouble(),
    );
  }

  final int current;
  final int max;
  final double percent;
}

abstract class AlarmVolumeClient {
  Future<AlarmVolumeState> getAlarmVolumeState();
  Future<bool> openSoundSettings();
}

abstract class SnoozeReminderClient {
  Future<bool> supportsAlarmKit();
  Future<bool> prepareSnooze();
  Future<String?> scheduleSnooze({int durationSeconds = 60});
  Future<void> cancelSnooze();
}

class MethodChannelAlarmClient
    implements AlarmPlatformClient, AlarmVolumeClient, SnoozeReminderClient {
  const MethodChannelAlarmClient();

  static const MethodChannel _channel = MethodChannel('argus/alarm');

  @override
  Future<void> play({
    required double volume,
  }) {
    return _channel.invokeMethod<void>(
      'play',
      <String, Object?>{
        'volume': volume,
      },
    );
  }

  @override
  Future<void> stop() {
    return _channel.invokeMethod<void>('stop');
  }

  @override
  Future<AlarmVolumeState> getAlarmVolumeState() async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'getAlarmVolumeState',
    );
    if (result == null) {
      throw const FormatException('Missing alarm volume state.');
    }
    return AlarmVolumeState.fromMap(result);
  }

  @override
  Future<bool> openSoundSettings() async {
    return await _channel.invokeMethod<bool>('openSoundSettings') ?? false;
  }

  @override
  Future<bool> supportsAlarmKit() async {
    return await _channel.invokeMethod<bool>('supportsAlarmKit') ?? false;
  }

  @override
  Future<bool> prepareSnooze() async {
    return await _channel.invokeMethod<bool>('prepareSnooze') ?? false;
  }

  @override
  Future<String?> scheduleSnooze({int durationSeconds = 60}) {
    return _channel.invokeMethod<String>(
      'scheduleSnooze',
      <String, Object?>{
        'durationSeconds': durationSeconds,
      },
    );
  }

  @override
  Future<void> cancelSnooze() {
    return _channel.invokeMethod<void>('cancelSnooze');
  }
}

class NativeAlarmPlayer implements AlarmPlayer {
  const NativeAlarmPlayer({
    this.volume = 1.0,
    AlarmPlatformClient? platformClient,
    bool? isAndroid,
    bool? isIOS,
  })  : _platformClient = platformClient,
        _isAndroidOverride = isAndroid,
        _isIOSOverride = isIOS;

  final double volume;
  final AlarmPlatformClient? _platformClient;
  final bool? _isAndroidOverride;
  final bool? _isIOSOverride;

  NativeAlarmPlayer copyWith({double? volume}) {
    return NativeAlarmPlayer(
      volume: volume ?? this.volume,
      platformClient: _platformClient,
      isAndroid: _isAndroidOverride,
      isIOS: _isIOSOverride,
    );
  }

  AlarmPlatformClient get _client =>
      _platformClient ?? const MethodChannelAlarmClient();
  bool get _isAndroid => _isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
  bool get _isIOS => _isIOSOverride ?? (!kIsWeb && Platform.isIOS);
  bool get _usesNativePlatformClient => _isAndroid || _isIOS;

  @override
  Future<void> start() async {
    final clampedVolume = volume.clamp(0.0, 1.0).toDouble();
    if (_usesNativePlatformClient) {
      await _client.play(volume: clampedVolume);
      return;
    }

    throw UnsupportedError(
      'Native alarm playback is only supported on Android and iOS.',
    );
  }

  @override
  Future<void> stop() async {
    if (_usesNativePlatformClient) {
      await _client.stop();
    }
  }
}

abstract class VibrationPlayer {
  Future<void> start();
  Future<void> stop();
}

abstract class VibrationPlatformClient {
  Future<void> startPattern();
  Future<void> stop();
}

class MethodChannelVibrationClient implements VibrationPlatformClient {
  const MethodChannelVibrationClient();

  static const MethodChannel _channel = MethodChannel('argus/alarm');

  @override
  Future<void> startPattern() {
    return _channel.invokeMethod<void>('startVibration');
  }

  @override
  Future<void> stop() {
    return _channel.invokeMethod<void>('stopVibration');
  }
}

class NativeVibrationPlayer implements VibrationPlayer {
  const NativeVibrationPlayer({
    VibrationPlatformClient? platformClient,
    bool? isAndroid,
    bool? isIOS,
  })  : _platformClient = platformClient,
        _isAndroidOverride = isAndroid,
        _isIOSOverride = isIOS;

  final VibrationPlatformClient? _platformClient;
  final bool? _isAndroidOverride;
  final bool? _isIOSOverride;

  VibrationPlatformClient get _client =>
      _platformClient ?? const MethodChannelVibrationClient();
  bool get _isAndroid => _isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
  bool get _isIOS => _isIOSOverride ?? (!kIsWeb && Platform.isIOS);
  bool get _usesNativePlatformClient => _isAndroid || _isIOS;

  @override
  Future<void> start() async {
    if (_usesNativePlatformClient) {
      await _client.startPattern();
    }
  }

  @override
  Future<void> stop() async {
    if (_usesNativePlatformClient) {
      await _client.stop();
    }
  }
}
