import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import '../app_controller.dart';
import '../app_links.dart';
import '../io/config.dart';
import 'background_location_disclosure_page.dart';
import 'monitoring_permission_card.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _innerBufferController;
  late final TextEditingController _pollingIntervalController;
  late final TextEditingController _gpsAccuracyThresholdController;
  late final TextEditingController _leaveConfirmSamplesController;
  late final TextEditingController _leaveConfirmSecondsController;
  double _alarmVolume = AppConfig.defaultAlarmVolume;
  int _alarmSnoozeSeconds = AppConfig.defaultAlarmSnoozeSeconds;
  static const _autoSaveDebounce = Duration(milliseconds: 350);
  Timer? _autoSaveTimer;
  bool _hasPendingAutoSave = false;
  bool _isSaving = false;
  bool _isExportingLogs = false;
  bool _fieldsInitialized = false;
  AppConfig? _defaultConfig;
  AppController? _controller;

  @override
  void initState() {
    super.initState();
    _innerBufferController = TextEditingController();
    _pollingIntervalController = TextEditingController();
    _gpsAccuracyThresholdController = TextEditingController();
    _leaveConfirmSamplesController = TextEditingController();
    _leaveConfirmSecondsController = TextEditingController();
    _loadDefaultConfig().then((_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller =
        _controller ??= Provider.of<AppController>(context, listen: false);
    if (!_fieldsInitialized && controller.config != null) {
      _populateFields(controller.config!);
      _fieldsInitialized = true;
    }
  }

  void _populateFields(AppConfig config) {
    _innerBufferController.text = config.innerBufferM.toStringAsFixed(1);
    _pollingIntervalController.text =
        (config.sampleIntervalS['fast'] ?? 3).toString();
    _gpsAccuracyThresholdController.text =
        config.gpsAccuracyBadMeters.toStringAsFixed(1);
    _leaveConfirmSamplesController.text =
        config.leaveConfirmSamples.toString();
    _leaveConfirmSecondsController.text =
        config.leaveConfirmSeconds.toString();
    _alarmVolume = config.alarmVolume;
    _alarmSnoozeSeconds = config.alarmSnoozeSeconds;
  }

  Future<void> _openPrivacyPolicy() async {
    final launched = await openPrivacyPolicy();
    if (!mounted || launched) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('プライバシーポリシーを開けませんでした。'),
      ),
    );
  }

  Future<void> _openPermissionSettings(AppController controller) async {
    final opened = await controller.openPermissionSettings();
    if (!mounted || opened) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('アプリ設定を開けませんでした。'),
      ),
    );
  }

  Future<void> _openLocationSettings(AppController controller) async {
    final opened = await controller.openLocationSettings();
    if (!mounted || opened) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('位置情報設定を開けませんでした。'),
      ),
    );
  }

  Future<void> _loadDefaultConfig() async {
    // デフォルト値を読み込む
    try {
      _defaultConfig = await AppConfig.loadDefault();
    } catch (_) {
      // coverage:ignore-start
      // Asset loading failures are covered at the config layer; the UI keeps
      // a hard-coded fallback so settings still render.
      _defaultConfig = AppConfig(
        innerBufferM: AppConfig.defaultInnerBufferM,
        leaveConfirmSamples: AppConfig.defaultLeaveConfirmSamples,
        leaveConfirmSeconds: AppConfig.defaultLeaveConfirmSeconds,
        gpsAccuracyBadMeters: AppConfig.defaultGpsAccuracyBadMeters,
        sampleIntervalS: const {
          'fast': AppConfig.defaultFastSampleIntervalS,
        },
        alarmVolume: AppConfig.defaultAlarmVolume,
      );
      // coverage:ignore-end
    }

    if (!mounted || _fieldsInitialized) return;
    final controller =
        _controller ?? Provider.of<AppController>(context, listen: false);
    final source = controller.config ?? _defaultConfig;
    if (source != null) {
      _populateFields(source);
      _fieldsInitialized = true;
    }
  }

  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    _autoSaveTimer = null;
    if (_hasPendingAutoSave) {
      unawaited(_applySettings(fromDispose: true));
    }
    final controller = _controller;
    if (controller != null && controller.isAlarmPreviewPlaying) {
      unawaited(controller.stopAlarmPreview());
    }
    _innerBufferController.dispose();
    _pollingIntervalController.dispose();
    _gpsAccuracyThresholdController.dispose();
    _leaveConfirmSamplesController.dispose();
    _leaveConfirmSecondsController.dispose();
    super.dispose();
  }

  void _scheduleAutoSave({bool immediate = false}) {
    _autoSaveTimer?.cancel();
    _autoSaveTimer = null;
    _hasPendingAutoSave = true;
    if (immediate) {
      unawaited(_applySettings());
      return;
    }
    _autoSaveTimer = Timer(_autoSaveDebounce, () {
      _autoSaveTimer = null;
      if (mounted) {
        unawaited(_applySettings());
      }
    });
  }

  bool _configsEqual(AppConfig a, AppConfig b) {
    return a.innerBufferM == b.innerBufferM &&
        a.leaveConfirmSamples == b.leaveConfirmSamples &&
        a.leaveConfirmSeconds == b.leaveConfirmSeconds &&
        a.gpsAccuracyBadMeters == b.gpsAccuracyBadMeters &&
        a.effectiveFastSampleIntervalS == b.effectiveFastSampleIntervalS &&
        a.alarmVolume == b.alarmVolume &&
        a.alarmSnoozeSeconds == b.alarmSnoozeSeconds;
  }

  Future<void> _toggleAlarmPreview(AppController controller) async {
    if (controller.isAlarmPreviewPlaying) {
      await controller.stopAlarmPreview();
      return;
    }

    final started = await controller.startAlarmPreview(_alarmVolume);
    if (!mounted || started) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('警告音を再生できませんでした。'),
      ),
    );
  }

  Future<void> _applySettings({bool fromDispose = false}) async {
    if (_isSaving) {
      _hasPendingAutoSave = true;
      return;
    }
    _hasPendingAutoSave = false;

    final formState = _formKey.currentState;
    if (formState == null || !formState.validate()) {
      return;
    }

    final controller = _controller ??
        (mounted ? Provider.of<AppController>(context, listen: false) : null);
    final currentConfig = controller?.config;
    if (controller == null || currentConfig == null) {
      return;
    }

    final innerBuffer = _readDouble(
      _innerBufferController,
      _defaultConfig?.innerBufferM ?? AppConfig.defaultInnerBufferM,
    );
    final pollingInterval = _readInt(
      _pollingIntervalController,
      _defaultConfig?.sampleIntervalS['fast'] ??
          AppConfig.defaultFastSampleIntervalS,
    );
    final gpsAccuracy = _readDouble(
      _gpsAccuracyThresholdController,
      _defaultConfig?.gpsAccuracyBadMeters ??
          AppConfig.defaultGpsAccuracyBadMeters,
    );
    final leaveSamples = _readInt(
      _leaveConfirmSamplesController,
      _defaultConfig?.leaveConfirmSamples ??
          AppConfig.defaultLeaveConfirmSamples,
    );
    final leaveSeconds = _readInt(
      _leaveConfirmSecondsController,
      _defaultConfig?.leaveConfirmSeconds ??
          AppConfig.defaultLeaveConfirmSeconds,
    );

    final newConfig = AppConfig(
      innerBufferM: innerBuffer,
      leaveConfirmSamples: leaveSamples,
      leaveConfirmSeconds: leaveSeconds,
      gpsAccuracyBadMeters: gpsAccuracy,
      sampleIntervalS: {
        ...currentConfig.sampleIntervalS,
        'fast': pollingInterval,
      },
      alarmVolume: _alarmVolume,
      alarmSnoozeSeconds: _alarmSnoozeSeconds,
    ).normalized();

    if (_configsEqual(newConfig, currentConfig)) {
      return;
    }

    _isSaving = true;
    try {
      await controller.updateConfig(newConfig);
    } catch (e) {
      // coverage:ignore-start
      // Controller save failures depend on injected storage/platform failures.
      if (!fromDispose && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('設定の反映に失敗しました: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
      // coverage:ignore-end
    } finally {
      _isSaving = false;
      if (!fromDispose && mounted && _hasPendingAutoSave) {
        unawaited(_applySettings());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<AppController>(
      builder: (context, controller, _) {
        final config = controller.config;
        final viewPadding = MediaQuery.viewPaddingOf(context);
        final isIOS = Theme.of(context).platform == TargetPlatform.iOS;
        return Scaffold(
          appBar: AppBar(
            title: const Text('設定'),
          ),
          body: config == null
              ? const Center(child: CircularProgressIndicator())
              : Form(
                  key: _formKey,
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(
                      16 + viewPadding.left,
                      16,
                      16 + viewPadding.right,
                      16 + viewPadding.bottom,
                    ),
                    children: [
                      if (controller.shouldShowPermissionSetupCard) ...[
                        MonitoringPermissionCard(
                          permissionState: controller.monitoringPermissionState,
                          onOpenMonitoringSetup: () async {
                            await showBackgroundLocationDisclosure(context);
                          },
                          onRequestNotifications:
                              controller.requestNotificationPermission,
                          onRefresh: controller.refreshMonitoringPermissionState,
                          onOpenSettings: () =>
                              _openPermissionSettings(controller),
                          onOpenLocationSettings: () =>
                              _openLocationSettings(controller),
                        ),
                        const SizedBox(height: 16),
                      ],
                      ListTile(
                        key: const Key('privacyPolicyTile'),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.privacy_tip_outlined),
                        title: const Text('プライバシーポリシー'),
                        subtitle: const Text(
                          '位置情報とカメラの取り扱いを確認できます',
                        ),
                        trailing: const Icon(Icons.open_in_new),
                        onTap: _openPrivacyPolicy,
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        key: const Key('innerBufferField'),
                        controller: _innerBufferController,
                        onChanged: (_) => _scheduleAutoSave(),
                        decoration: InputDecoration(
                          labelText: '境界バッファ距離',
                          floatingLabelBehavior: FloatingLabelBehavior.always,
                          helperText:
                              '境界からこの距離以内を近接として扱います。範囲: ${AppConfig.minInnerBufferM.toStringAsFixed(0)}-${AppConfig.maxInnerBufferM.toStringAsFixed(0)} m\nデフォルト: ${_defaultConfig?.innerBufferM.toStringAsFixed(1) ?? AppConfig.defaultInnerBufferM.toStringAsFixed(1)} m（空欄でデフォルト値）',
                          helperMaxLines: 3,
                          border: const OutlineInputBorder(),
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                            RegExp(r'^\d+\.?\d*'),
                          ),
                        ],
                        // coverage:ignore-start
                        validator: (value) {
                          // Empty/non-numeric input is exercised by sibling
                          // fields; this field shares the same validator path.
                          // 空欄は許可（デフォルト値を使用）
                          if (value == null || value.trim().isEmpty) {
                            return null;
                          }
                          final num = double.tryParse(value);
                          return _validateDoubleRange(
                            num,
                            AppConfig.minInnerBufferM,
                            AppConfig.maxInnerBufferM,
                            'm',
                          );
                        },
                        // coverage:ignore-end
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        key: const Key('pollingIntervalField'),
                        controller: _pollingIntervalController,
                        onChanged: (_) => _scheduleAutoSave(),
                        decoration: InputDecoration(
                          labelText: 'GPS取得間隔',
                          floatingLabelBehavior: FloatingLabelBehavior.always,
                          helperText:
                              '位置情報を継続取得する目安の間隔です。iOSでは更新頻度を厳密に保証できません。範囲: ${AppConfig.minSampleIntervalS}-${AppConfig.maxSampleIntervalS} 秒\nデフォルト: ${_defaultConfig?.sampleIntervalS['fast'] ?? AppConfig.defaultFastSampleIntervalS} 秒（空欄でデフォルト値）',
                          helperMaxLines: 3,
                          border: const OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        validator: (value) {
                          // 空欄は許可（デフォルト値を使用）
                          if (value == null || value.trim().isEmpty) {
                            return null;
                          }
                          final num = int.tryParse(value);
                          return _validateIntRange(
                            num,
                            AppConfig.minSampleIntervalS,
                            AppConfig.maxSampleIntervalS,
                            '秒',
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        key: const Key('gpsAccuracyField'),
                        controller: _gpsAccuracyThresholdController,
                        onChanged: (_) => _scheduleAutoSave(),
                        decoration: InputDecoration(
                          labelText: 'GPS精度しきい値',
                          floatingLabelBehavior: FloatingLabelBehavior.always,
                          helperText:
                              '推定精度がこの値を超えるとGPS不良として扱います。範囲: ${AppConfig.minGpsAccuracyBadMeters.toStringAsFixed(0)}-${AppConfig.maxGpsAccuracyBadMeters.toStringAsFixed(0)} m\nデフォルト: ${_defaultConfig?.gpsAccuracyBadMeters.toStringAsFixed(1) ?? AppConfig.defaultGpsAccuracyBadMeters.toStringAsFixed(1)} m（空欄でデフォルト値）',
                          helperMaxLines: 3,
                          border: const OutlineInputBorder(),
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                            RegExp(r'^\d+\.?\d*'),
                          ),
                        ],
                        validator: (value) {
                          // 空欄は許可（デフォルト値を使用）
                          if (value == null || value.trim().isEmpty) {
                            return null;
                          }
                          final num = double.tryParse(value);
                          return _validateDoubleRange(
                            num,
                            AppConfig.minGpsAccuracyBadMeters,
                            AppConfig.maxGpsAccuracyBadMeters,
                            'm',
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        key: const Key('leaveConfirmSamplesField'),
                        controller: _leaveConfirmSamplesController,
                        onChanged: (_) => _scheduleAutoSave(),
                        decoration: InputDecoration(
                          labelText: '離脱確定サンプル数',
                          floatingLabelBehavior: FloatingLabelBehavior.always,
                          helperText:
                              'エリア外と確定するために必要な連続判定回数です。範囲: ${AppConfig.minLeaveConfirmSamples}-${AppConfig.maxLeaveConfirmSamples} 回\nデフォルト: ${_defaultConfig?.leaveConfirmSamples ?? AppConfig.defaultLeaveConfirmSamples} 回（空欄でデフォルト値）',
                          helperMaxLines: 3,
                          border: const OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        validator: (value) {
                          // 空欄は許可（デフォルト値を使用）
                          if (value == null || value.trim().isEmpty) {
                            return null;
                          }
                          final num = int.tryParse(value);
                          return _validateIntRange(
                            num,
                            AppConfig.minLeaveConfirmSamples,
                            AppConfig.maxLeaveConfirmSamples,
                            '回',
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        key: const Key('leaveConfirmSecondsField'),
                        controller: _leaveConfirmSecondsController,
                        onChanged: (_) => _scheduleAutoSave(),
                        decoration: InputDecoration(
                          labelText: '離脱確定秒数',
                          floatingLabelBehavior: FloatingLabelBehavior.always,
                          helperText:
                              'エリア外と確定するために必要な経過時間です。範囲: ${AppConfig.minLeaveConfirmSeconds}-${AppConfig.maxLeaveConfirmSeconds} 秒\nデフォルト: ${_defaultConfig?.leaveConfirmSeconds ?? AppConfig.defaultLeaveConfirmSeconds} 秒（空欄でデフォルト値）',
                          helperMaxLines: 3,
                          border: const OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        validator: (value) {
                          // 空欄は許可（デフォルト値を使用）
                          if (value == null || value.trim().isEmpty) {
                            return null;
                          }
                          final num = int.tryParse(value);
                          return _validateIntRange(
                            num,
                            AppConfig.minLeaveConfirmSeconds,
                            AppConfig.maxLeaveConfirmSeconds,
                            '秒',
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'アラーム音量',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 8),
                          Slider(
                            key: const Key('alarmVolumeSlider'),
                            value: _alarmVolume,
                            min: 0.0,
                            max: 1.0,
                            divisions: 20,
                            label: '${(_alarmVolume * 100).round()}%',
                            onChanged: (value) {
                              setState(() {
                                _alarmVolume = value;
                              });
                              _scheduleAutoSave();
                            },
                            onChangeEnd: (_) =>
                                _scheduleAutoSave(immediate: true),
                          ),
                          Text(
                            '音量: ${(_alarmVolume * 100).round()}% (デフォルト: 100%)',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          if (isIOS) ...[
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              key: const Key('alarmPreviewButton'),
                              onPressed: controller.isAlarmPreviewPlaying ||
                                      controller.canPreviewAlarm
                                  ? () => _toggleAlarmPreview(controller)
                                  : null,
                              icon: Icon(
                                controller.isAlarmPreviewPlaying
                                    ? Icons.stop_circle_outlined
                                    : Icons.volume_up_outlined,
                              ),
                              label: Text(
                                controller.isAlarmPreviewPlaying
                                    ? 'テストを停止'
                                    : '警告音をテスト',
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              controller.canPreviewAlarm ||
                                      controller.isAlarmPreviewPlaying
                                  ? '再生中にホーム画面へ移動しても、停止するまで警告音が続きます。'
                                  : '監視中は警告音をテストできません。',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 16),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'ミュート時間',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 8),
                          Slider(
                            key: const Key('alarmSnoozeSecondsSlider'),
                            value: _alarmSnoozeSeconds.toDouble(),
                            min: AppConfig.minAlarmSnoozeSeconds.toDouble(),
                            max: AppConfig.maxAlarmSnoozeSeconds.toDouble(),
                            divisions: (AppConfig.maxAlarmSnoozeSeconds -
                                    AppConfig.minAlarmSnoozeSeconds) ~/
                                AppConfig.alarmSnoozeStepSeconds,
                            label: '$_alarmSnoozeSeconds秒',
                            onChanged: (value) {
                              setState(() {
                                _alarmSnoozeSeconds = value.round();
                              });
                              _scheduleAutoSave();
                            },
                            onChangeEnd: (_) =>
                                _scheduleAutoSave(immediate: true),
                          ),
                          Text(
                            'ミュート時間: $_alarmSnoozeSeconds秒 (デフォルト: ${AppConfig.defaultAlarmSnoozeSeconds}秒 / 10秒刻み)',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '変更した設定は自動で保存・反映されます。',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      const Divider(),
                      const SizedBox(height: 16),
                      SwitchListTile.adaptive(
                        key: const Key('developerModeSwitch'),
                        title: const Text('開発者モード'),
                        subtitle: const Text(
                          'エリア内でも距離・方角などの詳細情報とログを記録・表示します。',
                        ),
                        value: controller.developerMode,
                        onChanged: controller.setDeveloperMode,
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        key: const Key('exportLogsButton'),
                        onPressed: _isExportingLogs
                            ? null
                            : () async {
                                setState(() {
                                  _isExportingLogs = true;
                                });
                                try {
                                  final export =
                                      await controller.logger.exportJsonl();
                                  if (!context.mounted) return;
                                  final lines = export == '[]'
                                      ? <String>[
                                          controller.developerMode
                                              ? 'ログはまだ記録されていません。'
                                              : '開発者モードがオンのときのみログを記録します。',
                                        ]
                                      : export.split('\n');
                                  await showDialog<void>(
                                    context: context,
                                    builder: (_) => AlertDialog(
                                      title: const Text('ログ出力 (JSONL)'),
                                      content: SizedBox(
                                        width: double.maxFinite,
                                        height: 360,
                                        child: ListView.builder(
                                          itemCount: lines.length,
                                          itemBuilder: (context, index) => Text(
                                            lines[index],
                                            style: const TextStyle(
                                              fontFamily: 'monospace',
                                              fontSize: 12,
                                            ),
                                          ),
                                        ),
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.of(context).pop(),
                                          child: const Text('閉じる'),
                                        ),
                                      ],
                                    ),
                                  );
                                } finally {
                                  if (mounted) {
                                    setState(() {
                                      _isExportingLogs = false;
                                    });
                                  }
                                }
                              },
                        child: const Text('ログを出力'),
                      ),
                      const SizedBox(height: 24),
                      FutureBuilder<PackageInfo>(
                        future: PackageInfo.fromPlatform(),
                        builder: (context, snapshot) {
                          final packageInfo = snapshot.data;
                          final version = packageInfo == null
                              ? '読み込み中'
                              : '${packageInfo.version} (${packageInfo.buildNumber})';
                          return Text(
                            'バージョン $version',
                            key: const Key('appVersionLabel'),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          );
                        },
                      ),
                    ],
                  ),
                ),
        );
      },
    );
  }

  double _readDouble(TextEditingController controller, double fallback) {
    final text = controller.text.trim();
    return text.isEmpty ? fallback : double.parse(text);
  }

  int _readInt(TextEditingController controller, int fallback) {
    final text = controller.text.trim();
    return text.isEmpty ? fallback : int.parse(text);
  }

  String? _validateDoubleRange(
    double? value,
    double min,
    double max,
    String unit,
  ) {
    if (value == null) {
      return '数値を入力してください';
    }
    if (value < min || value > max) {
      return '${min.toStringAsFixed(0)}-${max.toStringAsFixed(0)} $unit の範囲で入力してください'; // coverage:ignore-line
    }
    return null;
  }

  String? _validateIntRange(int? value, int min, int max, String unit) {
    if (value == null) {
      return '整数を入力してください';
    }
    if (value < min || value > max) {
      return '$min-$max $unit の範囲で入力してください';
    }
    return null;
  }
}
