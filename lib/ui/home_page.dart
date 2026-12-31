import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_controller.dart';
import '../app_links.dart';
import '../geo/geo_model.dart';
import '../geo/geojson_validation_messages.dart';
import '../geo/geojson_validator.dart';
import '../io/config.dart';
import '../io/file_display_name.dart';
import '../io/log_entry.dart';
import '../state_machine/state.dart';
import 'background_location_disclosure_page.dart';
import 'compass_navigation_card.dart';
import 'monitoring_permission_card.dart';
import 'qr_generator_page.dart';
import 'qr_scanner_page.dart';
import 'settings_page.dart';

enum _LoadFileAction {
  geoJson,
  qrImage,
}

class HomePage extends StatelessWidget {
  const HomePage({super.key}); // coverage:ignore-line

  @override
  Widget build(BuildContext context) {
    return Consumer<AppController>(
      builder: (context, controller, _) {
        final snapshot = controller.snapshot;
        final showNav = controller.developerMode ||
            (snapshot.status == LocationStateStatus.outer &&
                controller.navigationEnabled);
        // エラーはSnackbarで出して自動フェード（エラーがあるときのみコールバック登録）
        if (controller.lastErrorMessage != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final msg = controller.lastErrorMessage;
            if (msg != null && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(msg),
                  behavior: SnackBarBehavior.floating,
                  duration: const Duration(seconds: 4),
                ),
              );
              controller.clearError();
            }
          });
        }

        final permissionCard = controller.shouldShowPermissionSetupCard
            ? MonitoringPermissionCard(
                permissionState: controller.monitoringPermissionState,
                onOpenMonitoringSetup: () async {
                  await showBackgroundLocationDisclosure(context);
                },
                onRequestNotifications:
                    controller.requestNotificationPermission,
                onRefresh: controller.refreshMonitoringPermissionState,
                onOpenSettings: () =>
                    _openPermissionSettings(context, controller),
                onOpenLocationSettings: () =>
                    _openLocationSettings(context, controller),
              )
            : null;

        return Scaffold(
          appBar: AppBar(
            centerTitle: true,
            toolbarHeight: 64,
            elevation: 0,
            title: const _BrandHeader(),
            actions: [
              const _OverflowMenu(),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: _HomeScrollableContent(
                controller: controller,
                snapshot: snapshot,
                permissionCard: permissionCard,
                showNavigationDetails: showNav,
              ),
            ),
          ),
          // 下部ナビは使用せず、円直下にボタンを配置する構成へ
        );
      },
    );
  }
}

Future<void> _openPermissionSettings(
  BuildContext context,
  AppController controller,
) async {
  final opened = await controller.openPermissionSettings();
  if (!context.mounted || opened) {
    return;
  }
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text('アプリ設定を開けませんでした。'),
      behavior: SnackBarBehavior.floating,
    ),
  );
}

Future<void> _openLocationSettings(
  BuildContext context,
  AppController controller,
) async {
  final opened = await controller.openLocationSettings();
  if (!context.mounted || opened) {
    return;
  }
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text('位置情報設定を開けませんでした。'),
      behavior: SnackBarBehavior.floating,
    ),
  );
}

class _HomeScrollableContent extends StatefulWidget {
  const _HomeScrollableContent({
    required this.controller,
    required this.snapshot,
    required this.permissionCard,
    required this.showNavigationDetails,
  });

  final AppController controller;
  final StateSnapshot snapshot;
  final Widget? permissionCard;
  final bool showNavigationDetails;

  @override
  State<_HomeScrollableContent> createState() => _HomeScrollableContentState();
}

