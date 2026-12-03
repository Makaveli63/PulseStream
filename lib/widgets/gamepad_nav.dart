// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:playbridge_core/playbridge_core.dart';

import '../services/app_state.dart';

/// Navigate the app's screens with a controller (D-pad or left stick to
/// move, Cross to select, Circle to go back, L1/R1 to scroll), on every
/// platform: the native core reports the physical pads' state, polled here.
/// Paused while a game is streaming (the pad then drives the console).
class GamepadNav extends StatefulWidget {
  const GamepadNav({super.key, required this.navigatorKey, required this.child});
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  /// Set by the stream screen while the controller belongs to the console.
  static bool paused = false;

  @override
  State<GamepadNav> createState() => _GamepadNavState();
}

class _GamepadNavState extends State<GamepadNav> {
  Timer? _timer;
  int _prev = 0;
  TraversalDirection? _held;
  DateTime _nextRepeat = DateTime(0);

  static const _left = PBButtons.dpadLeft | (1 << 24);
  static const _right = PBButtons.dpadRight | (1 << 25);
  static const _up = PBButtons.dpadUp | (1 << 26);
  static const _down = PBButtons.dpadDown | (1 << 27);

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 16), (_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _poll() {
    final core = AppState.instance.core;
    if (!core.isReady) return;
    final s = core.navState();
    if (GamepadNav.paused) {
      _prev = s; // a button still held when the game ends must not act
      _held = null;
      return;
    }
    final pressed = s & ~_prev;
    _prev = s;

    TraversalDirection? dir;
    if (s & _up != 0) {
      dir = TraversalDirection.up;
    } else if (s & _down != 0) {
      dir = TraversalDirection.down;
    } else if (s & _left != 0) {
      dir = TraversalDirection.left;
    } else if (s & _right != 0) {
      dir = TraversalDirection.right;
    }
    final now = DateTime.now();
    if (dir == null) {
      _held = null;
    } else if (dir != _held) {
      _held = dir;
      _nextRepeat = now.add(const Duration(milliseconds: 380));
      _move(dir);
    } else if (now.isAfter(_nextRepeat)) {
      _nextRepeat = now.add(const Duration(milliseconds: 110));
      _move(dir);
    }

    if (pressed & PBButtons.cross != 0) _activate();
    if (pressed & PBButtons.circle != 0) _back();
    if (pressed & PBButtons.r1 != 0) _scroll(1);
    if (pressed & PBButtons.l1 != 0) _scroll(-1);
  }

  FocusNode? get _focused {
    final f = FocusManager.instance.primaryFocus;
    if (f == null || f is FocusScopeNode || f.context == null) return null;
    return f;
  }

  void _focusFirst() {
    final ctx = widget.navigatorKey.currentState?.overlay?.context;
    final scope = FocusManager.instance.primaryFocus is FocusScopeNode
        ? FocusManager.instance.primaryFocus! as FocusScopeNode
        : (ctx != null ? FocusScope.of(ctx) : FocusManager.instance.rootScope);
    // Top of the screen first (reading order inside the current page).
    final nodes = scope.traversalDescendants.where((n) => n.canRequestFocus && !n.skipTraversal && n.context != null).toList();
    if (nodes.isEmpty) return;
    nodes.sort((a, b) {
      final ra = a.rect, rb = b.rect;
      final dy = ra.top.compareTo(rb.top);
      return (ra.top - rb.top).abs() > 8 ? dy : ra.left.compareTo(rb.left);
    });
    // skip the back arrow / toolbar when something else is there
    final pick = nodes.length > 1 && nodes.first.rect.top < 90 ? nodes[1] : nodes.first;
    pick.requestFocus();
    _reveal(pick);
  }

  void _move(TraversalDirection dir) {
    final f = _focused;
    if (f == null) {
      _focusFirst();
      return;
    }
    if (!f.focusInDirection(dir)) {
      // edge of a list: scroll a little so hidden items come into view
      if (dir == TraversalDirection.down) _scroll(1, small: true);
      if (dir == TraversalDirection.up) _scroll(-1, small: true);
    } else {
      final now = FocusManager.instance.primaryFocus;
      if (now != null) _reveal(now);
    }
  }

  void _reveal(FocusNode n) {
    final ctx = n.context;
    if (ctx == null) return;
    Scrollable.ensureVisible(ctx, alignment: 0.5, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
  }

  void _activate() {
    final f = _focused;
    if (f == null) {
      _focusFirst();
      return;
    }
    final ctx = f.context!;
    HapticFeedback.selectionClick();
    if (Actions.maybeInvoke(ctx, const ActivateIntent()) == null) {
      Actions.maybeInvoke(ctx, const ButtonActivateIntent());
    }
  }

  void _back() {
    widget.navigatorKey.currentState?.maybePop();
  }

  void _scroll(int sign, {bool small = false}) {
    final ctx = _focused?.context ?? widget.navigatorKey.currentState?.overlay?.context;
    if (ctx == null) return;
    ScrollableState? sc;
    try {
      sc = Scrollable.maybeOf(ctx);
    } catch (_) {}
    if (sc == null) return;
    final pos = sc.position;
    final step = small ? 120.0 : pos.viewportDimension * 0.8;
    final to = (pos.pixels + sign * step).clamp(pos.minScrollExtent, pos.maxScrollExtent);
    pos.animateTo(to, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
