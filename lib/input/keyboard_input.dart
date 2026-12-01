// SPDX-License-Identifier: AGPL-3.0-only
//
// Keyboard -> PlayStation controller mapping for desktop. Uses *physical*
// keys so the layout is position-based (ZQSD on AZERTY == WASD on QWERTY).

import 'package:flutter/services.dart';
import 'package:playbridge_core/playbridge_core.dart';

class KeyboardInput {
  final _pressed = <PhysicalKeyboardKey>{};

  static final Map<PhysicalKeyboardKey, int> _buttons = {
    PhysicalKeyboardKey.arrowUp: PBButtons.dpadUp,
    PhysicalKeyboardKey.arrowDown: PBButtons.dpadDown,
    PhysicalKeyboardKey.arrowLeft: PBButtons.dpadLeft,
    PhysicalKeyboardKey.arrowRight: PBButtons.dpadRight,
    PhysicalKeyboardKey.enter: PBButtons.cross,
    PhysicalKeyboardKey.numpadEnter: PBButtons.cross,
    PhysicalKeyboardKey.space: PBButtons.cross,
    PhysicalKeyboardKey.backspace: PBButtons.circle,
    PhysicalKeyboardKey.keyR: PBButtons.square,
    PhysicalKeyboardKey.keyF: PBButtons.triangle,
    PhysicalKeyboardKey.keyQ: PBButtons.l1,
    PhysicalKeyboardKey.keyE: PBButtons.r1,
    PhysicalKeyboardKey.shiftLeft: PBButtons.l3,
    PhysicalKeyboardKey.keyV: PBButtons.r3,
    PhysicalKeyboardKey.tab: PBButtons.options,
    PhysicalKeyboardKey.keyP: PBButtons.share,
    PhysicalKeyboardKey.home: PBButtons.ps,
    PhysicalKeyboardKey.keyT: PBButtons.touchpad,
  };

  static final _handled = {
    ..._buttons.keys,
    PhysicalKeyboardKey.keyW,
    PhysicalKeyboardKey.keyA,
    PhysicalKeyboardKey.keyS,
    PhysicalKeyboardKey.keyD,
    PhysicalKeyboardKey.keyI,
    PhysicalKeyboardKey.keyJ,
    PhysicalKeyboardKey.keyK,
    PhysicalKeyboardKey.keyL,
    PhysicalKeyboardKey.digit1,
    PhysicalKeyboardKey.digit3,
  };

  /// Returns true when the key is part of the mapping (event consumed).
  bool handle(KeyEvent event) {
    final key = event.physicalKey;
    if (!_handled.contains(key)) return false;
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      if (!_pressed.add(key)) return true;
    } else if (event is KeyUpEvent) {
      _pressed.remove(key);
    }
    _push();
    return true;
  }

  int _axis(PhysicalKeyboardKey neg, PhysicalKeyboardKey pos) =>
      (_pressed.contains(pos) ? 32767 : 0) - (_pressed.contains(neg) ? 32767 : 0);

  void _push() {
    var buttons = 0;
    for (final k in _pressed) {
      buttons |= _buttons[k] ?? 0;
    }
    PulseStreamCore.instance.setInputState(
      PBInputSource.keyboard,
      buttons: buttons,
      l2: _pressed.contains(PhysicalKeyboardKey.digit1) ? 255 : 0,
      r2: _pressed.contains(PhysicalKeyboardKey.digit3) ? 255 : 0,
      lx: _axis(PhysicalKeyboardKey.keyA, PhysicalKeyboardKey.keyD),
      ly: _axis(PhysicalKeyboardKey.keyW, PhysicalKeyboardKey.keyS),
      rx: _axis(PhysicalKeyboardKey.keyJ, PhysicalKeyboardKey.keyL),
      ry: _axis(PhysicalKeyboardKey.keyI, PhysicalKeyboardKey.keyK),
    );
  }

  void reset() {
    _pressed.clear();
    _push();
  }
}