class _HomeScrollableContentState extends State<_HomeScrollableContent>
    with SingleTickerProviderStateMixin {
  static const _holdDuration = Duration(seconds: 5);
  late final AnimationController _elapsed;

  @override
  void initState() {
    super.initState();
    // Keep a short arc visible until the finish timer fires.
    _elapsed = AnimationController(
      vsync: this,
      duration: _holdDuration + const Duration(milliseconds: 100),
      animationBehavior: AnimationBehavior.preserve,
    );
  }

  Timer? _timer;
  int? _pointer;

  void _startHold(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _elapsed.forward(from: 0);
    _timer = Timer(_holdDuration, () {
      _elapsed.value = 1;
      unawaited(widget.controller.stopMonitoring());
    });
  }

  void _release(PointerEvent event) {
    if (event.pointer == _pointer && _timer?.isActive == true) _resetHold();
  }

  void _resetHold() {
    _timer?.cancel();
    _pointer = null;
    _elapsed.reset();
  }

  @override
  void didUpdateWidget(_HomeScrollableContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_pointer != null &&
        (oldWidget.controller != widget.controller ||
            !_isMonitoringStatus(widget.snapshot.status))) {
      _resetHold();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _elapsed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final snapshot = widget.snapshot;
    final permissionCard = widget.permissionCard;
    final showNavigationDetails = widget.showNavigationDetails;
    final isDeveloperMode = controller.developerMode;
    final isMonitoring = _isMonitoringStatus(snapshot.status);
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 4),
                    if (permissionCard != null) ...[
                      permissionCard,
                      const SizedBox(height: 12),
                    ],
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _GpsAccuracyInfo(
                              accuracyM: snapshot.horizontalAccuracyM),
                          const SizedBox(height: 4),
                          _FileNameInfo(
                            fileName: controller.geoJsonFileName,
                            loaded: controller.geoJsonLoaded,
                          ),
                          if (controller.geoJsonValidation != null)
                            _ValidationSummary(
                                validation: controller.geoJsonValidation!),
                          SizedBox(height: showNavigationDetails ? 10 : 14),
                          _LargeStatusDisplay(
                            elapsed: isMonitoring ? _elapsed : null,
                            status: snapshot.status,
                            showCompass: showNavigationDetails,
                            availableHeight: constraints.maxHeight,
                            targetBearingDeg: snapshot.bearingToBoundaryDeg,
                            compassListenable: controller.compassListenable,
                            distanceToBoundaryM: snapshot.distanceToBoundaryM,
                            onTap: snapshot.status ==
                                    LocationStateStatus.waitStart
                                ? () {
                                    if (controller.canStartMonitoring) {
                                      unawaited(_startMonitoringAfterAlarmCheck(
                                        context,
                                        controller,
                                      ));
                                    } else {
                                      showBackgroundLocationDisclosure(context);
                                    }
                                  }
                                : null,
                          ),
                          const SizedBox(height: 10),
                          if (isMonitoring)
                            _HoldToFinishRaceButton(
                              onDown: _startHold,
                              onRelease: _release,
                            )
                          else
                            _BottomActions(
                              status: snapshot.status,
                              onLoadFile: () {
                                _showLoadFileSheet(context, controller);
                              },
                              onOpenQr: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => const QrScannerPage(),
                                  ),
                                );
                              },
                            ),
                          if (showNavigationDetails) ...[
                            if (snapshot.status ==
                                LocationStateStatus.outer) ...[
                              const SizedBox(height: 10),
                              _AlarmSnoozeAction(
                                isSnoozed: controller.isAlarmSnoozed,
                                snoozeSeconds: controller.alarmSnoozeSeconds,
                                onPressed: controller.canSnoozeAlarm
                                    ? controller.snoozeAlarmForOneMinute
                                    : null,
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                    if (isDeveloperMode) ...[
                      const Divider(),
                      const SizedBox(height: 8),
                      _DeveloperDetails(
                        controller: controller,
                        snapshot: snapshot,
                      ),
                    ],
                  ],
                ),
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: _CreditFooter(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

enum _AlarmVolumeDialogAction {
  recheck,
  cancel,
}

Future<void> _startMonitoringAfterAlarmCheck(
  BuildContext context,
  AppController controller,
) async {
  final canStart = await controller.canStartWithCurrentAlarmVolume();
  if (!context.mounted) {
    return;
  }
  if (canStart) {
    await _confirmAppAlarmVolumeAndStart(context, controller);
    return;
  }

  if (controller.isIOS) {
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('メディア音量が低くなっています'),
        content: const Text('警告音が聞こえにくい場合があります。コントロールセンターで音量を上げてください。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('戻る')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('監視を開始')),
        ],
      ),
    );
    if (proceed == true && context.mounted) {
      await _confirmAppAlarmVolumeAndStart(context, controller);
    }
    return;
  }
  await _showAlarmVolumeGuidanceDialog(context, controller);
}

