import 'dart:async';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:argus/platform/notifier.dart';
import 'package:argus/state_machine/state.dart';
import '../support/notifier_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Notifier', () {
    test('default constructor provides an initial badge state', () {
      final notifier = Notifier();

      expect(notifier.badgeState.value, LocationStateStatus.waitGeoJson);
    });

    test('alarm preview plays audio without notification or vibration',
        () async {
      final notifications = FakeLocalNotificationsClient();
      final alarm = FakeAlarmPlayer();
      final vibration = FakeVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: notifications,
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      await notifier.startAlarmPreview();

      expect(notifier.isAlarmPreviewPlaying, isTrue);
      expect(alarm.playCount, 1);
      expect(vibration.startCount, 0);
      expect(notifications.shownIds, isEmpty);

      await notifier.stopAlarmPreview();

      expect(notifier.isAlarmPreviewPlaying, isFalse);
      expect(alarm.stopCount, greaterThanOrEqualTo(2));
      expect(vibration.startCount, 0);
    });

    test('real outer alert replaces an active alarm preview', () async {
      final notifications = FakeLocalNotificationsClient();
      final alarm = FakeAlarmPlayer();
      final vibration = FakeVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: notifications,
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      await notifier.startAlarmPreview();
      await notifier.notifyOuter();

      expect(notifier.isAlarmPreviewPlaying, isFalse);
      expect(notifications.shownIds, [1001]);
      expect(alarm.playCount, 2);
      expect(vibration.startCount, 1);
    });

    test('failed alarm preview can be stopped and retried', () async {
      final alarm = _FailOnceAlarmPlayer();
      final notifier = Notifier(
        notificationsClient: FakeLocalNotificationsClient(),
        alarmPlayer: alarm,
        vibrationPlayer: FakeVibrationPlayer(),
      );

      await expectLater(notifier.startAlarmPreview(), throwsStateError);
      expect(notifier.isAlarmPreviewPlaying, isFalse);

      await notifier.startAlarmPreview();

      expect(notifier.isAlarmPreviewPlaying, isTrue);
      expect(alarm.playCount, 2);
    });

    test('stopping an in-flight alarm preview suppresses playback', () async {
      final alarm = _BlockingAlarmPlayer();
      final notifier = Notifier(
        notificationsClient: FakeLocalNotificationsClient(),
        alarmPlayer: alarm,
        vibrationPlayer: FakeVibrationPlayer(),
      );

      final previewFuture = notifier.startAlarmPreview();
      await alarm.startEntered.future;
      final stopFuture = notifier.stopAlarmPreview();
      alarm.allowStart.complete();
      await Future.wait([previewFuture, stopFuture]);

      expect(notifier.isAlarmPreviewPlaying, isFalse);
      expect(alarm.stopCount, greaterThanOrEqualTo(2));
    });

    test('resumeAlarm replaces an active alarm preview', () async {
      final alarm = FakeAlarmPlayer();
      final vibration = FakeVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: FakeLocalNotificationsClient(),
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      await notifier.startAlarmPreview();
      await notifier.resumeAlarm();

      expect(notifier.isAlarmPreviewPlaying, isFalse);
      expect(alarm.playCount, 2);
      expect(vibration.startCount, 1);
    });

    test('outer -> inner -> outer toggles alarm playback', () async {
      final notifications = FakeLocalNotificationsClient();
      final alarm = FakeAlarmPlayer();
      final vibration = FakeVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: notifications,
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      await notifier.notifyOuter();
      expect(notifications.shownIds.single, 1001);
      final showCall = notifications.showCalls.single;
      expect(showCall.title, 'ARGUS警告');
      expect(showCall.body, '競技エリアから離れています。');
      final androidDetails = showCall.details.android!;
      expect(androidDetails.channelId, 'argus_alerts_visual_v2');
      expect(androidDetails.channelName, 'ARGUS警告');
      expect(androidDetails.channelDescription, 'ジオフェンスの安全エリアから離れたときに通知します。');
      expect(androidDetails.importance, Importance.max);
      expect(androidDetails.priority, Priority.max);
      expect(androidDetails.playSound, isFalse);
      expect(androidDetails.enableVibration, isFalse);
      expect(androidDetails.category, AndroidNotificationCategory.alarm);
      expect(alarm.playCount, 1);
      expect(alarm.stopCount, 0);
      expect(vibration.startCount, 1);
      expect(vibration.stopCount, 0);

      await notifier.notifyRecover();
      expect(notifications.cancelledIds.single, 1001);
      expect(alarm.stopCount, greaterThanOrEqualTo(1));
      expect(vibration.stopCount, 1);

      await notifier.notifyOuter();
      expect(alarm.playCount, 2);
      expect(vibration.startCount, 2);
    });

    test('notifyOuter is idempotent and initialize requested once', () async {
      final notifications = FakeLocalNotificationsClient();
      final alarm = FakeAlarmPlayer();
      final vibration = FakeVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: notifications,
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      // 初回の外出通知
      await notifier.notifyOuter();
      expect(alarm.playCount, 1);
      expect(vibration.startCount, 1);

      // 連続で呼んでも2重に開始されない（冪等）
      await notifier.notifyOuter();
      expect(alarm.playCount, 1);
      expect(vibration.startCount, 1);

      // 通知権限は PermissionCoordinator 側の責務に移したため、Notifier は要求しない
      expect(notifications.initialized, true);
      expect(notifications.requestedPermissions, false);

      // 復帰→再度外出で再開する
      await notifier.notifyRecover();
      await notifier.notifyOuter();
      expect(alarm.playCount, 2);
      expect(vibration.startCount, 2);
    });

    test('resumeAlarm restarts playback without showing another notification',
        () async {
      final notifications = FakeLocalNotificationsClient();
      final alarm = FakeAlarmPlayer();
      final vibration = FakeVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: notifications,
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      await notifier.notifyOuter();
      expect(notifications.shownIds, [1001]);
      expect(alarm.playCount, 1);
      expect(vibration.startCount, 1);

      await notifier.stopAlarm();
      expect(alarm.stopCount, greaterThanOrEqualTo(1));
      expect(vibration.stopCount, 1);

      await notifier.resumeAlarm();
      expect(notifications.shownIds, [1001]);
      expect(alarm.playCount, 2);
      expect(vibration.startCount, 2);
    });

    test('resumeAlarm is idempotent while already alarming', () async {
      final notifications = FakeLocalNotificationsClient();
      final alarm = FakeAlarmPlayer();
      final vibration = FakeVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: notifications,
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      await notifier.resumeAlarm();
      await notifier.resumeAlarm();

      expect(notifications.shownIds, isEmpty);
      expect(alarm.playCount, 1);
      expect(vibration.startCount, 1);
    });

    test('reassertAlarm restarts native playback while already alarming',
        () async {
      final alarm = FakeAlarmPlayer();
      final vibration = FakeVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: FakeLocalNotificationsClient(),
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      await notifier.notifyOuter();
      await notifier.reassertAlarm();

      expect(alarm.playCount, 2);
      expect(vibration.stopCount, 1);
      expect(vibration.startCount, 2);
    });

    test('reassertAlarm starts playback when alarm is not active', () async {
      final alarm = FakeAlarmPlayer();
      final vibration = FakeVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: FakeLocalNotificationsClient(),
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      await notifier.reassertAlarm();

      expect(alarm.playCount, 1);
      expect(vibration.startCount, 1);
    });

    test('stopAlarm suppresses an in-flight alarm reassertion', () async {
      final alarm = _BlockOnSecondStartAlarmPlayer();
      final notifier = Notifier(
        notificationsClient: FakeLocalNotificationsClient(),
        alarmPlayer: alarm,
        vibrationPlayer: FakeVibrationPlayer(),
      );
      await notifier.notifyOuter();

      final reassertFuture = notifier.reassertAlarm();
      await alarm.secondStartEntered.future;
      final stopFuture = notifier.stopAlarm();
      alarm.allowSecondStart.complete();
      await Future.wait([reassertFuture, stopFuture]);

      expect(alarm.stopCount, greaterThanOrEqualTo(2));
    });

    test('failed reassertion allows a later retry', () async {
      final alarm = _FailSecondStartAlarmPlayer();
      final notifier = Notifier(
        notificationsClient: FakeLocalNotificationsClient(),
        alarmPlayer: alarm,
        vibrationPlayer: FakeVibrationPlayer(),
      );
      await notifier.notifyOuter();

      await expectLater(notifier.reassertAlarm(), throwsStateError);
      await notifier.reassertAlarm();

      expect(alarm.playCount, 3);
    });

    test('dismissOuterAlert cancels notification and stops alarm', () async {
      final notifications = FakeLocalNotificationsClient();
      final alarm = FakeAlarmPlayer();
      final vibration = FakeVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: notifications,
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      await notifier.notifyOuter();
      await notifier.dismissOuterAlert();

      expect(notifications.cancelledIds, [1001]);
      expect(alarm.stopCount, 1);
      expect(vibration.stopCount, 1);
    });

    test('initialize is idempotent and updates badge state', () async {
      final notifications = FakeLocalNotificationsClient();
      final notifier = Notifier(
        notificationsClient: notifications,
        alarmPlayer: FakeAlarmPlayer(),
        vibrationPlayer: FakeVibrationPlayer(),
      );

      await notifier.initialize();
      await notifier.initialize();
      await notifier.updateBadge(LocationStateStatus.near);

      expect(notifications.initializeCount, 1);
      expect(notifications.ensureChannelCount, 4);
      expect(notifications.lastInitializationSettings?.iOS, isNotNull);
      expect(
        notifications.lastInitializationSettings?.iOS?.requestAlertPermission,
        isFalse,
      );
      expect(
        notifications.lastInitializationSettings?.iOS?.requestBadgePermission,
        isFalse,
      );
      expect(
        notifications.lastInitializationSettings?.iOS?.requestSoundPermission,
        isFalse,
      );
      final channel = notifications.channels[0];
      expect(channel.id, 'argus_alerts_visual_v2');
      expect(channel.name, 'ARGUS警告');
      expect(channel.description, 'ジオフェンスの安全エリアから離れたときに通知します。');
      expect(channel.importance, Importance.max);
      expect(channel.playSound, isFalse);
      expect(channel.enableVibration, isFalse);
      expect(channel.sound, isNull);
      final garminChannel = notifications.channels[1];
      expect(garminChannel.id, 'argus_garmin_transfer_v1');
      expect(garminChannel.name, 'GARMINへの転送');
      expect(garminChannel.importance, Importance.high);
      final monitoringChannel = notifications.channels[2];
      expect(monitoringChannel.id, 'argus_monitoring_ongoing_v1');
      expect(monitoringChannel.name, 'ARGUSレース監視中');
      expect(monitoringChannel.importance, Importance.defaultImportance);
      expect(monitoringChannel.playSound, isFalse);
      expect(monitoringChannel.enableVibration, isFalse);
      expect(monitoringChannel.showBadge, isFalse);
      final reminderChannel = notifications.channels[3];
      expect(reminderChannel.id, 'argus_monitoring_reminder_v1');
      expect(reminderChannel.name, 'ARGUS切り忘れ通知');
      expect(reminderChannel.importance, Importance.high);
      expect(notifications.calls, [
        'initialize',
        'ensureAndroidChannel',
        'ensureAndroidChannel',
        'ensureAndroidChannel',
        'ensureAndroidChannel',
      ]);
      expect(notifier.badgeState.value, LocationStateStatus.near);
    });

    test(
        'showMonitoringNotification configures iOS silent list notification and dismisses it',
        () async {
      final notifications = FakeLocalNotificationsClient();
      final notifier = Notifier(
        notificationsClient: notifications,
        alarmPlayer: FakeAlarmPlayer(),
        vibrationPlayer: FakeVibrationPlayer(),
        isAndroid: () => false,
      );

      await notifier.showMonitoringNotification();
      expect(notifications.shownIds, [Notifier.monitoringNotificationId]);
      final call = notifications.showCalls.single;
      expect(call.title, 'レース中');
      expect(call.body, 'ARGUSが位置情報を監視しています');

      final ios = call.details.iOS!;
      expect(ios.presentBanner, isFalse);
      expect(ios.presentList, isTrue);
      expect(ios.presentSound, isFalse);
      expect(ios.presentBadge, isFalse);
      expect(ios.interruptionLevel, InterruptionLevel.passive);

      await notifier.dismissMonitoringNotification();
      expect(notifications.cancelledIds, [Notifier.monitoringNotificationId]);
    });

    test(
        'showMonitoringNotification skips duplicate notification on Android where geolocator owns foreground service notification',
        () async {
      final notifications = FakeLocalNotificationsClient();
      final notifier = Notifier(
        notificationsClient: notifications,
        alarmPlayer: FakeAlarmPlayer(),
        vibrationPlayer: FakeVibrationPlayer(),
        isAndroid: () => true,
      );

      await notifier.showMonitoringNotification();
      await notifier.dismissMonitoringNotification();
      expect(notifications.shownIds, isEmpty);
      expect(notifications.cancelledIds, isEmpty);
    });

    test(
        'showForgottenMonitoringReminder sends alert notification and dismisses it',
        () async {
      final notifications = FakeLocalNotificationsClient();
      final notifier = Notifier(
        notificationsClient: notifications,
        alarmPlayer: FakeAlarmPlayer(),
        vibrationPlayer: FakeVibrationPlayer(),
      );

      await notifier.showForgottenMonitoringReminder();
      expect(
        notifications.shownIds,
        [Notifier.forgottenReminderNotificationId],
      );
      final call = notifications.showCalls.single;
      expect(call.title, 'アプリを切り忘れていませんか？');
      expect(call.body, contains('3時間'));
      final android = call.details.android!;
      expect(android.channelId, 'argus_monitoring_reminder_v1');
      expect(android.importance, Importance.high);
      expect(android.visibility, NotificationVisibility.public);
      final ios = call.details.iOS!;
      expect(ios.presentBanner, isTrue);
      expect(ios.presentList, isTrue);
      expect(ios.presentSound, isTrue);
      expect(ios.interruptionLevel, InterruptionLevel.active);

      await notifier.dismissForgottenMonitoringReminder();
      expect(
        notifications.cancelledIds,
        [Notifier.forgottenReminderNotificationId],
      );
    });

    test(
        'GARMIN transfer notification uses its own channel without alarm playback',
        () async {
      final notifications = FakeLocalNotificationsClient();
      final alarm = FakeAlarmPlayer();
      final vibration = FakeVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: notifications,
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      await notifier.notifyGarminTransferComplete(
        deviceName: 'ForeAthlete 55',
        fileName: '千葉大.geojson',
      );

      expect(notifications.shownIds, [1002]);
      final shown = notifications.showCalls.single;
      expect(shown.title, 'GARMINへの送信完了');
      expect(shown.body, 'ForeAthlete 55に千葉大.geojsonを保存しました。');
      expect(shown.details.android?.channelId, 'argus_garmin_transfer_v1');
      expect(shown.details.android?.importance, Importance.high);
      expect(alarm.playCount, 0);
      expect(vibration.startCount, 0);
    });

    test('notifyOuter uses audible time-sensitive iOS notification', () async {
      final notifications = FakeLocalNotificationsClient();
      final notifier = Notifier(
        notificationsClient: notifications,
        alarmPlayer: FakeAlarmPlayer(),
        vibrationPlayer: FakeVibrationPlayer(),
      );

      await notifier.notifyOuter();

      expect(notifications.lastShownDetails?.android?.playSound, isFalse);
      expect(notifications.lastShownDetails?.android?.sound, isNull);
      expect(notifications.lastShownDetails?.iOS?.presentSound, isFalse);
      expect(
        notifications.lastShownDetails?.iOS?.sound,
        'alarm.caf',
      );
      expect(
        notifications.lastShownDetails?.iOS?.interruptionLevel,
        InterruptionLevel.timeSensitive,
      );
    });

    test('stopAlarm always asks native players to stop', () async {
      final alarm = FakeAlarmPlayer();
      final vibration = FakeVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: FakeLocalNotificationsClient(),
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      await notifier.stopAlarm();

      expect(alarm.stopCount, 1);
      expect(vibration.stopCount, 1);
    });

    test('dismissOuterAlert stops native players even when not marked alarming',
        () async {
      final notifications = FakeLocalNotificationsClient();
      final alarm = FakeAlarmPlayer();
      final vibration = FakeVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: notifications,
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      await notifier.dismissOuterAlert();

      expect(notifications.cancelledIds, [1001]);
      expect(alarm.stopCount, 1);
      expect(vibration.stopCount, 1);
    });

    test('stopAlarm suppresses an in-flight resumeAlarm', () async {
      final alarm = _BlockingAlarmPlayer();
      final vibration = FakeVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: FakeLocalNotificationsClient(),
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      final resumeFuture = notifier.resumeAlarm();
      await alarm.startEntered.future;

      final stopFuture = notifier.stopAlarm();
      alarm.allowStart.complete();
      await resumeFuture;
      await stopFuture;

      expect(alarm.playCount, 1);
      expect(alarm.stopCount, greaterThanOrEqualTo(1));
      expect(vibration.startCount, 0);
      expect(vibration.stopCount, 1);

      await notifier.resumeAlarm();

      expect(alarm.playCount, 2);
      expect(vibration.startCount, 1);
    });

    test('resumeAlarm can retry after playback start fails', () async {
      final alarm = _FailOnceAlarmPlayer();
      final vibration = FakeVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: FakeLocalNotificationsClient(),
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      await expectLater(notifier.resumeAlarm(), throwsStateError);
      expect(alarm.playCount, 1);
      expect(alarm.stopCount, 1);
      expect(vibration.startCount, 0);
      expect(vibration.stopCount, 1);

      await notifier.resumeAlarm();

      expect(alarm.playCount, 2);
      expect(vibration.startCount, 1);
    });

    test('stopAlarm suppresses an in-flight vibration start', () async {
      final alarm = FakeAlarmPlayer();
      final vibration = _BlockingVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: FakeLocalNotificationsClient(),
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      final resumeFuture = notifier.resumeAlarm();
      await vibration.startEntered.future;

      final stopFuture = notifier.stopAlarm();
      vibration.allowStart.complete();
      await resumeFuture;
      await stopFuture;

      expect(alarm.stopCount, greaterThanOrEqualTo(2));
      expect(vibration.stopCount, greaterThanOrEqualTo(2));
    });

    test('dismissOuterAlert suppresses notifyOuter alarm resume', () async {
      final notifications = _BlockingLocalNotificationsClient();
      final alarm = FakeAlarmPlayer();
      final vibration = FakeVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: notifications,
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      final notifyFuture = notifier.notifyOuter();
      await notifications.showEntered.future;

      final dismissFuture = notifier.dismissOuterAlert();
      notifications.allowShow.complete();
      await notifyFuture;
      await dismissFuture;

      expect(notifications.shownIds, [1001]);
      expect(notifications.cancelledIds, [1001]);
      expect(alarm.playCount, 0);
      expect(alarm.stopCount, 1);
      expect(vibration.startCount, 0);
      expect(vibration.stopCount, 1);
    });

    test('stopAlarm suppresses an in-flight resumeAlarm after vibration starts',
        () async {
      final alarm = FakeAlarmPlayer();
      final vibration = _BlockingVibrationPlayer();
      final notifier = Notifier(
        notificationsClient: FakeLocalNotificationsClient(),
        alarmPlayer: alarm,
        vibrationPlayer: vibration,
      );

      final resumeFuture = notifier.resumeAlarm();
      await vibration.startEntered.future;

      final stopFuture = notifier.stopAlarm();
      vibration.allowStart.complete();
      await resumeFuture;
      await stopFuture;

      expect(alarm.playCount, 1);
      expect(alarm.stopCount, greaterThanOrEqualTo(1));
      expect(vibration.startCount, 1);
      expect(vibration.stopCount, 2);
    });

    test('setAlarmVolume preserves platform client and clamps volume',
        () async {
      final platform = _RecordingAlarmPlatformClient();
      final notifier = Notifier(
        notificationsClient: FakeLocalNotificationsClient(),
        alarmPlayer: NativeAlarmPlayer(
          platformClient: platform,
          isAndroid: true,
        ),
        vibrationPlayer: FakeVibrationPlayer(),
      );

      notifier.setAlarmVolume(2);
      await notifier.resumeAlarm();

      expect(platform.playVolumes, [1.0]);
    });

    test('NativeAlarmPlayer uses injected Android platform client', () async {
      final platform = _RecordingAlarmPlatformClient();
      final player = NativeAlarmPlayer(
        volume: -1,
        platformClient: platform,
        isAndroid: true,
      );

      await player.start();
      await player.stop();

      expect(platform.playVolumes, [0.0]);
      expect(platform.stopCount, 1);
    });

    test('NativeAlarmPlayer uses injected iOS platform client', () async {
      final platform = _RecordingAlarmPlatformClient();
      final player = NativeAlarmPlayer(
        volume: 0.4,
        platformClient: platform,
        isAndroid: false,
        isIOS: true,
      );

      await player.start();
      await player.stop();

      expect(platform.playVolumes, [0.4]);
      expect(platform.stopCount, 1);
    });

    test('NativeAlarmPlayer copyWith keeps existing volume when omitted',
        () async {
      final platform = _RecordingAlarmPlatformClient();
      final player = NativeAlarmPlayer(
        volume: 0.4,
        platformClient: platform,
        isAndroid: true,
      ).copyWith();

      await player.start();

      expect(platform.playVolumes, [0.4]);
    });

    test('NativeAlarmPlayer rejects non-mobile playback fallback', () async {
      const player = NativeAlarmPlayer(
        isAndroid: false,
        isIOS: false,
      );

      await expectLater(player.start(), throwsA(isA<UnsupportedError>()));
      await player.stop();
    });

    test('MethodChannelAlarmClient sends alarm channel methods', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('argus/alarm'),
        (call) async {
          calls.add(call);
          if (call.method == 'getAlarmVolumeState') {
            return <String, Object?>{
              'current': 2,
              'max': 10,
              'percent': 0.2,
            };
          }
          if (call.method == 'openSoundSettings') {
            return true;
          }
          return null;
        },
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(const MethodChannel('argus/alarm'), null);
      });

      const client = MethodChannelAlarmClient();
      await client.play(volume: 0.25);
      await client.stop();
      final volumeState = await client.getAlarmVolumeState();
      final opened = await client.openSoundSettings();

      expect(calls.map((call) => call.method), [
        'play',
        'stop',
        'getAlarmVolumeState',
        'openSoundSettings',
      ]);
      expect(calls.first.arguments, {'volume': 0.25});
      expect(volumeState.current, 2);
      expect(volumeState.max, 10);
      expect(volumeState.percent, 0.2);
      expect(opened, isTrue);
    });

    test('MethodChannelAlarmClient forwards snooze reminder methods', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('argus/alarm'),
        (call) async {
          calls.add(call);
          switch (call.method) {
            case 'supportsAlarmKit':
              return true;
            case 'prepareSnooze':
              return true;
            case 'scheduleSnooze':
              return 'AlarmKit';
            case 'cancelSnooze':
              return null;
          }
          return null;
        },
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(const MethodChannel('argus/alarm'), null);
      });

      const client = MethodChannelAlarmClient();
      expect(await client.supportsAlarmKit(), isTrue);
      expect(await client.prepareSnooze(), isTrue);
      expect(await client.scheduleSnooze(durationSeconds: 20), 'AlarmKit');
      await client.cancelSnooze();

      expect(calls.map((call) => call.method), [
        'supportsAlarmKit',
        'prepareSnooze',
        'scheduleSnooze',
        'cancelSnooze',
      ]);
      expect(calls[2].arguments, {'durationSeconds': 20});
    });

    test('AlarmVolumeState validates MethodChannel maps', () {
      expect(
        AlarmVolumeState.fromMap(
          const <Object?, Object?>{
            'current': 3,
            'max': 6,
            'percent': 0.5,
          },
        ).percent,
        0.5,
      );
      expect(
        () => AlarmVolumeState.fromMap(
          const <Object?, Object?>{
            'current': 3,
            'max': 6,
          },
        ),
        throwsFormatException,
      );
      expect(
        () => AlarmVolumeState.fromMap(
          const <Object?, Object?>{
            'current': 3.0,
            'max': 6,
            'percent': 0.5,
          },
        ),
        throwsFormatException,
      );
    });

    test('MethodChannelAlarmClient rejects missing alarm volume state',
        () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('argus/alarm'),
        (call) async {
          if (call.method == 'getAlarmVolumeState') {
            return null;
          }
          return null;
        },
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(const MethodChannel('argus/alarm'), null);
      });

      const client = MethodChannelAlarmClient();

      expect(client.getAlarmVolumeState(), throwsFormatException);
    });

    test('MethodChannelAlarmClient returns false when sound settings is null',
        () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('argus/alarm'),
        (call) async => null,
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(const MethodChannel('argus/alarm'), null);
      });

      const client = MethodChannelAlarmClient();

      expect(await client.openSoundSettings(), isFalse);
    });

    test('MethodChannelVibrationClient sends start and stop methods', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('argus/alarm'),
        (call) async {
          calls.add(call);
          return null;
        },
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(const MethodChannel('argus/alarm'), null);
      });

      const client = MethodChannelVibrationClient();
      await client.startPattern();
      await client.stop();

      expect(calls.map((call) => call.method), [
        'startVibration',
        'stopVibration',
      ]);
    });

    test('NativeVibrationPlayer uses injected mobile platform client',
        () async {
      final platform = _RecordingVibrationPlatformClient();
      const nonMobilePlayer = NativeVibrationPlayer(
        isAndroid: false,
        isIOS: false,
      );
      final mobilePlayer = NativeVibrationPlayer(
        platformClient: platform,
        isAndroid: true,
      );

      await nonMobilePlayer.start();
      await nonMobilePlayer.stop();
      await mobilePlayer.start();
      await mobilePlayer.stop();

      expect(platform.startCount, 1);
      expect(platform.stopCount, 1);
    });
  });
}

