// SPDX-License-Identifier: AGPL-3.0-only
//
// On-screen DualSense-style controller (multi-touch). Every control uses raw
// pointer events (Listener) so several fingers can act simultaneously.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

import '../models/settings.dart';
import '../ui/glass.dart';

class _PadState {
  int buttons = 0;
  int l2 = 0;
  int r2 = 0;
  double lx = 0, ly = 0, rx = 0, ry = 0;

  void push() {
    PulseStreamCore.instance.setInputState(
      PBInputSource.touchUi,
      buttons: buttons,
      l2: l2,
      r2: r2,
      lx: (lx * 32767).round(),
      ly: (ly * 32767).round(),
      rx: (rx * 32767).round(),
      ry: (ry * 32767).round(),
    );
  }
}

/// Look of the on-screen controls, applied to each colour instead of a
/// full-screen Opacity layer (which would cost an offscreen pass per video
/// frame on mobile GPUs).
double _alpha = 1;
int _style = 0; // 0 glass, 1 honeycomb, 2 transparent
bool _haptics = true;
double _deadzone = 0.08;
double _curve = 1.0; // response exponent: >1 precise, <1 fast

/// One movable element of the on-screen controller.
class _Element {
  const _Element(this.id, this.size, this.center, this.build);

  final String id;

  /// Natural size (before the user's scale).
  final Size size;

  /// Default centre, in pixels.
  final Offset center;
  final Widget Function(double scale) build;
}

class TouchControls extends StatefulWidget {
  const TouchControls({
    super.key,
    this.settings,
    this.opacity,
    this.editing = false,
    this.onEditDone,
    this.onMenu,
    this.onHiddenChanged,
  });

  /// Style, layout, haptics… (defaults when null).
  final AppSettings? settings;

  /// Overrides the opacity of [settings].
  final double? opacity;

  /// Layout editor: drag the elements, resize the selected one.
  final bool editing;
  final VoidCallback? onEditDone;

  /// PulseStream menu (a button of the controller when given).
  final VoidCallback? onMenu;
  final ValueChanged<bool>? onHiddenChanged;

  @override
  State<TouchControls> createState() => _TouchControlsState();
}

class _TouchControlsState extends State<TouchControls> {
  final _pad = _PadState();
  bool _hidden = false;
  String? _selected;
  Offset _barOffset = Offset.zero; // the editor bar can be dragged away
  late final AppSettings _s = widget.settings ?? AppSettings();

  @override
  void dispose() {
    _pad
      ..buttons = 0
      ..l2 = 0
      ..r2 = 0
      ..lx = 0
      ..ly = 0
      ..rx = 0
      ..ry = 0;
    _pad.push();
    super.dispose();
  }

  void _button(int bit, bool down) {
    _pad.buttons = down ? (_pad.buttons | bit) : (_pad.buttons & ~bit);
    _pad.push();
  }

  void _trigger(bool left, bool down) {
    if (left) {
      _pad.l2 = down ? 255 : 0;
    } else {
      _pad.r2 = down ? 255 : 0;
    }
    _pad.push();
  }

  void _toggleHidden() {
    if (_hidden) {
      setState(() => _hidden = false);
      widget.onHiddenChanged?.call(false);
      return;
    }
    // release everything before hiding
    _pad
      ..buttons = 0
      ..l2 = 0
      ..r2 = 0
      ..lx = 0
      ..ly = 0
      ..rx = 0
      ..ry = 0;
    _pad.push();
    setState(() => _hidden = true);
    widget.onHiddenChanged?.call(true);
  }

  /// Upright phone: top of the free area under the picture (local px), or
  /// null in landscape.
  double? _portraitTop;

  String _key(String id) => _portraitTop != null ? 'p:$id' : id;