Future<void> _confirmAppAlarmVolumeAndStart(
  BuildContext context,
  AppController controller,
) async {
  final currentPercent =
      ((controller.config?.alarmVolume ?? AppConfig.defaultAlarmVolume) * 100)
          .round();
  if (currentPercent >= 100) {
    await controller.startMonitoring();
    return;
  }

  final setToMax = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final theme = Theme.of(dialogContext);
      return AlertDialog(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '今の設定音量は$currentPercent%です。100%にしますか？',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            FilledButton(
              key: const Key('confirmFullVolumeYesButton'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
                textStyle: theme.textTheme.titleMedium?.copyWith(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              child: const Text('はい'),
            ),
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                key: const Key('confirmFullVolumeNoButton'),
                onPressed: () => Navigator.of(dialogContext).pop(false),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: theme.colorScheme.onSurfaceVariant,
                  textStyle: theme.textTheme.bodySmall?.copyWith(fontSize: 12),
                ),
                child: const Text('いいえ(動作テストでの利用)'),
              ),
            ),
          ],
        ),
      );
    },
  );

  if (setToMax == null || !context.mounted) {
    return;
  }
  if (setToMax) {
    await controller.updateAlarmVolume(AppConfig.maxAlarmVolume);
    if (!context.mounted) {
      return;
    }
  }
  await controller.startMonitoring();
}

Future<void> _showAlarmVolumeGuidanceDialog(
  BuildContext context,
  AppController controller,
) async {
  final action = await showDialog<_AlarmVolumeDialogAction>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) {
      return AlertDialog(
        title: const Text('アラーム音量が低すぎます'),
        content: const Text(
          '端末のアラーム音量が５０％未満です。警報音が聞こえない可能性があるため、５０％以上に上げてから開始してください。',
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final opened = await controller.openAlarmSoundSettings();
              if (!dialogContext.mounted || opened) {
                return;
              }
              ScaffoldMessenger.of(dialogContext).showSnackBar(
                const SnackBar(
                  content: Text('音設定を開けませんでした。'),
                  behavior: SnackBarBehavior.floating,
                ),
              );
            },
            child: const Text('音設定を開く'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop(_AlarmVolumeDialogAction.recheck);
            },
            child: const Text('再確認'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop(_AlarmVolumeDialogAction.cancel);
            },
            child: const Text('キャンセル'),
          ),
        ],
      );
    },
  );

  if (!context.mounted || action != _AlarmVolumeDialogAction.recheck) {
    return;
  }

  await _startMonitoringAfterAlarmCheck(context, controller);
}

class _DeveloperDetails extends StatelessWidget {
  const _DeveloperDetails({
    required this.controller,
    required this.snapshot,
  });

