import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:upgrader/upgrader.dart';

import 'app_controller.dart';
import 'theme/app_theme.dart';
import 'ui/launch_splash_overlay.dart';
import 'ui/usage_mode_selection_page.dart';

// coverage:ignore-start
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }
  final controller = await AppController.bootstrap();
  runApp(
    ArgusApp(
      controller: controller,
      launchSplashDuration: const Duration(seconds: 3),
      upgrader: kDebugMode
          ? null
          : Upgrader(
              countryCode: 'JP',
              languageCode: 'ja',
            ),
    ),
  );
}
// coverage:ignore-end

class ArgusApp extends StatefulWidget {
  const ArgusApp({
    super.key,
    required this.controller,
    this.upgrader,
    this.launchSplashDuration = Duration.zero,
  });

  final AppController controller;
  final Upgrader? upgrader;
  final Duration launchSplashDuration;

  @override
  State<ArgusApp> createState() => _ArgusAppState();
}

class _ArgusAppState extends State<ArgusApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      unawaited(widget.controller.handleAppResumed());
    } else if (state == AppLifecycleState.paused) {
      unawaited(widget.controller.handleAppPaused());
    } else if (state == AppLifecycleState.detached) {
      // タスク終了時は監視と警報を停止する
      unawaited(widget.controller.handleAppTermination());
    }
  }

  @override
  Widget build(BuildContext context) {
    final selection = UsageModeSelectionPage(
      recommendIOS26: widget.controller.recommendIOS26,
    );
    final home = LaunchSplashOverlay(
      duration: widget.launchSplashDuration,
      child: widget.upgrader == null
          ? selection
          : UpgradeAlert(
              upgrader: widget.upgrader!,
              showIgnore: false,
              showReleaseNotes: false,
              child: selection,
            ),
    );
    return ChangeNotifierProvider.value(
      value: widget.controller,
      child: MaterialApp(
        title: 'Argus',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        builder: (context, child) {
          if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
            return child!;
          }
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: const SystemUiOverlayStyle(
              statusBarIconBrightness: Brightness.dark,
              systemNavigationBarIconBrightness: Brightness.dark,
            ),
            child: child!,
          );
        },
        home: home,
      ),
    );
  }
}