class _BlockingAlarmPlayer extends FakeAlarmPlayer {
  final Completer<void> startEntered = Completer<void>();
  final Completer<void> allowStart = Completer<void>();

  @override
  Future<void> start() async {
    playCount += 1;
    if (!startEntered.isCompleted) {
      startEntered.complete();
    }
    await allowStart.future;
  }
}

class _BlockOnSecondStartAlarmPlayer extends FakeAlarmPlayer {
  final Completer<void> secondStartEntered = Completer<void>();
  final Completer<void> allowSecondStart = Completer<void>();

  @override
  Future<void> start() async {
    playCount += 1;
    if (playCount == 2) {
      secondStartEntered.complete();
      await allowSecondStart.future;
    }
  }
}

class _FailSecondStartAlarmPlayer extends FakeAlarmPlayer {
  @override
  Future<void> start() async {
    playCount += 1;
    if (playCount == 2) {
      throw StateError('reassert failed');
    }
  }
}

class _FailOnceAlarmPlayer extends FakeAlarmPlayer {
  bool _shouldFail = true;

  @override
  Future<void> start() async {
    playCount += 1;
    if (_shouldFail) {
      _shouldFail = false;
      throw StateError('playback failed');
    }
  }
}

class _BlockingVibrationPlayer extends FakeVibrationPlayer {
  final Completer<void> startEntered = Completer<void>();
  final Completer<void> allowStart = Completer<void>();

  @override
  Future<void> start() async {
    startCount += 1;
    if (!startEntered.isCompleted) {
      startEntered.complete();
    }
    await allowStart.future;
  }
}

class _BlockingLocalNotificationsClient extends FakeLocalNotificationsClient {
  final Completer<void> showEntered = Completer<void>();
  final Completer<void> allowShow = Completer<void>();

  @override
  Future<void> show(
    int id,
    String? title,
    String? body,
    NotificationDetails details,
  ) async {
    shownIds.add(id);
    if (!showEntered.isCompleted) {
      showEntered.complete();
    }
    await allowShow.future;
  }
}

class _RecordingAlarmPlatformClient implements AlarmPlatformClient {
  final List<double> playVolumes = <double>[];
  int stopCount = 0;

  @override
  Future<void> play({required double volume}) async {
    playVolumes.add(volume);
  }

  @override
  Future<void> stop() async {
    stopCount += 1;
  }
}

class _RecordingVibrationPlatformClient implements VibrationPlatformClient {
  int startCount = 0;
  int stopCount = 0;

  @override
  Future<void> startPattern() async {
    startCount += 1;
  }

  @override
  Future<void> stop() async {
    stopCount += 1;
  }
}
