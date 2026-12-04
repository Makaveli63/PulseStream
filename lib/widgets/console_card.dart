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
    final glow = console.ps5 ? G.accent : const Color(0xFF5E5CE6);

    return GlassPanel(
      radius: 34,
      tint: glow,
      tintStrength: 0.12,
      child: Stack(
        children: [
          if (art != null) ...[
            Positioned.fill(
              child: GameImage(url: art, opacity: 0.9, alignment: Alignment.topCenter),
            ),
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x66000000), Color(0x55000000), Color(0xE6000000)],
                    stops: [0, 0.45, 1],
                  ),
                ),
              ),
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 18, 18, 18),
            child: Stack(
              children: [
                // big translucent model glyph
                if (art == null)
                  Positioned(
                    right: -6,
                    top: 26,
                    child: Text(
                      console.ps5 ? 'PS5' : 'PS4',
                      style: G.largeTitle.copyWith(
                        fontSize: 76,
                        fontWeight: FontWeight.w800,
                        color: Colors.white.withValues(alpha: 0.06),
                        letterSpacing: -3,
                      ),
                    ),
                  ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        StatusPill(label: label, color: color),
                        const Spacer(),
                        GlassIconButton(
                          icon: Icons.tune_rounded,
                          size: 36,
                          tooltip: 'Réglages du flux',
                          onTap: () => showStreamSettingsSheet(context, consoleName: console.nickname),
                        ),
                        const SizedBox(width: 8),
                        GlassIconButton(icon: Icons.more_horiz_rounded, size: 36, tooltip: 'Modifier', onTap: onEdit),
                      ],
                    ),
                    const Spacer(),
                    // Game logo over the key art, like the PS5 home screen
                    if (last?.logoUrl != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 40, maxWidth: 220),
                          child: Image(
                            image: gameImageProvider(last!.logoUrl!),
                            fit: BoxFit.contain,
                            alignment: Alignment.centerLeft,
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    Text(
                      console.nickname,
                      style: G.title.copyWith(fontSize: 24),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Icon(
                          app != null
                              ? Icons.play_circle_fill_rounded
                              : (gameLine != null ? Icons.history_rounded : Icons.lan_rounded),
                          size: 15,
                          color: G.secondary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            app != null
                                ? 'En cours · $app'
                                : (gameLine != null
                                      ? 'Dernier jeu · $gameLine'
                                      : (console.host.isEmpty ? 'Via PlayStation Network' : console.host)),
                            style: G.callout,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: GlassButton(
                            label: 'Jouer',
                            icon: Icons.play_arrow_rounded,
                            prominent: true,
                            expand: true,
                            onTap: onPlay,
                          ),
                        ),
                        if ((d == null && console.host.isNotEmpty) || (d?.isStandby ?? false)) ...[
                          const SizedBox(width: 10),
                          GlassIconButton(
                            icon: Icons.power_settings_new_rounded,
                            size: 52,
                            tooltip: 'Réveiller',
                            onTap: onWake,
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
