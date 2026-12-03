// SPDX-License-Identifier: AGPL-3.0-only
//
// "Lens": an enlarged view of part of the game picture (the mini-map of GTA,
// a scope…), like Asobi's Lens widget. Shown floating over the game, or on a
// second monitor (dual screen) while the game plays on the first one.
// The same video texture is simply composited twice, so it costs nothing.

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/settings.dart';
import '../ui/glass.dart';

/// Region presets (normalised to the 16:9 picture).
class LensPreset {
  const LensPreset(this.label, this.region);
  final String label;
  final Rect region;

  static const all = [
    // GTA-style mini-map, bottom left
    LensPreset('Mini-carte (bas gauche)', Rect.fromLTWH(0.012, 0.745, 0.17, 0.235)),
    LensPreset('Bas droite', Rect.fromLTWH(0.818, 0.745, 0.17, 0.235)),
    LensPreset('Haut gauche', Rect.fromLTWH(0.012, 0.02, 0.17, 0.235)),
    LensPreset('Haut droite', Rect.fromLTWH(0.818, 0.02, 0.17, 0.235)),
    LensPreset('Centre (zoom)', Rect.fromLTWH(0.35, 0.35, 0.3, 0.3)),
  ];
}

/// Shows [region] (normalised) of [video] (a 16:9 picture) filling the box.
class LensView extends StatelessWidget {
  const LensView({super.key, required this.video, required this.region});

  final Widget video;
  final Rect region;

  /// Aspect ratio of the region once enlarged (no distortion).
  static double aspectOf(Rect region) => (region.width * 16) / (region.height * 9);

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: LayoutBuilder(
        builder: (context, box) {
          final vw = box.maxWidth / region.width;
          final vh = box.maxHeight / region.height;
          return OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: vw,
            maxWidth: vw,
            minHeight: vh,
            maxHeight: vh,
            child: Transform.translate(
              offset: Offset(-region.left * vw, -region.top * vh),
              child: SizedBox(width: vw, height: vh, child: video),
            ),
          );
        },
      ),
    );
  }
}

/// Rounded panel holding an enlarged region, with its label.
class LensPanel extends StatelessWidget {
  const LensPanel({super.key, required this.video, required this.region, this.radius = 18, this.label = true});

