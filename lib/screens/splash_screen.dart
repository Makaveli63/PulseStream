// SPDX-License-Identifier: AGPL-3.0-only
//
// Launch animation: the four face buttons pop in one after the other (in
// controller order), the PulseStream wordmark fades in, then a small
// "By Makaveli" signature appears at the bottom before the home screen.

import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/glass.dart';
import 'home_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2300));
  bool _left = false;

  @override
  void initState() {
    super.initState();
    _c.forward();
    _c.addStatusListener((s) {
      if (s == AnimationStatus.completed) _goHome();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _goHome() {
    if (_left || !mounted) return;
    _left = true;
    HapticFeedback.lightImpact();
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 650),
        pageBuilder: (_, _, _) => const HomeScreen(),
        transitionsBuilder: (_, anim, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
          child: ScaleTransition(
            scale: Tween(begin: 1.04, end: 1.0).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
            child: child,
          ),
        ),
      ),
    );
  }

  /// Animation between [from] and [to] (fractions of the total duration).
  Animation<double> _interval(double from, double to, Curve curve) => CurvedAnimation(
    parent: _c,
    curve: Interval(from, to, curve: curve),
  );

  Widget _symbol(PsSymbol s, Color color, double start, double size) {
    final pop = _interval(start, start + 0.22, Curves.elasticOut);
    final fade = _interval(start, start + 0.1, Curves.easeOut);
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => Opacity(
        opacity: fade.value,
        child: Transform.scale(
          scale: pop.value,
          // neon glow: a blurred copy of the symbol behind it
          child: Stack(
            alignment: Alignment.center,
            children: [
              ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 9, sigmaY: 9),
                child: PsSymbolIcon(s, size: size, color: color.withValues(alpha: 0.8), stroke: size * 0.2),
              ),
              PsSymbolIcon(s, size: size, color: color, stroke: size * 0.16),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).shortestSide;
    final cell = (w * 0.16).clamp(48.0, 92.0);
    final wordmark = _interval(0.42, 0.62, Curves.easeOutCubic);
    final signature = _interval(0.62, 0.82, Curves.easeOut);
    final exit = _interval(0.9, 1.0, Curves.easeIn);

    return Scaffold(
      backgroundColor: G.bg,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _goHome, // tap to skip
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => Opacity(
            opacity: 1 - exit.value * 0.15,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // soft glow behind the logo
                Center(
                  child: Container(
                    width: cell * 5,
                    height: cell * 5,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          G.accent.withValues(alpha: 0.18 * wordmark.value),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: cell * 3.2,
                        height: cell * 3.2,
                        child: Stack(
                          children: [
                            Positioned(
                              left: cell * 1.1,
                              top: 0,
                              child: _symbol(PsSymbol.triangle, G.triangle, 0.00, cell),
                            ),
                            Positioned(left: 0, top: cell * 1.1, child: _symbol(PsSymbol.square, G.square, 0.08, cell)),
                            Positioned(
                              right: 0,
                              top: cell * 1.1,
                              child: _symbol(PsSymbol.circle, G.circle, 0.16, cell),
                            ),
                            Positioned(
                              left: cell * 1.1,
                              bottom: 0,
                              child: _symbol(PsSymbol.cross, G.cross, 0.24, cell),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: cell * 0.55),
                      Opacity(
                        opacity: wordmark.value,
                        child: Transform.translate(
                          offset: Offset(0, 14 * (1 - wordmark.value)),
                          child: Text(
                            'PulseStream',
                            style: G.largeTitle.copyWith(fontSize: (cell * 0.52).clamp(30.0, 46.0), letterSpacing: -1),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // signature
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: MediaQuery.paddingOf(context).bottom + 34,
                  child: Opacity(
                    opacity: signature.value,
                    child: Transform.translate(
                      offset: Offset(0, 10 * (1 - signature.value)),
                      child: Text(
                        'By Makaveli',
                        textAlign: TextAlign.center,
                        style: G.callout.copyWith(
                          fontSize: 14,
                          letterSpacing: 2.2,
                          fontWeight: FontWeight.w600,
                          color: G.secondary,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