  /// Upright phone: everything in the black area under the picture, like a
  /// controller held under the screen. Shoulders on top, touchpad row, d-pad
  /// and face buttons, then the sticks; small buttons in the middle column.
  Map<String, Offset> _portraitSpots(double w, double h, double top, double unit) {
    final stick = unit * 2.6, small = unit * 0.7, pad = unit * 3;
    final free = h - top;
    // fixed heights of the rows, the rest is spread between them
    final rows = [unit, unit * 1.2, pad, stick];
    final gap = math.max(6.0, (free - rows.reduce((a, b) => a + b)) / (rows.length + 1));
    var y = top + gap;
    final shoulders = y + rows[0] / 2;
    y += rows[0] + gap;
    final second = y + rows[1] / 2;
    y += rows[1] + gap;
    final pads = y + rows[2] / 2;
    y += rows[2] + gap;
    final sticks = math.min(y + rows[3] / 2, h - 6 - stick / 2);
    final side = 8 + pad / 2;
    final stickSide = 8 + stick / 2;
    return {
      'l2': Offset(8 + unit * 0.8, shoulders),
      'l1': Offset(8 + unit * 2.55, shoulders),
      'r1': Offset(w - 8 - unit * 2.55, shoulders),
      'r2': Offset(w - 8 - unit * 0.8, shoulders),
      'share': Offset(8 + small / 2 + 6, second),
      'touchpad': Offset(w / 2, second),
      'options': Offset(w - 8 - small / 2 - 6, second),
      'dpad': Offset(side, pads),
      'face': Offset(w - side, pads),
      'hide': Offset(w / 2, pads - small * 0.55),
      'menu': Offset(w / 2, pads + small * 0.55),
      'lstick': Offset(stickSide, sticks),
      'rstick': Offset(w - stickSide, sticks),
      'l3r3': Offset(w / 2, sticks - small * 0.6),
      'ps': Offset(w / 2, sticks + unit * 0.55),
    };
  }