  final Widget video;
  final Rect region;
  final double radius;
  final bool label;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: LensView.aspectOf(region),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: Colors.white.withValues(alpha: 0.35), width: 1.2),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Colors.black),
              LensView(video: video, region: region),
              if (label)
                Positioned(
                  left: 8,
                  top: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: ShapeDecoration(
                      shape: const StadiumBorder(),
                      color: Colors.black.withValues(alpha: 0.5),
                    ),
                    child: Text('CARTE', style: G.caption.copyWith(fontSize: 10, letterSpacing: 1.6, color: G.label)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lets the user move / resize the lens region directly on the picture.
/// Place it over the 16:9 video area (same size).
class LensRegionEditor extends StatelessWidget {
  const LensRegionEditor({super.key, required this.region, required this.onChanged});

  final Rect region;
  final ValueChanged<Rect> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth, h = box.maxHeight;
        final r = Rect.fromLTWH(region.left * w, region.top * h, region.width * w, region.height * h);
        Rect clampRect(Rect n) {
          final rw = n.width.clamp(0.05, 1.0), rh = n.height.clamp(0.05, 1.0);
          return Rect.fromLTWH(n.left.clamp(0.0, 1 - rw), n.top.clamp(0.0, 1 - rh), rw, rh);
        }

        const handle = 30.0;
        return Stack(
          children: [
            // dim everything outside the region
            Positioned.fill(
              child: IgnorePointer(child: CustomPaint(painter: _DimPainter(r))),
            ),
            Positioned.fromRect(
              rect: r,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (d) => onChanged(clampRect(region.shift(Offset(d.delta.dx / w, d.delta.dy / h)))),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: G.accent, width: 2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Center(child: Icon(Icons.open_with_rounded, color: Colors.white70)),
                ),
              ),
            ),
            // resize handle (bottom right corner)
            Positioned(
              left: r.right - handle / 2,
              top: r.bottom - handle / 2,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (d) => onChanged(
                  clampRect(
                    Rect.fromLTWH(
                      region.left,
                      region.top,
                      region.width + d.delta.dx / w,
                      region.height + d.delta.dy / h,
                    ),
                  ),
                ),
                child: Container(
                  width: handle,
                  height: handle,
                  decoration: const BoxDecoration(color: G.accent, shape: BoxShape.circle),
                  child: const Icon(Icons.open_in_full_rounded, size: 16, color: Colors.white),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DimPainter extends CustomPainter {
  _DimPainter(this.hole);
  final Rect hole;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(RRect.fromRectAndRadius(hole, const Radius.circular(6)));
    canvas.drawPath(path, Paint()..color = Colors.black.withValues(alpha: 0.5));
  }

  @override
  bool shouldRepaint(_DimPainter old) => old.hole != hole;
}

/// Places the game (first monitor) and the lens (second monitor) when the
/// window spans several screens; side by side when there is only one.
class DualScreenLayout extends StatelessWidget {
  const DualScreenLayout({super.key, required this.screens, required this.game, required this.lens});

  /// Monitor rectangles in window coordinates (first = game).
  final List<Rect> screens;
  final Widget game;
  final Widget lens;

  @override
  Widget build(BuildContext context) {
    if (screens.length >= 2) {
      return Stack(
        children: [
          Positioned.fromRect(rect: screens[0], child: game),
          Positioned.fromRect(
            rect: screens[1],
            child: ColoredBox(
              color: Colors.black,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Center(child: lens),
              ),
            ),
          ),
        ],
      );
    }
    // single monitor: game on the left, map on the right
    return LayoutBuilder(
      builder: (context, box) {
        final lensW = math.min(box.maxWidth * 0.34, box.maxHeight * 1.2);
        return Row(
          children: [
            Expanded(child: game),
            SizedBox(
              width: lensW,
              child: ColoredBox(
                color: Colors.black,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Center(child: lens),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Stand-in game picture (open-world HUD with a mini-map) used to try the
/// lens and dual-screen layouts without a console.
class DemoGameView extends StatelessWidget {
  const DemoGameView({super.key});

  @override
  Widget build(BuildContext context) => const AspectRatio(
    aspectRatio: 16 / 9,
    child: CustomPaint(painter: _DemoPainter()),
  );
}

class _DemoPainter extends CustomPainter {
  const _DemoPainter();

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    // sky and sea
    canvas.drawRect(
      Offset.zero & s,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFF9A62), Color(0xFFE0577B), Color(0xFF3B2A6B)],
        ).createShader(Offset.zero & s),
    );
    canvas.drawCircle(Offset(w * 0.7, h * 0.42), h * 0.12, Paint()..color = const Color(0xFFFFE3A0));
    canvas.drawRect(Rect.fromLTWH(0, h * 0.5, w, h * 0.5), Paint()..color = const Color(0xFF1E2A4A));
    // palm silhouettes and road
    final dark = Paint()..color = const Color(0xFF120C1E);
    for (final x in [0.08, 0.2, 0.86]) {
      canvas.drawRect(Rect.fromLTWH(w * x, h * 0.25, w * 0.008, h * 0.4), dark);
      canvas.drawCircle(Offset(w * x + w * 0.004, h * 0.25), h * 0.05, dark);
    }
    final road = Path()
      ..moveTo(w * 0.42, h * 0.5)
      ..lineTo(w * 0.58, h * 0.5)
      ..lineTo(w * 0.95, h)
      ..lineTo(w * 0.05, h)
      ..close();
    canvas.drawPath(road, Paint()..color = const Color(0xFF2A2633));
    // mini-map (bottom left), like an open-world game HUD
    final map = Rect.fromLTWH(w * 0.02, h * 0.76, w * 0.15, h * 0.2);
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(map, Radius.circular(h * 0.01)));
    canvas.drawRect(map, Paint()..color = const Color(0xFF6E8F6A));
    canvas.drawRect(
      Rect.fromLTWH(map.left, map.top, map.width * 0.35, map.height),
      Paint()..color = const Color(0xFF4F7FB3),
    );
    final street = Paint()
      ..color = const Color(0xFFE8E2D0)
      ..strokeWidth = h * 0.006;
    for (var i = 1; i < 5; i++) {
      canvas.drawLine(
        Offset(map.left + map.width * i / 5, map.top),
        Offset(map.left + map.width * i / 5 - map.width * 0.1, map.bottom),
        street,
      );
      canvas.drawLine(
        Offset(map.left, map.top + map.height * i / 4),
        Offset(map.right, map.top + map.height * i / 4),
        street,
      );
    }
    final gps = Paint()
      ..color = const Color(0xFFB66BFF)
      ..strokeWidth = h * 0.009
      ..style = PaintingStyle.stroke;
    canvas.drawPath(
      Path()
        ..moveTo(map.center.dx, map.center.dy)
        ..lineTo(map.center.dx + map.width * 0.2, map.center.dy)
        ..lineTo(map.center.dx + map.width * 0.2, map.top + map.height * 0.15),
      gps,
    );
    canvas.drawCircle(
      Offset(map.center.dx + map.width * 0.2, map.top + map.height * 0.15),
      h * 0.012,
      Paint()..color = const Color(0xFFFFD60A),
    );
    canvas.restore();
    final arrow = Path()
      ..moveTo(map.center.dx, map.center.dy - h * 0.018)
      ..lineTo(map.center.dx + h * 0.012, map.center.dy + h * 0.012)
      ..lineTo(map.center.dx - h * 0.012, map.center.dy + h * 0.012)
      ..close();
    canvas.drawPath(arrow, Paint()..color = Colors.white);
    // health / armour bars under the map
    canvas.drawRect(
      Rect.fromLTWH(map.left, map.bottom + h * 0.008, map.width * 0.48, h * 0.008),
      Paint()..color = const Color(0xFF5BD46A),
    );
    canvas.drawRect(
      Rect.fromLTWH(map.left + map.width * 0.52, map.bottom + h * 0.008, map.width * 0.48, h * 0.008),
      Paint()..color = const Color(0xFF4FA3E0),
    );
  }

  @override
  bool shouldRepaint(_DemoPainter oldDelegate) => false;
}

/// Game picture + lens (floating or dual screen) + region editor, shared by
/// the stream screen and the preview in the settings.
class LensStage extends StatefulWidget {
  const LensStage({
    super.key,
    required this.video,
    required this.settings,
    this.lensVideo,
    this.screens = const [],
    this.lensOn = true,
    this.editing = false,
    this.stretch = false,
    this.overlay,
    this.onChanged,
  });

  /// Builds the main picture (16:9).
  final Widget Function() video;

  /// Builds the picture used inside the lens (defaults to [video]).
  final Widget Function()? lensVideo;
  final AppSettings settings;
  final List<Rect> screens;
  final bool lensOn;

  /// Shows the region editor over the picture.
  final bool editing;
  final bool stretch;

  /// Drawn over the game area (touch controls, menu button…).
  final Widget? overlay;

  /// Region or floating position changed (to save the settings).
  final VoidCallback? onChanged;

  @override
  State<LensStage> createState() => _LensStageState();
}

class _LensStageState extends State<LensStage> {
  AppSettings get s => widget.settings;

  Rect get _region => Rect.fromLTWH(s.lensRegion[0], s.lensRegion[1], s.lensRegion[2], s.lensRegion[3]);

  Widget _lensPicture() => (widget.lensVideo ?? widget.video)();

  Widget _picture() {
    final pic = Stack(
      fit: StackFit.expand,
      children: [
        widget.video(),
        if (widget.editing)
          LensRegionEditor(
            region: _region,
            onChanged: (r) {
              setState(() => s.lensRegion = [r.left, r.top, r.width, r.height]);
              widget.onChanged?.call();
            },
          ),
      ],
    );
    return widget.stretch && !widget.editing
        ? SizedBox.expand(child: pic)
        : MediaQuery.orientationOf(context) == Orientation.portrait
        // upright phone: picture at the top (below the notch), the hands and
        // the controller underneath
        ? Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: EdgeInsets.only(top: MediaQuery.viewPaddingOf(context).top + 12),
              child: AspectRatio(aspectRatio: 16 / 9, child: pic),
            ),
          )
        : Center(
            child: AspectRatio(aspectRatio: 16 / 9, child: pic),
          );
  }

  Widget _floating(BoxConstraints box) {
    final o = s.lensOverlay;
    final w = (o[2] * box.maxWidth).clamp(140.0, box.maxWidth * 0.6);
    final h = w / LensView.aspectOf(_region);
    final c = Offset(o[0] * box.maxWidth, o[1] * box.maxHeight);
    return Positioned(
      left: (c.dx - w / 2).clamp(0.0, math.max(0.0, box.maxWidth - w)),
      top: (c.dy - h / 2).clamp(0.0, math.max(0.0, box.maxHeight - h)),
      width: w,
      height: h,
      child: GestureDetector(
        onPanUpdate: (d) => setState(() {
          s.lensOverlay = [
            ((c.dx + d.delta.dx) / box.maxWidth).clamp(0.0, 1.0),
            ((c.dy + d.delta.dy) / box.maxHeight).clamp(0.0, 1.0),
            o[2],
          ];
        }),
        onPanEnd: (_) => widget.onChanged?.call(),
        child: LensPanel(video: _lensPicture(), region: _region),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mode = widget.lensOn ? s.lensMode : 0;
    final game = LayoutBuilder(
      builder: (context, box) => Stack(
        fit: StackFit.expand,
        children: [_picture(), if (mode == 1 && !widget.editing) _floating(box), ?widget.overlay],
      ),
    );
    if (mode != 2) return game;
    return DualScreenLayout(
      screens: widget.screens,
      game: game,
      lens: LensPanel(video: _lensPicture(), region: _region, radius: 26, label: false),
    );
  }
}
