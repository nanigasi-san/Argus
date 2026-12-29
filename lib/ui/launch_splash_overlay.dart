import 'package:flutter/material.dart';

import '../theme/app_palette.dart';

/// Displays an animated ARGUS launch splash over [child] for [duration] on app
/// startup, seamlessly continuing from the native OS splash screen.
class LaunchSplashOverlay extends StatefulWidget {
  const LaunchSplashOverlay({
    super.key,
    required this.child,
    this.duration = const Duration(seconds: 3),
  });

  final Widget child;
  final Duration duration;

  @override
  State<LaunchSplashOverlay> createState() => _LaunchSplashOverlayState();
}

class _LaunchSplashOverlayState extends State<LaunchSplashOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _logoOpacity;
  late final Animation<double> _logoScale;
  late final Animation<double> _taglineOpacity;
  late final Animation<Offset> _taglineSlide;
  late final Animation<double> _overlayOpacity;
  late final Animation<double> _accentProgress;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    _dismissed = widget.duration <= Duration.zero;
    _controller = AnimationController(
      vsync: this,
      duration: _dismissed ? const Duration(milliseconds: 1) : widget.duration,
    );

    _logoOpacity = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.22, curve: Curves.easeOut),
    );
    _logoScale = Tween<double>(begin: 0.90, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.28, curve: Curves.easeOutCubic),
      ),
    );
    _taglineOpacity = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.16, 0.36, curve: Curves.easeOut),
    );
    _taglineSlide = Tween<Offset>(
      begin: const Offset(0, 0.28),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.16, 0.38, curve: Curves.easeOutCubic),
      ),
    );
    _accentProgress = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.20, 0.78, curve: Curves.easeInOutCubic),
    );
    _overlayOpacity = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.82, 1.0, curve: Curves.easeInOut),
      ),
    );

    if (!_dismissed) {
      _controller.addStatusListener(_handleAnimationStatus);
      _controller.forward();
    }
  }

  void _handleAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted && !_dismissed) {
      setState(() => _dismissed = true);
    }
  }

  void _skip() {
    if (_dismissed) return;
    _controller.stop();
    setState(() => _dismissed = true);
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleAnimationStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed) {
      return widget.child;
    }

    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              return Opacity(
                opacity: _overlayOpacity.value.clamp(0.0, 1.0),
                child: GestureDetector(
                  key: const Key('launchSplashOverlay'),
                  behavior: HitTestBehavior.opaque,
                  onTap: _skip,
                  child: ColoredBox(
                    color: Colors.white,
                    child: SafeArea(
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FadeTransition(
                              opacity: _logoOpacity,
                              child: ScaleTransition(
                                scale: _logoScale,
                                child: Image.asset(
                                  'icon.png',
                                  width: 204,
                                  height: 204,
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                            const SizedBox(height: 18),
                            FadeTransition(
                              opacity: _taglineOpacity,
                              child: SlideTransition(
                                position: _taglineSlide,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                      'ORIENTEERING SAFETY',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 3.2,
                                        color: AppPalette.muted,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    SizedBox(
                                      width: 84,
                                      height: 3,
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(2),
                                        child: LinearProgressIndicator(
                                          value: _accentProgress.value,
                                          backgroundColor:
                                              const Color(0xFFE6EEF6),
                                          valueColor:
                                              const AlwaysStoppedAnimation<
                                                  Color>(AppPalette.accent),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