  final AppController controller;
  final StateSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('現在の状態: ${snapshot.status.name}'),
        if ((snapshot.notes ?? '').isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('メモ: ${snapshot.notes}'),
        ],
        const SizedBox(height: 16),
        Text('最終更新: ${snapshot.timestamp.toLocal()}'),
        const SizedBox(height: 8),
        Text(
          '境界までの距離: '
          '${snapshot.distanceToBoundaryM?.toStringAsFixed(1) ?? '-'} m',
        ),
        const SizedBox(height: 8),
        Text(
          '方角: '
          '${snapshot.bearingToBoundaryDeg != null ? _formatBearing(snapshot.bearingToBoundaryDeg!) : '-'}',
        ),
        const SizedBox(height: 8),
        Text(
          '最寄り境界点: '
          '${snapshot.nearestBoundaryPoint != null ? _formatLatLng(snapshot.nearestBoundaryPoint!) : '-'}',
        ),
        const SizedBox(height: 8),
        Text(
          'GPS精度: '
          '${snapshot.horizontalAccuracyM?.toStringAsFixed(1) ?? '-'} m',
        ),
        const SizedBox(height: 8),
        Text('GeoJSON読込済み: ${controller.geoJsonLoaded}'),
        const SizedBox(height: 24),
        if (controller.lastErrorMessage != null) ...[
          Material(
            color: Colors.red.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
            child: ListTile(
              leading: const Icon(
                Icons.error_outline,
                color: Colors.red,
              ),
              title: Text(
                controller.lastErrorMessage!,
                style: const TextStyle(color: Colors.red),
              ),
              trailing: IconButton(
                icon: const Icon(Icons.close, color: Colors.red),
                onPressed: controller.clearError,
              ),
            ),
          ),
          const SizedBox(height: 24),
        ],
        const SizedBox(height: 24),
        if (controller.logs.isNotEmpty) ...[
          const Text(
            'ログ:',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 8),
          ...controller.logs.take(5).map(
                (entry) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _LogCard(entry: entry),
                ),
              ),
        ],
      ],
    );
  }
}

Future<void> _showLoadFileSheet(
  BuildContext context,
  AppController controller,
) async {
  final action = await showModalBottomSheet<_LoadFileAction>(
    context: context,
    builder: (context) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.map),
              title: const Text('GeoJSONファイルを読み込む'),
              onTap: () {
                Navigator.of(context).pop(_LoadFileAction.geoJson);
              },
            ),
            ListTile(
              leading: const Icon(Icons.image_search),
              title: const Text('QRコード画像を読み込む'),
              onTap: () {
                Navigator.of(context).pop(_LoadFileAction.qrImage);
              },
            ),
          ],
        ),
      );
    },
  );

  switch (action) {
    case _LoadFileAction.geoJson:
      await controller.reloadGeoJsonFromPicker();
      return;
    case _LoadFileAction.qrImage:
      await controller.reloadGeoJsonFromQrImagePicker();
      return;
    case null:
      return;
  }
}

