// SPDX-License-Identifier: AGPL-3.0-only
//
// "Liquid glass" design system: frosted translucent material with a specular
// rim, continuous (superellipse) corners, springy press feedback and an
// animated aurora backdrop for the glass to refract.

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoSwitch, CupertinoSlider;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

abstract final class G {
  static const bg = Color(0xFF1C1C1F); // charcoal, like Asobi
  static const surface = Color(0xFF26272B); // sheets
  static const cardBlue = Color(0xFF2C55D3); // console card
  static const accent = Color(0xFF0A84FF); // system blue (dark)
  static const green = Color(0xFF30D158);
  static const orange = Color(0xFFFF9F0A);
  static const red = Color(0xFFFF453A);
  static const grey = Color(0xFF8E8E93);
  static const label = Color(0xFFF5F5F7);
  static const secondary = Color(0x99EBEBF5); // 60 %
  static const tertiary = Color(0x4DEBEBF5); // 30 %
  static const separator = Color(0x33FFFFFF);

  static const cross = Color(0xFF8AB4F8);
  static const circle = Color(0xFFFF7B7B);
  static const square = Color(0xFFF2A7E4);
  static const triangle = Color(0xFF5EEAC8);

  static const radius = 30.0;

  /// Performance mode (phones/tablets): no live backdrop blur and a still
  /// background. Live blur re-renders every glass surface each frame, which
  /// is far too heavy for mobile GPUs.
  static bool lite = Platform.isAndroid || Platform.isIOS;

  /// Home background style (AppSettings.homeStyle): 0 animated, 1 still, 2 classic.
  static final background = ValueNotifier<int>(0);

  /// True while a game is streamed: the background is hidden behind the
  /// video, so it stops moving (no GPU work for nothing).
  static final backgroundPaused = ValueNotifier<bool>(false);
  static const font = 'Inter';

  static TextStyle largeTitle = const TextStyle(
    fontFamily: font,
    fontSize: 34,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.9,
    color: label,
    height: 1.1,
  );
  static TextStyle title = const TextStyle(
    fontFamily: font,
    fontSize: 22,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.5,
    color: label,
  );
  static TextStyle headline = const TextStyle(
    fontFamily: font,
    fontSize: 17,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.4,
    color: label,
  );
  static TextStyle body = const TextStyle(
    fontFamily: font,
    fontSize: 16,
    fontWeight: FontWeight.w400,
    letterSpacing: -0.3,
    color: label,
  );
  static TextStyle callout = const TextStyle(
    fontFamily: font,
    fontSize: 14.5,
    fontWeight: FontWeight.w400,
    letterSpacing: -0.2,
    color: secondary,
    height: 1.35,
  );
  static TextStyle caption = const TextStyle(
    fontFamily: font,
    fontSize: 12.5,
    fontWeight: FontWeight.w500,
    letterSpacing: 0,
    color: secondary,
  );
  static TextStyle sectionHeader = const TextStyle(
    fontFamily: font,
    fontSize: 20,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.3,
    color: Color(0xFF9A9AA2),
  );
}

// ---------------------------------------------------------------------------
// Backdrop
// ---------------------------------------------------------------------------

/// Slowly drifting colour fields behind the glass (like a wallpaper).
class AuroraBackground extends StatefulWidget {
  const AuroraBackground({super.key, this.child});
  final Widget? child;

  @override
  State<AuroraBackground> createState() => _AuroraBackgroundState();
}

class _AuroraBackgroundState extends State<AuroraBackground> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 90));

  @override
  void initState() {
    super.initState();
    G.background.addListener(_sync);
    G.backgroundPaused.addListener(_sync);
    _sync();
  }

  void _sync() {
    final run = G.background.value == 0 && !G.backgroundPaused.value;
    if (run && !_c.isAnimating) {
      _c.repeat();
    } else if (!run && _c.isAnimating) {
      _c.stop();
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    G.background.removeListener(_sync);
    G.backgroundPaused.removeListener(_sync);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final classic = G.background.value == 2;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (G.backgroundPaused.value)
          const ColoredBox(color: G.bg)
        else
        RepaintBoundary(
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, _) => CustomPaint(painter: _AuroraPainter(_c.value, classic: classic)),
          ),
        ),
        if (widget.child != null) widget.child!,
      ],
    );
  }
}

