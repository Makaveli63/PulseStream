// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../screens/psn_login_screen.dart';
import '../services/app_state.dart';
import '../ui/glass.dart';

/// Shows the signed-in PSN account, or a "Se connecter" call to action.
class PsnAccountCard extends StatelessWidget {
  const PsnAccountCard({super.key, this.onChanged});

  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final state = AppState.instance;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final signedIn = state.psnSignedIn;
        final name = state.settings.psnOnlineId;
        if (!signedIn) {
          return GlassPanel(
            padding: const EdgeInsets.all(20),
            tint: G.accent,
            tintStrength: 0.14,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const _Avatar(),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('PlayStation Network', style: G.headline),
                          const SizedBox(height: 2),
                          Text('Vos consoles, l\'appairage automatique et le jeu hors de chez vous.', style: G.caption),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                GlassButton(
                  label: 'Se connecter',
                  icon: Icons.login_rounded,
                  prominent: true,
                  expand: true,
                  onTap: () async {
                    if (await PsnLoginScreen.open(context)) onChanged?.call();
                  },
                ),
              ],
            ),
          );
        }
        // desktop sign-in has no WebView: the game list needs one more step
        final needGames = state.psnAppTokens == null && !(Platform.isAndroid || Platform.isIOS || Platform.isMacOS);
        return GlassPanel(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
            children: [
              _Avatar(letter: (name != null && name.isNotEmpty) ? name[0].toUpperCase() : null),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name ?? 'Compte PlayStation', style: G.headline),
                    const SizedBox(height: 3),
                    const StatusPill(label: 'Connecté', color: G.green),
                  ],
                ),
              ),
              GlassButton(
                label: 'Déconnexion',
                height: 40,
                onTap: () async {
                  await state.psnSignOut();
                  onChanged?.call();
                },
              ),
            ],
              ),
              if (needGames) ...[
                const SizedBox(height: 14),
                Text(
                  'Vos jeux et leurs images ne sont pas encore liés sur cet ordinateur.',
                  style: G.caption.copyWith(color: G.secondary, fontWeight: FontWeight.w400),
                ),
                const SizedBox(height: 10),
                GlassButton(
                  label: 'Afficher mes jeux',
                  icon: Icons.sports_esports_rounded,
                  prominent: true,
                  expand: true,
                  onTap: () async {
                    if (await PsnLoginScreen.open(context, gamesOnly: true)) onChanged?.call();
                  },
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({this.letter});
  final String? letter;

  @override
  Widget build(BuildContext context) => Container(
    width: 48,
    height: 48,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: const LinearGradient(colors: [Color(0xFF3A8DFF), Color(0xFF6E3BFF)]),
      boxShadow: [BoxShadow(color: G.accent.withValues(alpha: 0.45), blurRadius: 16)],
    ),
    child: letter != null
        ? Text(letter!, style: G.title.copyWith(fontSize: 20, color: Colors.white))
        : const Icon(Icons.person_rounded, color: Colors.white),
  );
}
