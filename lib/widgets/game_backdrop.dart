// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../services/app_state.dart';
import '../ui/glass.dart';

/// Network image provider; `file://` URLs (design previews) load from disk.
ImageProvider gameImageProvider(String url) =>
    url.startsWith('file://') ? FileImage(File(Uri.parse(url).toFilePath())) : NetworkImage(url);

/// Network image that fades in, and simply shows nothing on error.
class GameImage extends StatelessWidget {
  const GameImage({super.key, required this.url, this.blur = 0, this.opacity = 1, this.alignment = Alignment.center});

  final String url;
  final double blur;
  final double opacity;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    // Performance mode: decode a tiny version and let the GPU upscale it,
    // which looks like a heavy blur but costs nothing per frame.
    final cheapBlur = blur > 0 && G.lite;
    Widget img = Image(
      image: ResizeImage.resizeIfNeeded(cheapBlur ? 40 : null, null, gameImageProvider(url)),
      fit: BoxFit.cover,
      alignment: alignment,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      frameBuilder: (context, child, frame, sync) => AnimatedOpacity(
        opacity: (sync || frame != null) ? opacity : 0,
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeOut,
        child: child,
      ),
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
    if (blur > 0 && !cheapBlur) {
      img = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: img,
      );
    }
    return img;
  }
}

/// Full-screen blurred artwork of the most recent game, behind the glass
/// (like a console's home screen). Animated style: the artwork drifts and
/// breathes slowly; classic style: no artwork.
class HeroBackdrop extends StatelessWidget {
  const HeroBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppState.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([state, G.background, G.backgroundPaused]),
      builder: (context, _) {
        // During a game the video covers it: a full-window blur redrawn on
        // every video frame halved the frame rate on modest PC graphics.
        if (G.backgroundPaused.value) return const SizedBox.expand();
        final url = G.background.value == 2 ? null : state.heroGame?.bestImage;
        return IgnorePointer(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 900),
            child: url == null
                ? const SizedBox.expand(key: ValueKey('none'))
                : Stack(
                    key: ValueKey(url),
                    fit: StackFit.expand,
                    children: [
                      _Drift(child: GameImage(url: url, blur: 36, opacity: 0.55)),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0x66000000), Color(0x22000000), Color(0xCC000000)],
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

/// Slow "Ken Burns" movement of the artwork (animated style only, paused
/// during a game).
class _Drift extends StatefulWidget {
  const _Drift({required this.child});
  final Widget child;

  @override
  State<_Drift> createState() => _DriftState();
}

class _DriftState extends State<_Drift> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 28));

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
      _c.repeat(reverse: true);
    } else if (!run && _c.isAnimating) {
      _c.stop();
    }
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
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (context, child) {
          final t = Curves.easeInOutSine.transform(_c.value);
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..translateByDouble(-30 + 60 * t, -14 + 28 * t, 0, 1)
              ..scaleByDouble(1.15 + 0.08 * t, 1.15 + 0.08 * t, 1, 1),
            child: child,
          );
        },
      ),
    );
  }
}