class _AuroraPainter extends CustomPainter {
  _AuroraPainter(this.t, {this.classic = false});
  final double t;
  final bool classic;

  /// Charcoal backdrop crossed by wide, soft grey waves (Asobi-like).
  /// Animated mode: the waves drift very slowly.
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = G.bg);
    final w = size.width, h = size.height;
    final phase = 2 * math.pi * t;
    // (vertical position, amplitude, thickness, opacity)
    const bands = [(0.12, 0.10, 0.20, 0.07), (0.52, 0.08, 0.26, 0.05), (0.86, 0.09, 0.22, 0.06)];
    for (var i = 0; i < (classic ? 1 : bands.length); i++) {
      final (y, amp, thick, alpha) = bands[i];
      final path = Path();
      double top(double x) => h * (y + amp * math.sin(x / w * math.pi * 1.2 + phase + i * 1.7)) - x / w * h * 0.08;
      path.moveTo(0, top(0));
      for (var x = 0.0; x <= w; x += w / 64) {
        path.lineTo(x, top(x));
      }
      for (var x = w; x >= 0; x -= w / 64) {
        path.lineTo(x, top(x) + h * thick * (0.75 + 0.25 * math.cos(x / w * math.pi + i)));
      }
      path.close();
      final b = path.getBounds();
      canvas.drawPath(
        path,
        Paint()
          ..shader = ui.Gradient.linear(b.topCenter, b.bottomCenter, [
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: alpha),
            Colors.white.withValues(alpha: alpha * 0.6),
            Colors.white.withValues(alpha: 0),
          ], const [0, 0.25, 0.7, 1]),
      );
    }
  }

  @override
  bool shouldRepaint(_AuroraPainter old) => old.t != t || old.classic != classic;
}

// ---------------------------------------------------------------------------
// Glass material
// ---------------------------------------------------------------------------

/// Frosted, refractive glass surface with a specular rim.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.radius = G.radius,
    this.padding = EdgeInsets.zero,
    this.blur = 28,
    this.tint,
    this.tintStrength = 0.0,
    this.shadow = true,
    this.frost = 1.0,
    this.overlay = false,
  });

  /// Floating surface (dialog, sheet) over other content: without live blur
  /// (performance mode) it gets a dark backing, otherwise the text behind
  /// shows through and both become unreadable.
  final bool overlay;

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double blur;
  final Color? tint;
  final double tintStrength;
  final bool shadow;

  /// Opacity multiplier of the white frost.
  final double frost;

  @override
  Widget build(BuildContext context) {
    final br = BorderRadius.circular(radius);
    final t = tint;
    final lite = G.lite;
    final frost = lite ? this.frost * 1.45 : this.frost; // compensate the missing blur
    Widget surface = CustomPaint(
      foregroundPainter: _RimPainter(radius),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: t != null && tintStrength >= 0.5
              ? LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color.lerp(t, Colors.white, 0.18)!.withValues(alpha: tintStrength),
                    t.withValues(alpha: tintStrength * 0.92),
                  ],
                )
              : LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color.lerp(Colors.white.withValues(alpha: 0.17 * frost), t, tintStrength)!,
                    Color.lerp(Colors.white.withValues(alpha: 0.06 * frost), t?.withValues(alpha: 0.5), tintStrength)!,
                    Color.lerp(Colors.white.withValues(alpha: 0.10 * frost), t, tintStrength)!,
                  ],
                  stops: const [0.0, 0.55, 1.0],
                ),
        ),
        child: Padding(padding: padding, child: child),
      ),
    );
    if (overlay && lite) {
      surface = DecoratedBox(
        decoration: const BoxDecoration(color: Color(0xE6141222)),
        child: surface,
      );
    }
    Widget glass = ClipRSuperellipse(
      borderRadius: br,
      child: lite || blur <= 0
          ? surface
          : BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
              child: surface,
            ),
    );
    if (shadow) {
      // Soft drop shadow (a rounded rect is visually identical once blurred);
      // tinted surfaces get a coloured glow, like iOS prominent buttons.
      final glowing = t != null && tintStrength >= 0.5;
      glass = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: br,
          boxShadow: [
            glowing
                ? BoxShadow(
                    color: t.withValues(alpha: 0.38),
                    blurRadius: 22,
                    spreadRadius: -4,
                    offset: const Offset(0, 8),
                  )
                : BoxShadow(
                    color: Colors.black.withValues(alpha: 0.30),
                    blurRadius: 34,
                    spreadRadius: -6,
                    offset: const Offset(0, 16),
                  ),
          ],
        ),
        child: glass,
      );
    }
    return glass;
  }
}

