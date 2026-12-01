// SPDX-License-Identifier: AGPL-3.0-only
//
// On-screen DualSense-style controller (multi-touch). Every control uses raw
// pointer events (Listener) so several fingers can act simultaneously.

import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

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

/// Opacity of the on-screen controls, applied to each colour instead of a
/// full-screen Opacity layer (which would cost an offscreen pass per video
/// frame on mobile GPUs).
double _alpha = 1;

class TouchControls extends StatefulWidget {
  const TouchControls({super.key, this.opacity = 0.55});

  final double opacity;

  @override
  State<TouchControls> createState() => _TouchControlsState();
}

class _TouchControlsState extends State<TouchControls> {
  final _pad = _PadState();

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

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final h = box.maxHeight;
        final unit = (h / 7).clamp(38.0, 70.0); // base size of a face button
        final stick = unit * 2.6;
        _alpha = widget.opacity.clamp(0.1, 1.0);
        return Material(
          type: MaterialType.transparency,
          child: RepaintBoundary(
            child: Stack(
              children: [
                // ---- shoulders
                Positioned(
                  left: 16,
                  top: 12,
                  child: Row(
                    children: [
                      _Trigger(label: 'L2', size: unit, onChanged: (d) => _trigger(true, d)),
                      SizedBox(width: unit * 0.25),
                      _RoundButton(label: 'L1', size: unit, onChanged: (d) => _button(PBButtons.l1, d), wide: true),
                    ],
                  ),
                ),
                Positioned(
                  right: 16,
                  top: 12,
                  child: Row(
                    children: [
                      _RoundButton(label: 'R1', size: unit, onChanged: (d) => _button(PBButtons.r1, d), wide: true),
                      SizedBox(width: unit * 0.25),
                      _Trigger(label: 'R2', size: unit, onChanged: (d) => _trigger(false, d)),
                    ],
                  ),
                ),

                // ---- touchpad + share/options
                Positioned(
                  top: 12,
                  left: box.maxWidth * 0.32,
                  right: box.maxWidth * 0.32,
                  height: unit * 1.6,
                  child: _Touchpad(onClick: (d) => _button(PBButtons.touchpad, d)),
                ),
                Positioned(
                  top: unit * 1.9,
                  left: box.maxWidth * 0.32,
                  child: _RoundButton(
                    icon: Icons.ios_share_rounded,
                    size: unit * 0.7,
                    onChanged: (d) => _button(PBButtons.share, d),
                  ),
                ),
                Positioned(
                  top: unit * 1.9,
                  right: box.maxWidth * 0.32,
                  child: _RoundButton(
                    icon: Icons.menu_rounded,
                    size: unit * 0.7,
                    onChanged: (d) => _button(PBButtons.options, d),
                  ),
                ),

                // ---- left side: d-pad + left stick
                Positioned(
                  left: 24,
                  top: h * 0.30,
                  child: _DPad(size: unit, onChanged: _button),
                ),
                Positioned(
                  left: unit * 3.4,
                  bottom: 18,
                  child: _Stick(
                    size: stick,
                    onChanged: (x, y) {
                      _pad
                        ..lx = x
                        ..ly = y;
                      _pad.push();
                    },
                    onPress: (d) => _button(PBButtons.l3, d),
                  ),
                ),

                // ---- right side: face buttons + right stick
                Positioned(
                  right: 24,
                  top: h * 0.30,
                  child: _FaceButtons(size: unit, onChanged: _button),
                ),
                Positioned(
                  right: unit * 3.4,
                  bottom: 18,
                  child: _Stick(
                    size: stick,
                    onChanged: (x, y) {
                      _pad
                        ..rx = x
                        ..ry = y;
                      _pad.push();
                    },
                    onPress: (d) => _button(PBButtons.r3, d),
                  ),
                ),

                // ---- PS button
                Positioned(
                  bottom: 18,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: _RoundButton(
                      icon: Icons.sports_esports_rounded,
                      size: unit * 0.8,
                      onChanged: (d) => _button(PBButtons.ps, d),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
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
      if (now) HapticFeedback.selectionClick(); // short tick, like a real button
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
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(widget.size),
              side: BorderSide(color: Colors.white.withValues(alpha: _alpha * (pressed ? 0.7 : 0.35)), width: 1.2),
            ),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: pressed
                  ? [color.withValues(alpha: _alpha * 0.55), color.withValues(alpha: _alpha * 0.30)]
                  : [Colors.white.withValues(alpha: _alpha * 0.22), Colors.white.withValues(alpha: _alpha * 0.06)],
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

class _Trigger extends StatelessWidget {
  const _Trigger({required this.label, required this.size, required this.onChanged});
  final String label;
  final double size;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => _RoundButton(label: label, size: size, onChanged: onChanged, wide: true);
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
/// A quick tap also sends a touchpad click.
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
            setState(() {});
          },
          onPointerMove: (e) {
            final id = _ids[e.pointer];
            if (id == null) return;
            final p = _map(e.localPosition);
            core.touch(1, id, p.dx, p.dy);
          },
          onPointerUp: (e) {
            final id = _ids.remove(e.pointer);
            if (id != null) core.touch(2, id, 0, 0);
            _maybeClick(e.pointer, e.localPosition);
            setState(() {});
          },
          onPointerCancel: (e) {
            final id = _ids.remove(e.pointer);
            if (id != null) core.touch(2, id, 0, 0);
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
                colors: _ids.isEmpty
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
