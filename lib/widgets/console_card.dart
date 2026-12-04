// SPDX-License-Identifier: AGPL-3.0-only
import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

import '../models/console.dart';
import '../services/app_state.dart';
import '../ui/glass.dart';
import 'game_backdrop.dart';
import 'stream_settings_sheet.dart';

class ConsoleCard extends StatelessWidget {
  const ConsoleCard({
    super.key,
    required this.console,
    required this.discovered,
    required this.onPlay,
    required this.onWake,
    required this.onEdit,
  });

  final RegisteredConsole console;
  final DiscoveredHost? discovered;
  final VoidCallback onPlay;
  final VoidCallback onWake;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final d = discovered;
    final (label, color) = switch (d?.state) {
      'ready' => ('Allumée', G.green),
      'standby' => ('En veille', G.orange),
      _ when console.duidHex != null && AppState.instance.psnSignedIn => ('Via Internet', G.accent),
      _ => (console.manualHost ? 'À distance' : 'Hors ligne', G.grey),
    };
    final running = d?.runningAppName;
    final app = (running != null && running.isNotEmpty) ? running : null;
    // game seen on this console, else the last game played on the PSN account
    final own = console.lastGame;
    final last = own?.bestImage != null ? own : (AppState.instance.accountLastGame ?? own);
    final art = last?.bestImage;
    final minutes = AppState.instance.playMinutesFor(last);
    final hours = minutes == null || minutes <= 0
        ? null
        : (minutes >= 60 ? '${minutes ~/ 60} h de jeu' : '$minutes min de jeu');
    final gameLine = app ??
        (last != null && last.name.isNotEmpty ? '${last.name}${hours != null ? ' · $hours' : ''}' : null);
    final standby = d?.isStandby ?? false;
    final ip = console.host.isEmpty ? 'Via PlayStation Network' : console.host;

    return ClipRSuperellipse(
      borderRadius: BorderRadius.circular(38),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF3360DF), G.cardBlue, Color(0xFF1C2A8C)],
            stops: [0, 0.55, 1],
          ),
        ),
        child: Stack(
          children: [
            // soft light waves across the card
            const Positioned.fill(child: CustomPaint(painter: _CardWaves())),
            // last game's key art, fading into the blue
            if (art != null)
              Positioned.fill(
                child: ShaderMask(
                  shaderCallback: (r) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.white, Colors.white, Colors.transparent],
                    stops: [0, 0.45, 0.85],
                  ).createShader(r),
                  blendMode: BlendMode.dstIn,
                  child: GameImage(url: art, opacity: 0.85, alignment: Alignment.topCenter),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      if (last?.logoUrl != null)
                        Flexible(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 44, maxWidth: 200),
                            child: Image(
                              image: gameImageProvider(last!.logoUrl!),
                              fit: BoxFit.contain,
                              alignment: Alignment.centerLeft,
                              errorBuilder: (_, _, _) => const SizedBox.shrink(),
                            ),
                          ),
                        )
                      else
                        const Spacer(),
                      if (last?.logoUrl != null) const Spacer(),
                      _RoundButton(
                        icon: Icons.tune_rounded,
                        tooltip: 'Réglages du flux',
                        onTap: () => showStreamSettingsSheet(context, consoleName: console.nickname),
                      ),
                      const SizedBox(width: 12),
                      _RoundButton(icon: Icons.settings_rounded, tooltip: 'Modifier la console', onTap: onEdit),
                    ],
                  ),
                  const Spacer(),
                  if (gameLine != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 0, 6, 10),
                      child: Text(
                        app != null ? 'En cours · $app' : 'Dernier jeu · $gameLine',
                        style: G.callout.copyWith(color: Colors.white.withValues(alpha: 0.85), fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  // frosted inner panel: console, state, address, action
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
                    decoration: ShapeDecoration(
                      shape: RoundedSuperellipseBorder(
                        borderRadius: BorderRadius.circular(30),
                        side: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
                      ),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Colors.white.withValues(alpha: 0.20), Colors.white.withValues(alpha: 0.10)],
                      ),
                    ),
                    child: Row(
                      children: [
                        _ConsoleGlyph(ps5: console.ps5),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                console.nickname,
                                style: G.headline.copyWith(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  Container(
                                    width: 9,
                                    height: 9,
                                    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(label,
                                        style: G.callout.copyWith(color: Colors.white.withValues(alpha: 0.9)),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(ip,
                                  style: G.callout.copyWith(color: Colors.white.withValues(alpha: 0.8)),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        _PillButton(
                          icon: standby ? Icons.power_settings_new_rounded : Icons.play_arrow_rounded,
                          label: standby ? 'Réveiller' : 'Jouer',
                          onTap: standby ? onWake : onPlay,
                          onLongPress: standby ? onPlay : null,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Dark navy round button in the card's corner.
class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.onTap, this.tooltip});
  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip ?? '',
    child: Pressable(
      onTap: onTap,
      scale: 0.9,
      child: Container(
        width: 50,
        height: 50,
        decoration: const BoxDecoration(
          color: Color(0xFF1F2C6B),
          shape: BoxShape.circle,
          boxShadow: [BoxShadow(color: Color(0x40000000), blurRadius: 10, offset: Offset(0, 3))],
        ),
        child: Icon(icon, color: Colors.white, size: 26),
      ),
    ),
  );
}

/// White pill (Jouer / Réveiller).
class _PillButton extends StatelessWidget {
  const _PillButton({required this.icon, required this.label, required this.onTap, this.onLongPress});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onLongPress: onLongPress,
    child: Pressable(
      onTap: onTap,
      scale: 0.94,
      child: Container(
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: const ShapeDecoration(
          shape: StadiumBorder(),
          color: Colors.white,
          shadows: [BoxShadow(color: Color(0x33000000), blurRadius: 12, offset: Offset(0, 4))],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.black, size: 24),
            const SizedBox(width: 8),
            Text(label, style: G.headline.copyWith(color: Colors.black, fontSize: 18, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    ),
  );
}

/// Simple console + controller glyph (drawn, no brand artwork).
class _ConsoleGlyph extends StatelessWidget {
  const _ConsoleGlyph({required this.ps5});
  final bool ps5;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 52,
    height: 56,
    child: Stack(
      children: [
        Positioned(
          left: 4,
          top: 0,
          child: Container(
            width: ps5 ? 18 : 30,
            height: ps5 ? 50 : 34,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(ps5 ? 6 : 4),
              boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 6, offset: Offset(2, 2))],
            ),
          ),
        ),
        const Positioned(
          right: 0,
          bottom: 0,
          child: Icon(Icons.sports_esports_rounded, color: Colors.white, size: 30),
        ),
      ],
    ),
  );
}

/// Wide translucent waves over the blue card.
class _CardWaves extends CustomPainter {
  const _CardWaves();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    void wave(double y, double amp, double alpha, double shift) {
      final p = Path()..moveTo(0, h * y);
      p.cubicTo(w * 0.35, h * (y + amp + shift), w * 0.65, h * (y - amp), w, h * (y - amp * 0.4));
      p.lineTo(w, h);
      p.lineTo(0, h);
      p.close();
      canvas.drawPath(p, Paint()..color = Colors.white.withValues(alpha: alpha));
    }

    wave(0.22, 0.12, 0.06, 0.02);
    wave(0.48, 0.10, 0.05, -0.04);
    wave(0.72, 0.08, 0.04, 0.03);
  }

  @override
  bool shouldRepaint(_CardWaves old) => false;
}