/// Specular highlight: bright top-left rim fading out, a faint lower rim and
/// a soft sheen on the upper part of the surface.
class _RimPainter extends CustomPainter {
  _RimPainter(this.radius);
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shape = RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(radius));
    final path = shape.getOuterPath(rect.deflate(0.6));

    final sheen = Paint()
      ..shader = ui.Gradient.linear(rect.topCenter, Offset(rect.center.dx, rect.top + size.height * 0.45), [
        Colors.white.withValues(alpha: 0.10),
        Colors.white.withValues(alpha: 0.0),
      ]);
    canvas.drawPath(path, sheen);

    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..shader = ui.Gradient.linear(
        rect.topLeft,
        rect.bottomRight,
        [
          Colors.white.withValues(alpha: 0.65),
          Colors.white.withValues(alpha: 0.10),
          Colors.white.withValues(alpha: 0.04),
          Colors.white.withValues(alpha: 0.30),
        ],
        const [0.0, 0.35, 0.7, 1.0],
      );
    canvas.drawPath(path, rim);
  }

  @override
  bool shouldRepaint(_RimPainter old) => old.radius != radius;
}

/// Springy press feedback shared by every glass control.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.onTap, this.scale = 0.95, this.haptic = true});
  final Widget child;
  final VoidCallback? onTap;
  final double scale;
  final bool haptic;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return FocusableActionDetector(
      enabled: enabled,
      mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap?.call();
            return null;
          },
        ),
      },
      child: Builder(
        builder: (context) {
          final focused = Focus.of(context).hasFocus;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: enabled ? (_) => setState(() => _down = true) : null,
            onTapCancel: enabled ? () => setState(() => _down = false) : null,
            onTapUp: enabled ? (_) => setState(() => _down = false) : null,
            onTap: enabled
                ? () {
                    if (widget.haptic) HapticFeedback.selectionClick();
                    widget.onTap!();
                  }
                : null,
            child: AnimatedScale(
              scale: _down ? widget.scale : (focused ? 1.03 : 1.0),
              duration: Duration(milliseconds: _down ? 90 : 260),
              curve: _down ? Curves.easeOut : Curves.elasticOut,
              child: AnimatedOpacity(
                opacity: enabled ? 1 : 0.45,
                duration: const Duration(milliseconds: 150),
                // focus ring (controller / keyboard navigation)
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  foregroundDecoration: ShapeDecoration(
                    shape: RoundedSuperellipseBorder(
                      borderRadius: BorderRadius.circular(20),
                      side: BorderSide(color: focused ? Colors.white.withValues(alpha: 0.9) : Colors.transparent, width: 2),
                    ),
                  ),
                  child: widget.child,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Capsule button. `prominent` = tinted with the accent colour.
class GlassButton extends StatelessWidget {
  const GlassButton({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.prominent = false,
    this.color = G.accent,
    this.expand = false,
    this.height = 52,
    this.busy = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool prominent;
  final Color color;
  final bool expand;
  final double height;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (busy)
          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
        else if (icon != null)
          Icon(icon, size: 20, color: prominent ? Colors.white : G.label),
        if (icon != null || busy) const SizedBox(width: 8),
        Flexible(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: G.headline.copyWith(color: prominent ? Colors.white : G.label, fontSize: 16),
          ),
        ),
      ],
    );
    return Pressable(
      onTap: busy ? null : onTap,
      child: SizedBox(
        height: height,
        child: GlassPanel(
          radius: height / 2,
          blur: 20,
          tint: prominent ? color : null,
          tintStrength: prominent ? 0.78 : 0,
          shadow: prominent,
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Center(widthFactor: expand ? null : 1, child: content),
        ),
      ),
    );
  }
}

class GlassIconButton extends StatelessWidget {
  const GlassIconButton({super.key, required this.icon, this.onTap, this.size = 44, this.tooltip, this.tint});
  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final String? tooltip;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final b = Pressable(
      onTap: onTap,
      scale: 0.88,
      child: SizedBox.square(
        dimension: size,
        child: GlassPanel(
          radius: size / 2,
          blur: 18,
          shadow: false,
          tint: tint,
          tintStrength: tint == null ? 0 : 0.7,
          child: Center(
            child: Icon(icon, size: size * 0.46, color: G.label),
          ),
        ),
      ),
    );
    return tooltip == null ? b : Tooltip(message: tooltip!, child: b);
  }
}

/// Small coloured status capsule with a glowing dot.
class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: ShapeDecoration(
      shape: const StadiumBorder(),
      color: Color.alphaBlend(color.withValues(alpha: 0.18), Colors.black.withValues(alpha: 0.55)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            boxShadow: [BoxShadow(color: color.withValues(alpha: 0.8), blurRadius: 8)],
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: G.caption.copyWith(color: color, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Grouped lists (Settings style)
// ---------------------------------------------------------------------------

class GlassSection extends StatelessWidget {
  const GlassSection({super.key, this.header, this.footer, required this.children});
  final String? header;
  final String? footer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      // a slider belongs to the row above it: no separator in between
      if (i > 0 && children[i] is! GlassSlider) {
        rows.add(
          const Padding(
            padding: EdgeInsets.only(left: 18),
            child: Divider(height: 0.5, thickness: 0.5, color: G.separator),
          ),
        );
      }
      rows.add(children[i]);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (header != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
              child: Text(header!, style: G.sectionHeader),
            ),
          GlassPanel(radius: 26, shadow: false, child: Column(children: rows)),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Text(
                footer!,
                style: G.caption.copyWith(color: G.tertiary, fontWeight: FontWeight.w400),
              ),
            ),
        ],
      ),
    );
  }
}

