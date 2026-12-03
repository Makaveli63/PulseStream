// SPDX-License-Identifier: AGPL-3.0-only
//
// Adding consoles (moved out of the home screen, which only shows the
// paired console): consoles of the PSN account, consoles found on the
// network, manual pairing.

import 'package:material_ui/material_ui.dart';

import '../services/app_state.dart';
import '../ui/glass.dart';
import '../widgets/psn_account_card.dart';
import 'register_screen.dart';
import 'stream_screen.dart';

class ConsolesScreen extends StatefulWidget {
  const ConsolesScreen({super.key});

  @override
  State<ConsolesScreen> createState() => _ConsolesScreenState();
}

class _ConsolesScreenState extends State<ConsolesScreen> {
  final state = AppState.instance;

  @override
  void initState() {
    super.initState();
    state.startDiscovery();
    state.refreshPsnDevices();
  }

  void _push(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final unpaired = state.unpairedHosts;
        return GlassPage(
          title: 'Consoles',
          subtitle: 'Ajouter une PS5 ou une PS4',
          floating: GlassButton(
            label: 'Appairer avec un code',
            icon: Icons.add_rounded,
            prominent: true,
            height: 56,
            onTap: () => _push(const RegisterScreen()),
          ),
          children: [
            if (!state.psnSignedIn) ...[
              PsnAccountCard(onChanged: state.refreshPsnDevices),
              const SizedBox(height: 26),
            ] else
              GlassSection(
                header: 'Sur votre compte PlayStation',
                footer:
                    state.psnDevicesError ??
                    'Jouez depuis n\'importe où, sans code ni configuration : la console est appairée automatiquement.',
                children: [
                  if (state.psnDevicesLoading && state.psnDevices.isEmpty)
                    const GlassRow(
                      icon: Icons.cloud_sync_rounded,
                      iconColor: G.grey,
                      title: 'Récupération de vos consoles…',
                      trailing: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: G.secondary),
                      ),
                    )
                  else if (state.psnDevicesError != null && state.psnDevices.isEmpty)
                    GlassRow(
                      icon: Icons.cloud_off_rounded,
                      iconColor: G.orange,
                      title: 'Consoles du compte introuvables',
                      trailing: GlassButton(
                        label: 'Réessayer',
                        icon: Icons.refresh_rounded,
                        height: 40,
                        onTap: state.refreshPsnDevices,
                      ),
                    )
                  else if (state.unpairedPsnDevices.isEmpty)
                    const GlassRow(
                      icon: Icons.check_circle_rounded,
                      iconColor: G.green,
                      title: 'Toutes vos consoles sont déjà ajoutées',
                    ),
                  for (final d in state.unpairedPsnDevices)
                    GlassRow(
                      icon: Icons.public_rounded,
                      iconColor: d.ps5 ? G.accent : const Color(0xFF5E5CE6),
                      title: d.name,
                      subtitle: d.remotePlayEnabled
                          ? '${d.ps5 ? 'PS5' : 'PS4'} · via Internet'
                          : '${d.ps5 ? 'PS5' : 'PS4'} · Lecture à distance désactivée sur la console',
                      trailing: GlassButton(
                        label: 'Jouer',
                        icon: Icons.play_arrow_rounded,
                        prominent: true,
                        height: 40,
                        onTap: d.remotePlayEnabled ? () => _push(StreamScreen(psnDevice: d)) : null,
                      ),
                    ),
                ],
              ),
            GlassSection(
              header: 'Sur votre réseau',
              footer: unpaired.isEmpty
                  ? 'Recherche des consoles allumées ou en mode repos…'
                  : 'Touchez une console pour l\'appairer avec cet appareil.',
              children: [
                if (unpaired.isEmpty)
                  const GlassRow(
                    icon: Icons.wifi_find_rounded,
                    iconColor: G.grey,
                    title: 'Aucune nouvelle console détectée',
                  )
                else
                  for (final h in unpaired)
                    GlassRow(
                      icon: Icons.sports_esports_rounded,
                      iconColor: h.ps5 ? G.accent : const Color(0xFF5E5CE6),
                      title: h.name,
                      subtitle: '${h.ps5 ? 'PS5' : 'PS4'} • ${h.address}',
                      trailing: StatusPill(
                        label: h.isReady ? 'Allumée' : 'En veille',
                        color: h.isReady ? G.green : G.orange,
                      ),
                      onTap: () => _push(RegisterScreen(host: h)),
                    ),
              ],
            ),
          ],
        );
      },
    );
  }
}