  List<_Element> _elements(double w, double h) {
    final top = _portraitTop;
    final unit = top == null
        ? (h / 7).clamp(38.0, 70.0) * _s.touchScale // base size of a face button
        : math.min(w / 8.4, (h - top) / 9.2).clamp(32.0, 62.0) * _s.touchScale;
    final stick = unit * 2.6;
    final topY = 12 + unit / 2;
    final small = unit * 0.7;
    // two slots per side: high-outer and low-inner. Preset 0 swaps the d-pad
    // and the left stick (left stick high, like an Xbox controller).
    final outer = _s.touchPreset == 0 && top == null;
    final highLeft = Offset(24 + unit * 1.5, h * 0.30 + unit * 1.5);
    final highRight = Offset(w - 24 - unit * 1.5, h * 0.30 + unit * 1.5);
    final lowLeft = Offset(unit * 3.4 + stick / 2, h - 18 - stick / 2);
    final lowRight = Offset(w - unit * 3.4 - stick / 2, h - 18 - stick / 2);
    final p = top == null ? const <String, Offset>{} : _portraitSpots(w, h, top, unit);
    final padW = top == null ? w * 0.36 : w - 2 * (8 + small + 18);
    final padH = top == null ? unit * 1.6 : unit * 1.2;
    final list = [
      _Element(
        'l2',
        Size(unit * 1.6, unit),
        Offset(16 + unit * 0.8, topY),
        (k) => _RoundButton(label: 'L2', size: unit * k, wide: true, pill: true, onChanged: (d) => _trigger(true, d)),
      ),
      _Element(
        'l1',
        Size(unit * 1.6, unit),
        Offset(16 + unit * 2.65, topY),
        (k) => _RoundButton(label: 'L1', size: unit * k, wide: true, onChanged: (d) => _button(PBButtons.l1, d)),
      ),
      _Element(
        'r1',
        Size(unit * 1.6, unit),
        Offset(w - 16 - unit * 2.65, topY),
        (k) => _RoundButton(label: 'R1', size: unit * k, wide: true, onChanged: (d) => _button(PBButtons.r1, d)),
      ),
      _Element(
        'r2',
        Size(unit * 1.6, unit),
        Offset(w - 16 - unit * 0.8, topY),
        (k) => _RoundButton(label: 'R2', size: unit * k, wide: true, pill: true, onChanged: (d) => _trigger(false, d)),
      ),
      _Element(
        'touchpad',
        Size(padW, padH),
        Offset(w / 2, 12 + unit * 0.8),
        (k) => SizedBox(
          width: padW * k,
          height: padH * k,
          child: _Touchpad(onClick: (d) => _button(PBButtons.touchpad, d)),
        ),
      ),
      _Element(
        'share',
        Size(small, small),
        Offset(w * 0.32 + small / 2, unit * 1.9 + small / 2),
        (k) =>
            _RoundButton(icon: Icons.ios_share_rounded, size: small * k, onChanged: (d) => _button(PBButtons.share, d)),
      ),
      _Element(
        'options',
        Size(small, small),
        Offset(w * 0.68 - small / 2, unit * 1.9 + small / 2),
        (k) => _RoundButton(icon: Icons.menu_rounded, size: small * k, onChanged: (d) => _button(PBButtons.options, d)),
      ),
      _Element(
        'dpad',
        Size(unit * 3, unit * 3),
        outer ? lowLeft : highLeft,
        (k) => _RadialPad(
          size: unit * 3 * k,
          onChanged: _button,
          segments: const [
            _Segment(PBButtons.dpadUp, icon: Icons.keyboard_arrow_up_rounded),
            _Segment(PBButtons.dpadRight, icon: Icons.keyboard_arrow_right_rounded),
            _Segment(PBButtons.dpadDown, icon: Icons.keyboard_arrow_down_rounded),
            _Segment(PBButtons.dpadLeft, icon: Icons.keyboard_arrow_left_rounded),
          ],
        ),
      ),
      _Element(
        'lstick',
        _s.touchFloatingStick ? Size(stick * 1.9, stick * 1.6) : Size(stick, stick),
        outer ? highLeft : lowLeft,
        (k) => _Stick(
          size: stick * k,
          zone: _s.touchFloatingStick ? Size(stick * 1.9 * k, stick * 1.6 * k) : null,
          onChanged: (x, y) {
            _pad
              ..lx = x
              ..ly = y;
            _pad.push();
          },
          onPress: (d) => _button(PBButtons.l3, d),
        ),
      ),
      _Element(
        'face',
        Size(unit * 3, unit * 3),
        highRight,
        (k) => _RadialPad(
          size: unit * 3 * k,
          onChanged: _button,
          segments: const [
            _Segment(PBButtons.triangle, symbol: PsSymbol.triangle, color: G.triangle),
            _Segment(PBButtons.circle, symbol: PsSymbol.circle, color: G.circle),
            _Segment(PBButtons.cross, symbol: PsSymbol.cross, color: G.cross),
            _Segment(PBButtons.square, symbol: PsSymbol.square, color: G.square),
          ],
        ),
      ),
      _Element(
        'rstick',
        Size(stick, stick),
        lowRight,
        (k) => _Stick(
          size: stick * k,
          onChanged: (x, y) {
            _pad
              ..rx = x
              ..ry = y;
            _pad.push();
          },
          onPress: (d) => _button(PBButtons.r3, d),
        ),
      ),
      _Element(
        'ps',
        Size(unit * 0.8, unit * 0.8),
        Offset(w / 2, h - 18 - unit * 0.4),
        (k) => _RoundButton(
          icon: Icons.sports_esports_rounded,
          size: unit * 0.8 * k,
          onChanged: (d) => _button(PBButtons.ps, d),
        ),
      ),
      _Element(
        'l3r3',
        Size(small * 1.6, small),
        Offset(w / 2, h - 18 - unit * 0.8 - small * 0.75),
        (k) => _RoundButton(
          label: 'L3+R3',
          size: small * k,
          wide: true,
          onChanged: (d) => _button(PBButtons.l3 | PBButtons.r3, d),
        ),
      ),
      _Element(
        'hide',
        Size(small * 0.8, small * 0.8),
        Offset(w / 2 - small * 0.55, unit * 1.9 + small / 2),
        (k) => _RoundButton(
          icon: Icons.visibility_off_rounded,
          size: small * 0.8 * k,
          onChanged: (d) {
            if (d) _toggleHidden();
          },
        ),
      ),
      if (widget.onMenu != null)
        _Element(
          'menu',
          Size(small * 0.8, small * 0.8),
          Offset(w / 2 + small * 0.55, unit * 1.9 + small / 2),
          (k) => _RoundButton(
            icon: Icons.more_horiz_rounded,
            size: small * 0.8 * k,
            onChanged: (d) {
              if (d && !widget.editing) widget.onMenu!();
            },
          ),
        ),
    ];
    if (p.isEmpty) return list;
    return [for (final e in list) _Element(e.id, e.size, p[e.id] ?? e.center, e.build)];
  }