class GlassRow extends StatelessWidget {
  const GlassRow({super.key, this.icon, this.iconColor, required this.title, this.subtitle, this.trailing, this.onTap});
  final IconData? icon;
  final Color? iconColor;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
      child: Row(
        children: [
          if (icon != null) ...[
            Container(
              width: 30,
              height: 30,
              decoration: ShapeDecoration(
                shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(9)),
                color: iconColor ?? G.accent,
              ),
              child: Icon(icon, size: 18, color: Colors.white),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: G.body),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: G.caption.copyWith(fontWeight: FontWeight.w400)),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
          if (onTap != null && trailing == null) const Icon(Icons.chevron_right_rounded, color: G.tertiary),
        ],
      ),
    );
    return onTap == null ? row : Pressable(onTap: onTap, scale: 0.98, child: row);
  }
}

class GlassSwitch extends StatelessWidget {
  const GlassSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => CupertinoSwitch(value: value, onChanged: onChanged, activeTrackColor: G.green);
}

class GlassSlider extends StatelessWidget {
  const GlassSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
  });
  final double value;
  final ValueChanged<double> onChanged;
  final double min;
  final double max;
  final int? divisions;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
    child: SizedBox(
      width: double.infinity,
      child: CupertinoSlider(
        value: value.clamp(min, max),
        min: min,
        max: max,
        divisions: divisions,
        activeColor: G.accent,
        onChanged: onChanged,
      ),
    ),
  );
}

