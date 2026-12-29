import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../platform/permission_coordinator.dart';

class MonitoringPermissionCard extends StatelessWidget {
  const MonitoringPermissionCard({
    super.key,
    required this.permissionState,
    required this.onOpenMonitoringSetup,
    required this.onRequestNotifications,
    required this.onRefresh,
    this.onOpenSettings,
    this.onOpenLocationSettings,
  });

  final MonitoringPermissionState permissionState;
  final AsyncCallback onOpenMonitoringSetup;
  final AsyncCallback onRequestNotifications;
  final AsyncCallback onRefresh;
  final AsyncCallback? onOpenSettings;
  final AsyncCallback? onOpenLocationSettings;

  @override
  Widget build(BuildContext context) {
    final needsLocationServices = !permissionState.locationServicesEnabled;
    final needsLocationPermission = !permissionState.locationAlwaysGranted;
    final needsNotifications = !permissionState.notificationGranted;

    if (!needsLocationServices &&
        !needsLocationPermission &&
        !needsNotifications) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isIOS = theme.platform == TargetPlatform.iOS;
    final needsMonitoringSetup = !permissionState.canStartMonitoring;

    final locationServicesAction = isIOS
        ? (onOpenSettings ?? onOpenLocationSettings ?? onOpenMonitoringSetup)
        : (onOpenLocationSettings ?? onOpenMonitoringSetup);
    final locationPermissionAction = (isIOS &&
            permissionState.requiresLocationAppSettings &&
            onOpenSettings != null)
        ? onOpenSettings!
        : onOpenMonitoringSetup;
    final notificationAction = (permissionState.requiresNotificationAppSettings &&
            onOpenSettings != null)
        ? onOpenSettings!
        : onRequestNotifications;

    final items = <Widget>[
      if (needsLocationServices)
        _PermissionActionSection(
          key: const Key('permission-item-location-services'),
          icon: Icons.location_on_outlined,
          permissionName: '端末の位置情報',
          targetValue: 'オン',
          onTap: locationServicesAction,
        ),
      if (needsLocationPermission)
        _PermissionActionSection(
          key: const Key('permission-item-location-always'),
          icon: Icons.gps_fixed,
          permissionName: '位置情報',
          targetValue: isIOS ? '常に' : '常に許可',
          onTap: locationPermissionAction,
        ),
      if (needsNotifications)
        _PermissionActionSection(
          key: const Key('permission-item-notification'),
          icon: Icons.notifications_none,
          permissionName: '通知',
          targetValue: '許可',
          onTap: notificationAction,
        ),
    ];

    return Card(
      key: const Key('monitoring-permission-card'),
      margin: EdgeInsets.zero,
      color: colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  needsMonitoringSetup
                      ? Icons.shield_outlined
                      : Icons.notifications_none,
                  color: needsMonitoringSetup
                      ? colorScheme.primary
                      : colorScheme.secondary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    needsMonitoringSetup ? '監視開始前に必要な設定' : '通知の設定',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('permission-refresh-button'),
                  onPressed: onRefresh,
                  icon: const Icon(Icons.refresh, size: 20),
                  tooltip: '状態を更新',
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              items[i],
            ],
          ],
        ),
      ),
    );
  }
}

class _PermissionActionSection extends StatelessWidget {
  const _PermissionActionSection({
    super.key,
    required this.icon,
    required this.permissionName,
    required this.targetValue,
    required this.onTap,
  });

  final IconData icon;
  final String permissionName;
  final String targetValue;
  final AsyncCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 20, color: colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                    children: [
                      TextSpan(text: '$permissionName：'),
                      TextSpan(
                        text: '「$targetValue」',
                        style: TextStyle(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '設定する',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.arrow_forward,
                    size: 16,
                    color: colorScheme.primary,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