class _BrandHeader extends StatelessWidget {
  const _BrandHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset('icon.png', width: 32, height: 32),
          const SizedBox(width: 12),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'ARGUS',
                style: theme.textTheme.titleLarge?.copyWith(
                  letterSpacing: 2.0,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _GpsAccuracyInfo extends StatelessWidget {
  const _GpsAccuracyInfo({required this.accuracyM});

  final double? accuracyM;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.my_location, size: 14, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            'GPS精度: ${accuracyM?.toStringAsFixed(1) ?? '-'} m',
            style: TextStyle(fontSize: 13, color: color),
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _ValidationSummary extends StatelessWidget {
  const _ValidationSummary({required this.validation});

  final GeoJsonValidationResult validation;

  Future<void> _showDetailsModal(
    BuildContext context, {
    required List<GeoJsonValidationIssue> warnings,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final colorScheme = theme.colorScheme;
        final maxListHeight = MediaQuery.of(sheetContext).size.height * 0.5;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      color: colorScheme.tertiary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'コースデータの注意',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxListHeight),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final warning in warnings)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Icon(
                                    Icons.warning_amber_rounded,
                                    size: 16,
                                    color: colorScheme.tertiary,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    GeoJsonValidationMessages.describe(warning),
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonal(
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: const Text('閉じる'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final warnings = validation.warnings;
    if (warnings.isEmpty) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final accentColor = colorScheme.tertiary;
    final backgroundColor =
        colorScheme.tertiaryContainer.withValues(alpha: 0.45);
    final borderColor = accentColor.withValues(alpha: 0.45);

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
        color: backgroundColor,
        shape: StadiumBorder(side: BorderSide(color: borderColor)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('validation-summary-trigger'),
          onTap: () => _showDetailsModal(context, warnings: warnings),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 15,
                  color: accentColor,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'コースデータの注意（${warnings.length}件）',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colorScheme.onSurface,
                      fontWeight: FontWeight.w700,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '詳細',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: accentColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Icon(
                  Icons.expand_more,
                  size: 16,
                  color: accentColor,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FileNameInfo extends StatelessWidget {
  const _FileNameInfo({required this.fileName, required this.loaded});

  final String? fileName;
  final bool loaded;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    final displayName = loaded ? fileDisplayName(fileName ?? '-') : '-';
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.map, size: 14, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            'ファイル名: $displayName',
            style: TextStyle(fontSize: 13, color: color),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _BottomActions extends StatelessWidget {
  const _BottomActions({
    required this.status,
    required this.onLoadFile,
    required this.onOpenQr,
  });

  final LocationStateStatus status;
  final VoidCallback onLoadFile;
  final VoidCallback onOpenQr;

  bool get _isWaiting =>
      status == LocationStateStatus.waitStart ||
      status == LocationStateStatus.waitGeoJson;

  @override
  Widget build(BuildContext context) {
    if (!_isWaiting) {
      return const SizedBox.shrink();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: onLoadFile,
                icon: const Icon(Icons.folder_open),
                label: const Text(
                  'ファイルを\n読み込む',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: onOpenQr,
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text(
                  'QRコードを\n読み込む',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

bool _isMonitoringStatus(LocationStateStatus status) {
  return status == LocationStateStatus.inner ||
      status == LocationStateStatus.near ||
      status == LocationStateStatus.outerPending ||
      status == LocationStateStatus.outer ||
      status == LocationStateStatus.gpsBad;
}

class _HoldToFinishRaceButton extends StatelessWidget {
  const _HoldToFinishRaceButton(
      {required this.onDown, required this.onRelease});
  final void Function(PointerDownEvent) onDown;
  final void Function(PointerEvent) onRelease;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final baseColor = colorScheme.surfaceContainerHighest;
    final fillColor = Colors.green;
    final textColor = colorScheme.onSurface;
    final radius = BorderRadius.circular(8);

    return Semantics(
      key: const Key('finish-race-button'),
      button: true,
      label: '5秒長押しでレース終了',
      excludeSemantics: true,
      child: Material(
        color: baseColor,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: onDown,
          onPointerUp: onRelease,
          onPointerCancel: onRelease, // coverage:ignore-line
          child: InkWell(
            splashColor: fillColor.withValues(alpha: 0.12),
            highlightColor: fillColor.withValues(alpha: 0.08),
            child: SizedBox(
              width: double.infinity,
              height: 52,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.stop_circle_outlined, color: textColor),
                  const SizedBox(width: 8),
                  Text(
                    '長押しでレース終了',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: textColor,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CreditFooter extends StatelessWidget {
  const _CreditFooter();

  Future<void> _openOfficialSite(BuildContext context) async {
    final launched = await openOfficialSite();
    if (!context.mounted || launched) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('公式サイトを開けませんでした。')),
    );
  }

  Future<void> _openContact(BuildContext context) async {
    final launched = await openContactEmail();
    if (!context.mounted || launched) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('メールアプリを開けませんでした。')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final footerStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final linkStyle = footerStyle?.copyWith(
      color: theme.colorScheme.primary,
      decoration: TextDecoration.underline,
      decorationColor: theme.colorScheme.primary,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Created by Kaito YAMADA',
          textAlign: TextAlign.center,
          style: footerStyle,
        ),
        const SizedBox(height: 2),
        Text(
          'Special thanks for K.M, R.M',
          textAlign: TextAlign.center,
          style: footerStyle,
        ),
        const SizedBox(height: 4),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          runSpacing: 2,
          children: [
            InkWell(
              key: const Key('officialSiteLink'),
              onTap: () => _openOfficialSite(context),
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Text(
                  '公式サイト',
                  style: linkStyle,
                ),
              ),
            ),
            Text('/', style: footerStyle),
            InkWell(
              key: const Key('contactEmailLink'),
              onTap: () => _openContact(context),
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Text(
                  'お問い合わせ(メール)',
                  style: linkStyle,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _OverflowMenu extends StatelessWidget {
  const _OverflowMenu();

  Future<void> _showQrGenerationNotice(BuildContext context) async {
    final action = await showDialog<_QrGenerationNoticeAction>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('大会でのご利用について'),
        content: const Text('大会での利用の際はご相談ください。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(
              _QrGenerationNoticeAction.generate,
            ),
            child: const Text('このまま生成'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(
              _QrGenerationNoticeAction.contact,
            ),
            child: const Text('お問い合わせ'),
          ),
        ],
      ),
    );

    if (!context.mounted || action == null) {
      return;
    }
    if (action == _QrGenerationNoticeAction.generate) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const QrGeneratorPage()),
      );
      return;
    }

    final launched = await openContactPage();
    if (!context.mounted || launched) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('お問い合わせページを開けませんでした。')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<int>(
      itemBuilder: (context) => const [
        PopupMenuItem(value: 1, child: Text('設定')),
        PopupMenuItem(value: 2, child: Text('QRコードを生成')),
      ],
      onSelected: (value) {
        if (value == 1) {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const SettingsPage()),
          );
        } else if (value == 2) {
          _showQrGenerationNotice(context);
        }
      },
    );
  }
}

enum _QrGenerationNoticeAction {
  generate,
  contact,
}

class _LargeStatusDisplay extends StatelessWidget {
  final Animation<double>? elapsed;
  const _LargeStatusDisplay({
    required this.elapsed,
    required this.status,
    this.onTap,
    this.showCompass = false,
    this.availableHeight,
    this.targetBearingDeg,
    required this.compassListenable,
    this.distanceToBoundaryM,
  });

  final LocationStateStatus status;
  final VoidCallback? onTap;
  final bool showCompass;
  final double? availableHeight;
  final double? targetBearingDeg;
  final ValueListenable<CompassState> compassListenable;
  final double? distanceToBoundaryM;

  Color _color(LocationStateStatus status) {
    switch (status) {
      case LocationStateStatus.inner:
        return Colors.green;
      case LocationStateStatus.near:
        return Colors.orange;
      case LocationStateStatus.outerPending:
        return Colors.deepOrange;
      case LocationStateStatus.outer:
        return Colors.red;
      case LocationStateStatus.gpsBad:
        return Colors.grey;
      case LocationStateStatus.waitGeoJson:
        return Colors.blueGrey;
      case LocationStateStatus.waitStart:
        return Colors.blue;
    }
  }

  String _statusText(LocationStateStatus status) {
    switch (status) {
      case LocationStateStatus.inner:
        return '内側';
      case LocationStateStatus.near:
        return '近接';
      case LocationStateStatus.outerPending:
        return '外側待機';
      case LocationStateStatus.outer:
        return '外側';
      case LocationStateStatus.gpsBad:
        return 'GPS不良';
      case LocationStateStatus.waitGeoJson:
        return 'GeoJSON待機';
      case LocationStateStatus.waitStart:
        return 'スタート待機';
    }
  }

  String _statusCode(LocationStateStatus status) {
    switch (status) {
      case LocationStateStatus.inner:
        return 'INNER';
      case LocationStateStatus.near:
        return 'NEAR';
      case LocationStateStatus.outerPending:
        return 'OUTER PENDING';
      case LocationStateStatus.outer:
        return 'OUTER';
      case LocationStateStatus.gpsBad:
        return 'GPS BAD';
      case LocationStateStatus.waitGeoJson:
        return 'WAIT GEOJSON';
      case LocationStateStatus.waitStart:
        return 'WAIT START';
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = _color(status);
    final statusText = _statusText(status);
    final statusCode = _statusCode(status);
    final screenSize = MediaQuery.of(context).size;
    final widthBased = screenSize.shortestSide * 0.72;
    final heightBased = (availableHeight != null && availableHeight!.isFinite)
        ? availableHeight! * 0.42
        : widthBased;
    const minCircleSize = 180.0;
    final maxCircleSize =
        math.max(minCircleSize, screenSize.shortestSide * 0.9);
    final circleSize = math
        .min(widthBased, heightBased)
        .clamp(minCircleSize, maxCircleSize)
        .toDouble();

    Widget buildLabel(String text, TextStyle style, {Key? key}) {
      return SizedBox(
        width: circleSize * 0.78,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            text,
            key: key,
            textAlign: TextAlign.center,
            style: style,
          ),
        ),
      );
    }

    final circleWidget = RepaintBoundary(
        child: Container(
      width: circleSize,
      height: circleSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: 0.15),
        border: Border.all(
          color: elapsed == null ? color : Colors.transparent,
          width: 4,
        ),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (showCompass)
            Positioned.fill(
              child: ValueListenableBuilder<CompassState>(
                valueListenable: compassListenable,
                builder: (context, compass, _) => CompassStatusOverlay(
                  targetBearingDeg: targetBearingDeg,
                  deviceHeadingDeg: compass.headingDeg,
                  compassAvailable: compass.available,
                ),
              ),
            ),
          if (elapsed != null)
            Positioned.fill(
              left: -2,
              top: -2,
              right: -2,
              bottom: -2,
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: elapsed!,
                  builder: (context, _) => CircularProgressIndicator(
                    key: const Key('finish-race-ring'),
                    value: 1 - elapsed!.value,
                    color: color,
                    strokeWidth: elapsed!.value == 0 ? 4 : 7,
                    strokeCap: StrokeCap.butt,
                    backgroundColor: elapsed!.value == 0
                        ? Colors.transparent
                        : Theme.of(context).colorScheme.surfaceContainerHighest,
                    padding: EdgeInsets.zero,
                    strokeAlign: CircularProgressIndicator.strokeAlignCenter,
                    trackGap: 0,
                  ),
                ),
              ),
            ),
          Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                buildLabel(
                  statusText,
                  TextStyle(
                    fontSize: circleSize * (showCompass ? 0.18 : 0.2),
                    fontWeight: FontWeight.bold,
                    color: color,
                  ),
                ),
                if (showCompass) ...[
                  const SizedBox(height: 12),
                  buildLabel(
                    '境界までの距離: ${distanceToBoundaryM?.toStringAsFixed(0) ?? '-'} m',
                    TextStyle(
                        fontSize: circleSize * 0.065,
                        color: Colors.black,
                        fontWeight: FontWeight.w700),
                  ),
                ],
                const SizedBox(height: 12),
                buildLabel(
                  statusCode,
                  TextStyle(
                    fontSize: circleSize *
                        (status == LocationStateStatus.waitGeoJson
                            ? 0.08
                            : 0.09),
                    color: color.withValues(alpha: 0.75),
                    fontWeight: FontWeight.w700,
                    letterSpacing:
                        status == LocationStateStatus.waitGeoJson ? 0.8 : 1.2,
                  ),
                  key: const Key('monitoringStatusText'),
                ),
                if (onTap != null &&
                    status == LocationStateStatus.waitStart) ...[
                  SizedBox(height: circleSize * 0.04),
                  Container(
                    padding: EdgeInsets.symmetric(
                      vertical: circleSize * 0.02,
                      horizontal: circleSize * 0.05,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(circleSize * 0.07),
                      border: Border.all(color: color.withValues(alpha: 0.5)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.touch_app_rounded,
                            size: circleSize * 0.07, color: color),
                        SizedBox(width: circleSize * 0.015),
                        Text(
                          'タップで開始',
                          style: TextStyle(
                            fontSize: circleSize * 0.085,
                            fontWeight: FontWeight.w800,
                            color: color,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ));

    // waitStartの時はタップ可能にする
    if (onTap != null) {
      return Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const Key('monitoringStatusButton'),
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: circleWidget,
        ),
      );
    }

    if (!showCompass) return circleWidget;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(vertical: circleSize * 0.17),
          child: circleWidget,
        ),
        ValueListenableBuilder<CompassState>(
          valueListenable: compassListenable,
          builder: (context, compass, _) {
            final heading = compass.headingDeg;
            final target = targetBearingDeg;
            final ready =
                compass.available && heading != null && target != null;
            final relative = ready
                ? relativeBearingDegrees(
                    targetBearingDeg: target, deviceHeadingDeg: heading)
                : 0.0;
            final deviation = relative > 180 ? relative - 360 : relative;
            return Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
              decoration: BoxDecoration(
                color: ready && deviation.abs() <= 30
                    ? Colors.green.shade800
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                !ready
                    ? '方角を確認中'
                    : deviation.abs() <= 30
                        ? '前へ'
                        : '${deviation.abs().toStringAsFixed(0)}度${deviation > 0 ? '右' : '左'}を向いてください',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    color: ready && deviation.abs() <= 30
                        ? Colors.white
                        : Colors.black),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _AlarmSnoozeAction extends StatelessWidget {
  const _AlarmSnoozeAction({
    required this.isSnoozed,
    required this.snoozeSeconds,
    required this.onPressed,
  });

  final bool isSnoozed;
  final int snoozeSeconds;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final durationLabel =
        snoozeSeconds == 60 ? '1分間' : '$snoozeSeconds秒間';
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: onPressed,
        icon: Icon(isSnoozed ? Icons.volume_off : Icons.snooze),
        label: Text(isSnoozed ? '$durationLabelミュート中' : '$durationLabel音を停止する'),
      ),
    );
  }
}

class _LogCard extends StatelessWidget {
  const _LogCard({required this.entry});

  final AppLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final borderColor = _borderColor(entry.level, theme);
    final backgroundColor = borderColor.withValues(alpha: 0.08);
    final icon = _iconForLevel(entry.level);
    final normalized = entry.message.replaceAll('\r\n', '\n').trimRight();
    final timestamp = entry.timestamp.toLocal().toString().split('.').first;

    return Card(
      elevation: 0,
      color: backgroundColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: borderColor),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 16, color: borderColor),
                  const SizedBox(width: 6),
                ],
                Text(
                  entry.tag,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: borderColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                Text(
                  timestamp,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SelectableText(
              normalized.isEmpty ? '(no message)' : normalized,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontFamily: 'monospace',
                height: 1.3,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color _borderColor(AppLogLevel level, ThemeData theme) {
    switch (level) {
      case AppLogLevel.error:
        return theme.colorScheme.error;
      case AppLogLevel.warning:
        return theme.colorScheme.tertiary;
      case AppLogLevel.debug:
        return theme.colorScheme.outlineVariant;
      case AppLogLevel.info:
        return theme.colorScheme.primary;
    }
  }

  IconData? _iconForLevel(AppLogLevel level) {
    switch (level) {
      case AppLogLevel.error:
        return Icons.error_outline;
      case AppLogLevel.warning:
        return Icons.warning_amber_outlined;
      case AppLogLevel.info:
        return Icons.info_outline;
      case AppLogLevel.debug:
        return Icons.notes;
    }
  }
}

String _formatBearing(double bearing) {
  const labels = <String>[
    '北',
    '北東',
    '東',
    '南東',
    '南',
    '南西',
    '西',
    '北西',
  ];
  final normalized = (bearing % 360 + 360) % 360;
  final index = ((normalized + 22.5) ~/ 45) % labels.length;
  return '${normalized.toStringAsFixed(0)}度 (${labels[index]})';
}

String _formatLatLng(LatLng point) {
  return '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}';
}