/// Segmented control with a sliding glass thumb.
class GlassSegmented<T> extends StatelessWidget {
  const GlassSegmented({
    super.key,
    required this.value,
    required this.values,
    required this.label,
    required this.onChanged,
  });
  final T value;
  final List<T> values;
  final String Function(T) label;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final index = math.max(0, values.indexOf(value));
    return Container(
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: ShapeDecoration(
        shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(12)),
        color: Colors.black.withValues(alpha: 0.28),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth / values.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeOutBack,
                left: w * index,
                top: 0,
                bottom: 0,
                width: w,
                child: const GlassPanel(radius: 10, blur: 0, shadow: false, frost: 1.8, child: SizedBox.expand()),
              ),
              Row(
                children: [
                  for (final v in values)
                    Expanded(
                      child: Pressable(
                        scale: 0.97,
                        onTap: () => onChanged(v),
                        child: Center(
                          child: Text(
                            label(v),
                            style: G.caption.copyWith(
                              fontSize: 13.5,
                              color: v == value ? G.label : G.secondary,
                              fontWeight: v == value ? FontWeight.w600 : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class GlassTextField extends StatelessWidget {
  const GlassTextField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.icon,
    this.keyboardType,
    this.validator,
    this.enabled = true,
    this.maxLength,
    this.big = false,
    this.helper,
    this.onChanged,
    this.obscure = false,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final IconData? icon;
  final TextInputType? keyboardType;
  final String? Function(String?)? validator;
  final bool enabled;
  final int? maxLength;
  final bool big;
  final String? helper;
  final ValueChanged<String>? onChanged;
  final bool obscure;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
    );
    return TextFormField(
      controller: controller,
      enabled: enabled,
      keyboardType: keyboardType,
      validator: validator,
      maxLength: maxLength,
      onChanged: onChanged,
      obscureText: obscure,
      autofocus: autofocus,
      cursorColor: G.accent,
      style: big
          ? G.title.copyWith(fontSize: 26, letterSpacing: 8, fontFeatures: const [FontFeature.tabularFigures()])
          : G.body,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: helper,
        counterText: '',
        labelStyle: G.callout,
        floatingLabelStyle: G.caption.copyWith(color: G.accent),
        hintStyle: G.body.copyWith(color: G.tertiary),
        helperStyle: G.caption.copyWith(color: G.tertiary, fontWeight: FontWeight.w400),
        errorStyle: G.caption.copyWith(color: G.red),
        prefixIcon: icon == null ? null : Icon(icon, color: G.secondary),
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.07),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
        border: border,
        enabledBorder: border,
        disabledBorder: border,
        focusedBorder: border.copyWith(borderSide: const BorderSide(color: G.accent, width: 1.5)),
        errorBorder: border.copyWith(borderSide: const BorderSide(color: G.red)),
        focusedErrorBorder: border.copyWith(borderSide: const BorderSide(color: G.red, width: 1.5)),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Page chrome
// ---------------------------------------------------------------------------

/// Page with a floating glass navigation bar and a large title, over the
/// aurora backdrop.
class GlassPage extends StatelessWidget {
  const GlassPage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const [],
    this.leading,
    this.showBack = true,
    this.maxWidth = 760,
    this.floating,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;
  final List<Widget> actions;
  /// Widget on the left of the floating top bar (takes the free width).
  final Widget? leading;
  final bool showBack;
  final double maxWidth;
  final Widget? floating;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final canPop = showBack && Navigator.of(context).canPop();
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          CustomScrollView(
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: top + 74)),
              if (!canPop && (title.isNotEmpty || subtitle != null))
              SliverToBoxAdapter(
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxWidth),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(22, 6, 22, 22),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(width: double.infinity),
                          Text(title, style: G.largeTitle),
                          if (subtitle != null) ...[const SizedBox(height: 6), Text(subtitle!, style: G.callout)],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxWidth),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                    ),
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 120)),
            ],
          ),
          // floating glass controls
          if (canPop)
            // pushed page: Asobi-like sheet header, centered title and a
            // "Terminé" pill on the right
            Positioned(
              top: top + 12,
              left: 16,
              right: 16,
              child: SizedBox(
                height: 52,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 120),
                      child: Text(
                        title,
                        style: G.title.copyWith(fontSize: 20),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: actions.expand((a) => [a, const SizedBox(width: 8)]).toList()..removeLastOrNull(),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: DonePill(onTap: () => Navigator.of(context).maybePop()),
                    ),
                  ],
                ),
              ),
            )
          else
          Positioned(
            top: top + 14,
            left: 16,
            right: 16,
            child: Row(
              children: [
                if (leading != null) ...[
                  Expanded(child: leading!),
                  const SizedBox(width: 12),
                ] else
                  const Spacer(),
                ...actions.expand((a) => [a, const SizedBox(width: 10)]).toList()..removeLastOrNull(),
              ],
            ),
          ),
          if (floating != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: MediaQuery.paddingOf(context).bottom + 24,
              child: Center(child: floating!),
            ),
        ],
      ),
    );
  }
}

