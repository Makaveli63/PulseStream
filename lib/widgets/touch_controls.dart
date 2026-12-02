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

  List<_Element> _elements(double w, double h) {
    final unit = (h / 7).clamp(38.0, 70.0) * _s.touchScale; // base size of a face button
    final stick = unit * 2.6;
    final topY = 12 + unit / 2;
    final small = unit * 0.7;
    // two slots per side: high-outer and low-inner. Preset 0 swaps the d-pad
    // and the left stick (left stick high, like an Xbox controller).
    final outer = _s.touchPreset == 0;
    final highLeft = Offset(24 + unit * 1.5, h * 0.30 + unit * 1.5);
    final highRight = Offset(w - 24 - unit * 1.5, h * 0.30 + unit * 1.5);
    final lowLeft = Offset(unit * 3.4 + stick / 2, h - 18 - stick / 2);
    final lowRight = Offset(w - unit * 3.4 - stick / 2, h - 18 - stick / 2);
    return [
      _Element(
        'l2',
        Size(unit * 1.6, unit),
        Offset(16 + unit * 0.8, topY),
        (k) => _RoundButton(label: 'L2', size: unit * k, wide: true, onChanged: (d) => _trigger(true, d)),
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
        (k) => _RoundButton(label: 'R2', size: unit * k, wide: true, onChanged: (d) => _trigger(false, d)),
      ),
      _Element(
        'touchpad',
        Size(w * 0.36, unit * 1.6),
        Offset(w / 2, 12 + unit * 0.8),
        (k) => SizedBox(
          width: w * 0.36 * k,
          height: unit * 1.6 * k,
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
        (k) => _DPad(size: unit * k, onChanged: _button),
      ),
      _Element(
        'lstick',
        Size(stick, stick),
        outer ? highLeft : lowLeft,
        (k) => _Stick(
          size: stick * k,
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
        (k) => _FaceButtons(size: unit * k, onChanged: _button),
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
  }

  @override
  Widget build(BuildContext context) {
    _alpha = (widget.opacity ?? _s.touchOpacity).clamp(0.1, 1.0);
    _style = _s.touchStyle;
    _haptics = _s.touchHaptics;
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
          final elements = _elements(w, h);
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
    final custom = _s.touchLayout[e.id];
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
            _s.touchLayout[e.id] = [(n.dx / w).clamp(0.0, 1.0), (n.dy / h).clamp(0.0, 1.0), k];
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
    final cur = _s.touchLayout[id];
    final k = ((cur?[2] ?? 1.0) * factor).clamp(0.5, 2.2);
    final c = cur == null ? Offset(e.center.dx / w, e.center.dy / h) : Offset(cur[0], cur[1]);
    setState(() => _s.touchLayout[id] = [c.dx, c.dy, k]);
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
    this.symbol,
    this.label,
    this.icon,
    this.color,
    required this.size,
    required this.onChanged,
    this.wide = false,
  });

  final PsSymbol? symbol;
  final String? label;
  final IconData? icon;
  final Color? color;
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
    final color = widget.color ?? Colors.white;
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
          height: widget.size,
          decoration: ShapeDecoration(
            shape: _shape(widget.size, widget.wide, Colors.white.withValues(alpha: _alpha * (pressed ? 0.7 : 0.35))),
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
          child: widget.symbol != null
              ? PsSymbolIcon(
                  widget.symbol!,
                  size: widget.size * 0.42,
                  color: color.withValues(alpha: _alpha),
                )
              : widget.icon != null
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
                    fontSize: widget.size * 0.36,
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

class _DPad extends StatelessWidget {
  const _DPad({required this.size, required this.onChanged});
  final double size;
  final void Function(int bit, bool down) onChanged;

  @override
  Widget build(BuildContext context) {
    Widget b(IconData icon, int bit) => _RoundButton(icon: icon, size: size, onChanged: (d) => onChanged(bit, d));
    return SizedBox(
      width: size * 3,
      height: size * 3,
      child: Stack(
        children: [
          Positioned(left: size, top: 0, child: b(Icons.keyboard_arrow_up_rounded, PBButtons.dpadUp)),
          Positioned(left: 0, top: size, child: b(Icons.keyboard_arrow_left_rounded, PBButtons.dpadLeft)),
          Positioned(right: 0, top: size, child: b(Icons.keyboard_arrow_right_rounded, PBButtons.dpadRight)),
          Positioned(left: size, bottom: 0, child: b(Icons.keyboard_arrow_down_rounded, PBButtons.dpadDown)),
        ],
      ),
    );
  }
}

class _FaceButtons extends StatelessWidget {
  const _FaceButtons({required this.size, required this.onChanged});
  final double size;
  final void Function(int bit, bool down) onChanged;

  @override
  Widget build(BuildContext context) {
    Widget b(PsSymbol symbol, Color color, int bit) =>
        _RoundButton(symbol: symbol, color: color, size: size, onChanged: (d) => onChanged(bit, d));
    return SizedBox(
      width: size * 3,
      height: size * 3,
      child: Stack(
        children: [
          Positioned(left: size, top: 0, child: b(PsSymbol.triangle, G.triangle, PBButtons.triangle)),
          Positioned(left: 0, top: size, child: b(PsSymbol.square, G.square, PBButtons.square)),
          Positioned(right: 0, top: size, child: b(PsSymbol.circle, G.circle, PBButtons.circle)),
          Positioned(left: size, bottom: 0, child: b(PsSymbol.cross, G.cross, PBButtons.cross)),
        ],
      ),
    );
  }
}

/// Analog stick. Double-tap-and-hold = L3/R3.
class _Stick extends StatefulWidget {
  const _Stick({required this.size, required this.onChanged, required this.onPress});
  final double size;
  final void Function(double x, double y) onChanged;
  final ValueChanged<bool> onPress;

  @override
  State<_Stick> createState() => _StickState();
}

class _StickState extends State<_Stick> {
  int? _pointer;
  Offset _knob = Offset.zero;
  DateTime _lastUp = DateTime.fromMillisecondsSinceEpoch(0);
  bool _clicked = false;

  void _update(Offset local) {
    final r = widget.size / 2;
    var v = local - Offset(r, r);
    if (v.distance > r) v = v / v.distance * r;
    setState(() => _knob = v);
    var x = v.dx / r, y = v.dy / r;
    // small radial dead zone
    final mag = math.sqrt(x * x + y * y);
    if (mag < 0.08) x = y = 0;
    widget.onChanged(x, y);
  }

  void _release() {
    _pointer = null;
    setState(() => _knob = Offset.zero);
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
      child: SizedBox(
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