  @override
  Widget build(BuildContext context) {
    _alpha = (widget.opacity ?? _s.touchOpacity).clamp(0.1, 1.0);
    _style = _s.touchStyle;
    _haptics = _s.touchHaptics;
    _deadzone = _s.touchDeadzone;
    _curve = const [1.6, 1.0, 0.7][_s.touchResponse.clamp(0, 2)];
    // keep clear of the notch / Dynamic Island and the rounded corners
    final safe = MediaQuery.viewPaddingOf(context);
    final inset = EdgeInsets.only(
      left: math.max(safe.left, 8),
      right: math.max(safe.right, 8),
      top: math.max(safe.top, 4),
      bottom: math.max(safe.bottom * 0.7, 6),
    );
    return Padding(
      padding: inset,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth, h = box.maxHeight;
          // upright phone: the picture is at the top, full width, 16:9
          // (see LensView), the controls go underneath
          final screen = MediaQuery.sizeOf(context);
          _portraitTop = screen.height > screen.width
              ? safe.top + 12 + screen.width * 9 / 16 - inset.top + 4
              : null;
          final elements = _elements(w, h);
          // the floating stick's zone sits under every other control
          elements.sort((a, b) => (a.id == 'lstick' ? 0 : 1) - (b.id == 'lstick' ? 0 : 1));
          final editing = widget.editing;
          final tapToggle = _s.touchTapToggle && !editing;
          if (_hidden && !editing) {
            // hidden: one tap anywhere brings the controls back
            return GestureDetector(behavior: HitTestBehavior.opaque, onTap: _toggleHidden);
          }
          return Material(
            type: MaterialType.transparency,
            child: RepaintBoundary(
              child: Stack(
                children: [
                  if (tapToggle)
                    Positioned.fill(
                      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _toggleHidden),
                    ),
                  if (editing) Positioned.fill(child: ColoredBox(color: Colors.black.withValues(alpha: 0.35))),
                  for (final e in elements) _place(e, w, h, editing),
                  if (editing) _editBar(w),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _place(_Element e, double w, double h, bool editing) {
    final custom = _s.touchLayout[_key(e.id)];
    final k = custom?[2] ?? 1.0;
    final c = custom == null ? e.center : Offset(custom[0] * w, custom[1] * h);
    final size = Size(e.size.width * k, e.size.height * k);
    Widget child = e.build(k);
    if (editing) {
      final selected = _selected == e.id;
      child = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _selected = e.id),
        onPanStart: (_) => setState(() => _selected = e.id),
        onPanUpdate: (d) {
          final n = c + d.delta;
          setState(() {
            _s.touchLayout[_key(e.id)] = [(n.dx / w).clamp(0.0, 1.0), (n.dy / h).clamp(0.0, 1.0), k];
          });
        },
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? G.accent : Colors.white.withValues(alpha: 0.35),
              width: selected ? 2 : 1,
            ),
          ),
          child: IgnorePointer(child: child),
        ),
      );
    }
    return Positioned(left: c.dx - size.width / 2, top: c.dy - size.height / 2, child: child);
  }

  void _resizeSelected(double factor, double w, double h) {
    final id = _selected;
    if (id == null) return;
    final e = _elements(w, h).firstWhere((e) => e.id == id);
    final cur = _s.touchLayout[_key(id)];
    final k = ((cur?[2] ?? 1.0) * factor).clamp(0.5, 2.2);
    final c = cur == null ? Offset(e.center.dx / w, e.center.dy / h) : Offset(cur[0], cur[1]);
    setState(() => _s.touchLayout[_key(id)] = [c.dx, c.dy, k]);
  }