/// "Terminé" pill closing a sheet (blue, like Asobi's).
class DonePill extends StatelessWidget {
  const DonePill({super.key, required this.onTap, this.label = 'Terminé'});
  final VoidCallback onTap;
  final String label;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    scale: 0.94,
    child: Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        shape: const StadiumBorder(side: BorderSide(color: Color(0x40FFFFFF))),
        color: const Color(0xFF4A63C9),
        shadows: const [BoxShadow(color: Color(0x40000000), blurRadius: 14, offset: Offset(0, 4))],
      ),
      child: Text(label, style: G.headline.copyWith(fontSize: 17, color: Colors.white, fontWeight: FontWeight.w700)),
    ),
  );
}

/// Opens [page] as a sheet sliding up over the current screen (settings,
/// journal, consoles), with rounded top corners like Asobi's.
Future<T?> pushSheet<T>(BuildContext context, Widget page) {
  return Navigator.of(context).push<T>(
    PageRouteBuilder<T>(
      opaque: false,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      barrierDismissible: true,
      barrierLabel: 'sheet',
      transitionDuration: const Duration(milliseconds: 380),
      reverseTransitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (ctx, _, _) {
        final top = MediaQuery.paddingOf(ctx).top;
        return Padding(
          padding: EdgeInsets.only(top: top + 10),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(36)),
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xFF2B2D36), G.surface],
                      stops: [0, 0.3],
                    ),
                    border: Border(top: BorderSide(color: Color(0x30FFFFFF))),
                  ),
                  child: MediaQuery.removePadding(context: ctx, removeTop: true, child: page),
                ),
              ),
            ),
          ),
        );
      },
      transitionsBuilder: (_, anim, _, child) => SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero)
            .animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic)),
        child: child,
      ),
    ),
  );
}

extension<T> on List<T> {
  void removeLastOrNull() {
    if (isNotEmpty) removeLast();
  }
}

