// SPDX-License-Identifier: AGPL-3.0-only
import 'package:material_ui/material_ui.dart';

import 'screens/splash_screen.dart';
import 'ui/glass.dart';
import 'widgets/game_backdrop.dart';
import 'widgets/gamepad_nav.dart';

final appNavigatorKey = GlobalKey<NavigatorState>();

class PulseStreamApp extends StatelessWidget {
  const PulseStreamApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: G.accent,
      brightness: Brightness.dark,
    ).copyWith(primary: G.accent, onPrimary: Colors.white, surface: const Color(0xFF15171F));
    const transitions = PageTransitionsTheme(
      builders: {
        TargetPlatform.android: _GlassTransitions(),
        TargetPlatform.linux: _GlassTransitions(),
        TargetPlatform.windows: _GlassTransitions(),
        TargetPlatform.macOS: _GlassTransitions(),
        TargetPlatform.iOS: _GlassTransitions(),
      },
    );
    return MaterialApp(
      title: 'PulseStream',
      navigatorKey: appNavigatorKey,
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        colorScheme: scheme,
        fontFamily: G.font,
        scaffoldBackgroundColor: Colors.transparent,
        canvasColor: Colors.transparent,
        pageTransitionsTheme: transitions,
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        tooltipTheme: TooltipThemeData(
          decoration: ShapeDecoration(shape: const StadiumBorder(), color: Colors.black.withValues(alpha: 0.75)),
          textStyle: G.caption.copyWith(color: G.label),
        ),
        progressIndicatorTheme: const ProgressIndicatorThemeData(color: G.accent),
      ),
      // One shared aurora behind every page, so the glass has something to refract.
      builder: (context, child) => GamepadNav(
        navigatorKey: appNavigatorKey,
        child: AuroraBackground(
          child: Stack(fit: StackFit.expand, children: [const HeroBackdrop(), ?child]),
        ),
      ),
      home: const SplashScreen(),
    );
  }
}

/// Pages are transparent (shared aurora behind), so instead of sliding one
/// page over another we cross-fade with a gentle zoom, like a visionOS/iOS
/// zoom transition.
class _GlassTransitions extends PageTransitionsBuilder {
  const _GlassTransitions();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final inCurve = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    final outCurve = CurvedAnimation(parent: secondaryAnimation, curve: Curves.easeOutCubic);
    return FadeTransition(
      opacity: ReverseAnimation(outCurve),
      child: ScaleTransition(
        scale: Tween(begin: 1.0, end: 0.94).animate(outCurve),
        child: FadeTransition(
          opacity: inCurve,
          child: ScaleTransition(scale: Tween(begin: 1.06, end: 1.0).animate(inCurve), child: child),
        ),
      ),
    );
  }
}