  Widget _editBar(double w) {
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      bottom: 0,
      child: LayoutBuilder(
        builder: (context, box) => Align(
          alignment: const Alignment(0, 0.15),
          child: Transform.translate(
            offset: _barOffset,
            child: GestureDetector(
              onPanUpdate: (d) => setState(() => _barOffset += d.delta),
              child: GlassPanel(
                radius: 22,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.drag_indicator_rounded, size: 16, color: G.tertiary),
                        const SizedBox(width: 4),
                        Text(
                          _selected == null ? 'Faites glisser les boutons' : 'Taille de l’élément',
                          style: G.callout,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        GlassIconButton(
                          icon: Icons.remove_rounded,
                          size: 40,
                          onTap: _selected == null ? null : () => _resizeSelected(1 / 1.1, box.maxWidth, box.maxHeight),
                        ),
                        const SizedBox(width: 8),
                        GlassIconButton(
                          icon: Icons.add_rounded,
                          size: 40,
                          onTap: _selected == null ? null : () => _resizeSelected(1.1, box.maxWidth, box.maxHeight),
                        ),
                        const SizedBox(width: 14),
                        GlassButton(
                          label: 'Réinitialiser',
                          onTap: () => setState(() {
                            _s.touchLayout.clear();
                            _selected = null;
                          }),
                        ),
                        const SizedBox(width: 8),
                        GlassButton(label: 'Terminé', prominent: true, onTap: widget.onEditDone),
                      ],
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: 330,
                      child: GlassSegmented<int>(
                        value: _s.touchStyle,
                        values: const [0, 1, 2],
                        label: (v) => AppSettings.touchStyleLabels[v],
                        onChanged: (v) => setState(() => _s.touchStyle = v),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

class _RoundButton extends StatefulWidget {
  const _RoundButton({
    this.label,
    this.icon,
    required this.size,
    required this.onChanged,
    this.wide = false,
    this.pill = false,
  });

  /// Trigger: a taller capsule, easier to find with the index finger.
  final bool pill;
  final String? label;
  final IconData? icon;
  final double size;
  final bool wide;
  final ValueChanged<bool> onChanged;

  @override
  State<_RoundButton> createState() => _RoundButtonState();
}

class _RoundButtonState extends State<_RoundButton> {
  final _pointers = <int>{};

  void _set(int pointer, bool down) {
    final was = _pointers.isNotEmpty;
    down ? _pointers.add(pointer) : _pointers.remove(pointer);
    final now = _pointers.isNotEmpty;
    if (was != now) {
      widget.onChanged(now);
      if (now && _haptics) HapticFeedback.selectionClick(); // short tick, like a real button
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final pressed = _pointers.isNotEmpty;
    const color = Colors.white;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) => _set(e.pointer, true),
      onPointerUp: (e) => _set(e.pointer, false),
      onPointerCancel: (e) => _set(e.pointer, false),
      child: AnimatedScale(
        scale: pressed ? 0.9 : 1.0,
        duration: Duration(milliseconds: pressed ? 50 : 220),
        curve: pressed ? Curves.easeOut : Curves.elasticOut,
        child: Container(
          width: widget.wide ? widget.size * 1.6 : widget.size,
          height: widget.pill ? widget.size * 0.82 : widget.size,
          decoration: ShapeDecoration(
            shape: widget.pill
                ? StadiumBorder(
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: _alpha * (pressed ? 0.8 : 0.45)),
                      width: _style == 2 ? 1.6 : 1.2,
                    ),
                  )
                : _shape(widget.size, widget.wide, Colors.white.withValues(alpha: _alpha * (pressed ? 0.7 : 0.35))),
            gradient: _style == 2 && !pressed
                ? null
                : LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: pressed
                        ? [color.withValues(alpha: _alpha * 0.55), color.withValues(alpha: _alpha * 0.30)]
                        : [
                            Colors.white.withValues(alpha: _alpha * 0.22),
                            Colors.white.withValues(alpha: _alpha * 0.06),
                          ],
                  ),
            shadows: [if (pressed) BoxShadow(color: color.withValues(alpha: _alpha * 0.6), blurRadius: 18)],
          ),
          alignment: Alignment.center,
          child: widget.icon != null
              ? Icon(
                  widget.icon,
                  color: color.withValues(alpha: _alpha),
                  size: widget.size * 0.5,
                )
              : Text(
                  widget.label ?? '',
                  style: TextStyle(
                    fontFamily: G.font,
                    color: color,
                    fontWeight: FontWeight.w700,
                    fontSize: widget.size * ((widget.label?.length ?? 0) > 3 ? 0.27 : 0.36),
                  ),
                ),
        ),
      ),
    );
  }
}

/// Button outline for the current style.
ShapeBorder _shape(double size, bool wide, Color border) {
  final side = BorderSide(color: border, width: _style == 2 ? 1.6 : 1.2);
  if (_style == 1 && !wide) {
    return StarBorder.polygon(sides: 6, rotation: 30, pointRounding: 0.25, side: side);
  }
  return RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(_style == 1 ? size * 0.3 : size), side: side);
}

class _Segment {
  const _Segment(this.bit, {this.symbol, this.icon, this.color});
  final int bit;
  final PsSymbol? symbol;
  final IconData? icon;
  final Color? color;
}

/// Four buttons as the segments of one ring (up, right, down, left). The
/// finger can slide from one segment to the next without lifting, and a
/// touch on the border between two segments presses both (diagonals,
/// two face buttons at once).
class _RadialPad extends StatefulWidget {
  const _RadialPad({required this.size, required this.segments, required this.onChanged});
  final double size;
  final List<_Segment> segments;
  final void Function(int bit, bool down) onChanged;

  @override
  State<_RadialPad> createState() => _RadialPadState();
}

class _RadialPadState extends State<_RadialPad> {
  final _touches = <int, int>{}; // pointer -> mask of segment indexes
  int _mask = 0;

  @override
  void dispose() {
    for (var i = 0; i < 4; i++) {
      if (_mask & (1 << i) != 0) widget.onChanged(widget.segments[i].bit, false);
    }
    super.dispose();
  }

  int _hit(Offset local) {
    final r = widget.size / 2;
    final v = local - Offset(r, r);
    if (v.distance < r * 0.16) return 0; // centre: nothing
    // angle from "up", clockwise, in degrees
    var a = math.atan2(v.dx, -v.dy) * 180 / math.pi;
    if (a < 0) a += 360;
    var m = 0;
    for (var i = 0; i < 4; i++) {
      var d = (a - i * 90).abs() % 360;
      if (d > 180) d = 360 - d;
      if (d <= 45 - 0.01) m |= 1 << i;
      // near the border: both neighbours
      if (d < 45 + 13 && d > 45 - 13) m |= 1 << i;
    }
    return m;
  }

  void _apply() {
    var m = 0;
    for (final v in _touches.values) {
      m |= v;
    }
    if (m == _mask) return;
    final pressed = m & ~_mask;
    for (var i = 0; i < 4; i++) {
      final bit = 1 << i;
      if ((m ^ _mask) & bit != 0) widget.onChanged(widget.segments[i].bit, m & bit != 0);
    }
    if (pressed != 0 && _haptics) HapticFeedback.selectionClick();
    setState(() => _mask = m);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        _touches[e.pointer] = _hit(e.localPosition);
        _apply();
      },
      onPointerMove: (e) {
        if (!_touches.containsKey(e.pointer)) return;
        _touches[e.pointer] = _hit(e.localPosition);
        _apply();
      },
      onPointerUp: (e) {
        _touches.remove(e.pointer);
        _apply();
      },
      onPointerCancel: (e) {
        _touches.remove(e.pointer);
        _apply();
      },
      child: SizedBox(
        width: s,
        height: s,
        child: CustomPaint(
          painter: _RingPainter(segments: widget.segments, mask: _mask),
          child: Stack(
            children: [
              for (var i = 0; i < 4; i++) _label(i, s),
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(int i, double s) {
    final seg = widget.segments[i];
    final a = i * math.pi / 2;
    final r = s * 0.335;
    final c = Offset(s / 2 + math.sin(a) * r, s / 2 - math.cos(a) * r);
    final pressed = _mask & (1 << i) != 0;
    final color = (seg.color ?? Colors.white).withValues(alpha: _alpha);
    final icon = s * 0.17;
    return Positioned(
      left: c.dx - icon / 2 - 4,
      top: c.dy - icon / 2 - 4,
      child: SizedBox(
        width: icon + 8,
        height: icon + 8,
        child: Center(
          child: AnimatedScale(
            scale: pressed ? 0.86 : 1,
            duration: const Duration(milliseconds: 80),
            child: seg.symbol != null
                ? PsSymbolIcon(seg.symbol!, size: icon, color: pressed ? Colors.white : color)
                : Icon(seg.icon, size: icon * 1.25, color: pressed ? Colors.white : color),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.segments, required this.mask});
  final List<_Segment> segments;
  final int mask;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final outer = size.width / 2 - 1;
    final inner = outer * 0.36;
    const gap = 0.07; // radians between segments
    for (var i = 0; i < 4; i++) {
      final start = -math.pi / 2 + i * math.pi / 2 - math.pi / 4 + gap / 2;
      const sweep = math.pi / 2 - gap;
      final path = Path()
        ..arcTo(Rect.fromCircle(center: c, radius: outer), start, sweep, true)
        ..arcTo(Rect.fromCircle(center: c, radius: inner), start + sweep, -sweep, false)
        ..close();
      final pressed = mask & (1 << i) != 0;
      final color = segments[i].color ?? Colors.white;
      if (pressed || _style != 2) {
        canvas.drawPath(
          path,
          Paint()
            ..shader = RadialGradient(
              colors: pressed
                  ? [color.withValues(alpha: _alpha * 0.30), color.withValues(alpha: _alpha * 0.60)]
                  : [Colors.white.withValues(alpha: _alpha * 0.05), Colors.white.withValues(alpha: _alpha * 0.18)],
            ).createShader(Rect.fromCircle(center: c, radius: outer)),
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _style == 2 ? 1.6 : 1.2
          ..color = Colors.white.withValues(alpha: _alpha * (pressed ? 0.75 : 0.35)),
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.mask != mask;
}

/// Analog stick. Double-tap-and-hold = L3/R3.
class _Stick extends StatefulWidget {
  const _Stick({required this.size, required this.onChanged, required this.onPress, this.zone});
  final double size;
  /// Floating stick: the whole zone is touchable and the stick appears
  /// under the thumb wherever it lands.
  final Size? zone;
  final void Function(double x, double y) onChanged;
  final ValueChanged<bool> onPress;

  @override
  State<_Stick> createState() => _StickState();
}

class _StickState extends State<_Stick> {
  int? _pointer;
  Offset _knob = Offset.zero;
  Offset? _origin; // floating: centre of the stick in the zone
  DateTime _lastUp = DateTime.fromMillisecondsSinceEpoch(0);
  bool _clicked = false;

  Offset get _center {
    final z = widget.zone;
    final r = widget.size / 2;
    if (z == null) return Offset(r, r);
    return _origin ?? Offset(z.width / 2, z.height / 2);
  }

  void _update(Offset local) {
    final r = widget.size / 2;
    var v = local - _center;
    if (v.distance > r) v = v / v.distance * r;
    setState(() => _knob = v);
    var x = v.dx / r, y = v.dy / r;
    // radial dead zone, then response curve (precise / normal / fast)
    final mag = math.sqrt(x * x + y * y);
    if (mag <= _deadzone) {
      x = y = 0;
    } else {
      final m = math.pow(((mag - _deadzone) / (1 - _deadzone)).clamp(0.0, 1.0), _curve).toDouble();
      x = x / mag * m;
      y = y / mag * m;
    }
    widget.onChanged(x, y);
  }

  void _release() {
    _pointer = null;
    setState(() {
      _knob = Offset.zero;
      _origin = null;
    });
    widget.onChanged(0, 0);
    if (_clicked) {
      _clicked = false;
      widget.onPress(false);
    }
    _lastUp = DateTime.now();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        if (_pointer != null) return;
        _pointer = e.pointer;
        if (DateTime.now().difference(_lastUp) < const Duration(milliseconds: 250)) {
          _clicked = true;
          widget.onPress(true);
        }
        final z = widget.zone;
        if (z != null) {
          // the stick appears under the thumb (kept inside the zone)
          final r = widget.size / 2;
          _origin = Offset(
            e.localPosition.dx.clamp(r * 0.6, math.max(r * 0.6, z.width - r * 0.6)),
            e.localPosition.dy.clamp(r * 0.6, math.max(r * 0.6, z.height - r * 0.6)),
          );
        }
        _update(e.localPosition);
      },
      onPointerMove: (e) {
        if (e.pointer == _pointer) _update(e.localPosition);
      },
      onPointerUp: (e) {
        if (e.pointer == _pointer) _release();
      },
      onPointerCancel: (e) {
        if (e.pointer == _pointer) _release();
      },
      child: _floatingFrame(
        SizedBox(
        width: s,
        height: s,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    Colors.white.withValues(alpha: _alpha * 0.04),
                    Colors.white.withValues(alpha: _alpha * 0.14),
                  ],
                ),
                border: Border.all(color: Colors.white.withValues(alpha: _alpha * 0.35), width: 1.2),
              ),
            ),
            Transform.translate(
              offset: _knob,
              child: Container(
                width: s * 0.42,
                height: s * 0.42,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: _clicked
                        ? [Colors.white.withValues(alpha: _alpha * 0.9), Colors.white.withValues(alpha: _alpha * 0.6)]
                        : [
                            Colors.white.withValues(alpha: _alpha * 0.55),
                            Colors.white.withValues(alpha: _alpha * 0.22),
                          ],
                  ),
                  border: Border.all(color: Colors.white.withValues(alpha: _alpha * 0.6), width: 1),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: _alpha * 0.3),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _floatingFrame(Widget stick) {
    final z = widget.zone;
    if (z == null) return stick;
    final c = _center;
    final r = widget.size / 2;
    return SizedBox(
      width: z.width,
      height: z.height,
      child: Stack(
        children: [
          Positioned(
            left: c.dx - r,
            top: c.dy - r,
            // idle: a fainter stick shows where the zone is
            child: AnimatedOpacity(
              opacity: _pointer == null ? 0.55 : 1,
              duration: const Duration(milliseconds: 150),
              child: stick,
            ),
          ),
        ],
      ),
    );
  }
}

/// Touchpad strip: forwards finger positions (up to 2) to the console.
/// A quick tap sends a touchpad click; holding a finger still clicks too
/// (held until the finger is lifted).
class _Touchpad extends StatefulWidget {
  const _Touchpad({required this.onClick});

  final ValueChanged<bool> onClick;

  @override
  State<_Touchpad> createState() => _TouchpadState();
}

class _TouchpadState extends State<_Touchpad> {
  final _ids = <int, int>{}; // pointer -> console touch id
  final _starts = <int, (Offset, DateTime)>{};
  Size _size = Size.zero;
  Timer? _holdTimer;
  int? _holdPointer;
  bool _holding = false;

  @override
  void dispose() {
    _holdTimer?.cancel();
    if (_holding) widget.onClick(false);
    super.dispose();
  }

  void _endHold(int pointer) {
    if (pointer != _holdPointer) return;
    _holdTimer?.cancel();
    _holdPointer = null;
    if (_holding) {
      _holding = false;
      widget.onClick(false);
      _starts.remove(pointer); // no extra tap click
    }
  }

  void _maybeClick(int pointer, Offset pos) {
    final start = _starts.remove(pointer);
    if (start == null) return;
    final quick = DateTime.now().difference(start.$2) < const Duration(milliseconds: 220);
    if (quick && (pos - start.$1).distance < 12) {
      widget.onClick(true);
      Future.delayed(const Duration(milliseconds: 60), () => widget.onClick(false));
    }
  }

  Offset _map(Offset p) =>
      Offset((p.dx / _size.width * 1919).clamp(0, 1919), (p.dy / _size.height * 1079).clamp(0, 1079));

  @override
  Widget build(BuildContext context) {
    final core = PulseStreamCore.instance;
    return LayoutBuilder(
      builder: (context, box) {
        _size = Size(box.maxWidth, box.maxHeight);
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            if (_ids.length >= 2) return;
            final p = _map(e.localPosition);
            _ids[e.pointer] = core.touch(0, -1, p.dx, p.dy);
            _starts[e.pointer] = (e.localPosition, DateTime.now());
            if (_holdPointer == null) {
              _holdPointer = e.pointer;
              _holdTimer?.cancel();
              _holdTimer = Timer(const Duration(milliseconds: 450), () {
                final start = _starts[e.pointer];
                if (_holdPointer != e.pointer || start == null) return;
                _holding = true;
                if (_haptics) HapticFeedback.mediumImpact();
                widget.onClick(true);
                setState(() {});
              });
            }
            setState(() {});
          },
          onPointerMove: (e) {
            final id = _ids[e.pointer];
            if (id == null) return;
            final p = _map(e.localPosition);
            core.touch(1, id, p.dx, p.dy);
            final start = _starts[e.pointer];
            if (!_holding && e.pointer == _holdPointer && start != null && (e.localPosition - start.$1).distance > 12) {
              _holdTimer?.cancel(); // it's a swipe, not a hold
            }
          },
          onPointerUp: (e) {
            final id = _ids.remove(e.pointer);
            if (id != null) core.touch(2, id, 0, 0);
            _endHold(e.pointer);
            _maybeClick(e.pointer, e.localPosition);
            setState(() {});
          },
          onPointerCancel: (e) {
            final id = _ids.remove(e.pointer);
            if (id != null) core.touch(2, id, 0, 0);
            _endHold(e.pointer);
            _starts.remove(e.pointer);
            setState(() {});
          },
          child: Container(
            decoration: ShapeDecoration(
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(22),
                side: BorderSide(color: Colors.white.withValues(alpha: _alpha * 0.35), width: 1.2),
              ),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: _ids.isEmpty && _style == 2
                    ? [Colors.transparent, Colors.transparent]
                    : _ids.isEmpty
                    ? [Colors.white.withValues(alpha: _alpha * 0.16), Colors.white.withValues(alpha: _alpha * 0.04)]
                    : [Colors.white.withValues(alpha: _alpha * 0.32), Colors.white.withValues(alpha: _alpha * 0.14)],
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              'PAVÉ TACTILE',
              style: TextStyle(
                fontFamily: G.font,
                color: Colors.white.withValues(alpha: 0.6 * _alpha),
                fontSize: 10.5,
                letterSpacing: 2.4,
              ),
            ),
          ),
        );
      },
    );
  }
}