/// Glass alert dialog.
Future<T?> showGlassDialog<T>({
  required BuildContext context,
  required String title,
  Widget? content,
  required List<Widget> Function(BuildContext ctx) actions,
  bool dismissible = true,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: dismissible,
    barrierLabel: title,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    transitionDuration: const Duration(milliseconds: 320),
    transitionBuilder: (ctx, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutBack, reverseCurve: Curves.easeIn);
      return FadeTransition(
        opacity: anim,
        child: ScaleTransition(scale: Tween(begin: 0.9, end: 1.0).animate(curved), child: child),
      );
    },
    pageBuilder: (ctx, _, _) => Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Material(
            type: MaterialType.transparency,
            child: GlassPanel(
              radius: 34,
              blur: 40,
              overlay: true,
              padding: const EdgeInsets.fromLTRB(24, 26, 24, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(title, style: G.title.copyWith(fontSize: 20), textAlign: TextAlign.center),
                  if (content != null) ...[const SizedBox(height: 14), content],
                  const SizedBox(height: 22),
                  Row(
                    children: actions(ctx).expand((w) => [Expanded(child: w), const SizedBox(width: 10)]).toList()
                      ..removeLast(),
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

/// Glass bottom sheet with actions (stream menu, etc.).
Future<T?> showGlassSheet<T>({required BuildContext context, required Widget Function(BuildContext) builder}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'menu',
    barrierColor: Colors.black.withValues(alpha: 0.3),
    transitionDuration: const Duration(milliseconds: 380),
    transitionBuilder: (ctx, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
      return SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(curved),
        child: child,
      );
    },
    pageBuilder: (ctx, _, _) => Align(
      alignment: Alignment.bottomCenter,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 520, maxHeight: MediaQuery.sizeOf(ctx).height * 0.9),
            child: Material(
              type: MaterialType.transparency,
              child: GlassPanel(
                radius: 36,
                blur: 40,
                overlay: true,
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: SingleChildScrollView(child: builder(ctx)),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void showGlassToast(BuildContext context, String message, {IconData icon = Icons.check_circle_rounded}) {
  final overlay = Overlay.of(context);
  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (ctx) => _Toast(message: message, icon: icon, onDone: () => entry.remove()),
  );
  overlay.insert(entry);
}

class _Toast extends StatefulWidget {
  const _Toast({required this.message, required this.icon, required this.onDone});
  final String message;
  final IconData icon;
  final VoidCallback onDone;

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 420))
    ..forward();

  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 2600), () async {
      if (!mounted) return;
      await _c.reverse();
      widget.onDone();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final anim = CurvedAnimation(parent: _c, curve: Curves.easeOutBack, reverseCurve: Curves.easeIn);
    return Positioned(
      top: MediaQuery.paddingOf(context).top + 16,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Center(
          child: FadeTransition(
            opacity: _c,
            child: SlideTransition(
              position: Tween(begin: const Offset(0, -0.8), end: Offset.zero).animate(anim),
              child: GlassPanel(
                radius: 26,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(widget.icon, color: G.green, size: 20),
                    const SizedBox(width: 10),
                    Text(widget.message, style: G.body.copyWith(fontSize: 15)),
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
// PlayStation face-button symbols, drawn as vectors (fonts rarely have them)
// ---------------------------------------------------------------------------

enum PsSymbol { cross, circle, square, triangle }

class PsSymbolIcon extends StatelessWidget {
  const PsSymbolIcon(this.symbol, {super.key, this.size = 18, this.color = G.label, this.stroke});
  final PsSymbol symbol;
  final double size;
  final Color color;
  final double? stroke;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _PsSymbolPainter(symbol, color, stroke ?? size * 0.12));
}

class _PsSymbolPainter extends CustomPainter {
  _PsSymbolPainter(this.symbol, this.color, this.stroke);
  final PsSymbol symbol;
  final Color color;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final r = Rect.fromLTWH(0, 0, size.width, size.height).deflate(stroke / 2 + size.width * 0.06);
    switch (symbol) {
      case PsSymbol.cross:
        canvas
          ..drawLine(r.topLeft, r.bottomRight, p)
          ..drawLine(r.topRight, r.bottomLeft, p);
      case PsSymbol.circle:
        canvas.drawCircle(r.center, r.width / 2, p);
      case PsSymbol.square:
        canvas.drawRRect(RRect.fromRectAndRadius(r.deflate(r.width * 0.04), Radius.circular(stroke * 0.4)), p);
      case PsSymbol.triangle:
        final h = r.width * math.sqrt(3) / 2;
        final top = r.top + (r.height - h) / 2;
        canvas.drawPath(
          Path()
            ..moveTo(r.center.dx, top)
            ..lineTo(r.right, top + h)
            ..lineTo(r.left, top + h)
            ..close(),
          p,
        );
    }
  }

  @override
  bool shouldRepaint(_PsSymbolPainter old) => old.symbol != symbol || old.color != color || old.stroke != stroke;
}
