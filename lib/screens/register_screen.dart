// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

import '../models/console.dart';
import '../services/app_state.dart';
import '../ui/glass.dart';
import '../util/bytes.dart';
import '../widgets/psn_account_card.dart';

enum ConsoleKind {
  ps5('PS5', 'PS5', 1000100),
  ps4v8('PS4 · système 8.0 et plus', 'PS4 ≥ 8', 1000),
  ps4v7('PS4 · système 7.x', 'PS4 7', 900),
  ps4old('PS4 · système antérieur à 7.0', 'PS4 < 7', 800);

  const ConsoleKind(this.label, this.short, this.target);
  final String label;
  final String short;
  final int target;
  bool get usesOnlineId => this == ConsoleKind.ps4old;
}

/// Pairing ("registration") with a console with the 8-digit PIN.
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key, this.host});

  final DiscoveredHost? host;

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final state = AppState.instance;
  final _form = GlobalKey<FormState>();
  late final TextEditingController _host;
  late final TextEditingController _account;
  final _onlineId = TextEditingController();
  final _pin = TextEditingController();
  ConsoleKind _kind = ConsoleKind.ps5;
  bool _broadcast = false;
  bool _remote = false;
  bool _busy = false;
  String? _error;
  StreamSubscription<RegistResult>? _sub;

  @override
  void initState() {
    super.initState();
    final h = widget.host;
    _host = TextEditingController(text: h?.address ?? '');
    _account = TextEditingController(text: state.settings.psnAccountId);
    if (h != null) _kind = h.ps5 ? ConsoleKind.ps5 : _ps4KindFromVersion(h.systemVersion);
  }

  ConsoleKind _ps4KindFromVersion(String v) {
    final major = int.tryParse(v.length >= 2 ? v.substring(0, 2) : '') ?? 99;
    if (major >= 8) return ConsoleKind.ps4v8;
    if (major == 7) return ConsoleKind.ps4v7;
    return ConsoleKind.ps4old;
  }

  @override
  void dispose() {
    _sub?.cancel();
    if (_busy) state.core.cancelRegistration();
    _host.dispose();
    _account.dispose();
    _onlineId.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final accountId = _kind.usesOnlineId ? null : parsePsnAccountId(_account.text);
    if (accountId != null && state.settings.psnAccountId.isEmpty) {
      state.settings.psnAccountId = _account.text.trim();
      await state.saveSettings();
    }

    _sub?.cancel();
    _sub = state.core.registResults.listen(_onResult);
    try {
      state.core.startRegistration(
        host: _broadcast ? '255.255.255.255' : _host.text.trim(),
        target: _kind.target,
        pin: int.parse(_pin.text.trim()),
        psnAccountId: accountId,
        psnOnlineId: _kind.usesOnlineId ? _onlineId.text.trim() : null,
        broadcast: _broadcast,
      );
    } catch (e) {
      setState(() {
        _busy = false;
        _error = 'Impossible de démarrer l\'appairage : $e';
      });
    }
  }

  Future<void> _onResult(RegistResult r) async {
    _sub?.cancel();
    if (!mounted) return;
    if (!r.ok) {
      setState(() {
        _busy = false;
        _error = r.canceled
            ? 'Appairage annulé.'
            : 'Échec de l\'appairage. Vérifiez le code (valable 5 minutes), '
                  'votre ID de compte PSN et que la console est allumée.';
      });
      return;
    }
    final console = RegisteredConsole(
      mac: r.mac,
      nickname: r.nickname.isNotEmpty ? r.nickname : (r.ps5 ? 'PS5' : 'PS4'),
      host: _broadcast ? (widget.host?.address ?? '') : _host.text.trim(),
      ps5: r.ps5,
      target: r.target,
      registKeyHex: r.registKeyHex,
      morningHex: r.morningHex,
      manualHost: _remote,
    );
    await state.addConsole(console);
    if (!mounted) return;
    showGlassToast(context, '${console.nickname} est appairée');
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final where = _kind == ConsoleKind.ps5
        ? 'Paramètres › Système › Lecture à distance › Associer un appareil'
        : 'Paramètres › Paramètres de connexion de la Lecture à distance › Ajouter un appareil';
    return Form(
      key: _form,
      child: GlassPage(
        title: 'Appairer',
        subtitle: widget.host != null ? widget.host!.name : 'Associez une console à cet appareil',
        maxWidth: 640,
        children: [
          // ---- step guide
          GlassPanel(
            padding: const EdgeInsets.all(20),
            tint: G.accent,
            tintStrength: 0.14,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Step(n: 1, text: 'Sur la console, activez la Lecture à distance.'),
                const SizedBox(height: 12),
                _Step(n: 2, text: 'Ouvrez $where.'),
                const SizedBox(height: 12),
                const _Step(n: 3, text: 'Saisissez ci-dessous le code à 8 chiffres affiché.'),
              ],
            ),
          ),
          const SizedBox(height: 26),

          GlassSection(
            header: 'Console',
            children: [
              Padding(
                padding: const EdgeInsets.all(14),
                child: GlassSegmented<ConsoleKind>(
                  value: _kind,
                  values: ConsoleKind.values,
                  label: (k) => k.short,
                  onChanged: (k) {
                    if (!_busy) setState(() => _kind = k);
                  },
                ),
              ),
              GlassRow(
                icon: Icons.cell_tower_rounded,
                iconColor: const Color(0xFF5E5CE6),
                title: 'Rechercher par diffusion',
                subtitle: 'Si vous ne connaissez pas son adresse IP',
                trailing: GlassSwitch(
                  value: _broadcast,
                  onChanged: _busy ? null : (v) => setState(() => _broadcast = v),
                ),
              ),
              GlassRow(
                icon: Icons.public_rounded,
                iconColor: G.orange,
                title: 'Console sur un autre réseau',
                subtitle: 'VPN, IP publique avec redirection de ports',
                trailing: GlassSwitch(value: _remote, onChanged: _busy ? null : (v) => setState(() => _remote = v)),
              ),
            ],
          ),

          if (!_broadcast) ...[
            GlassTextField(
              controller: _host,
              enabled: !_busy,
              label: 'Adresse IP de la console',
              hint: '192.168.1.42',
              icon: Icons.lan_rounded,
              validator: (v) => !_broadcast && (v == null || v.trim().isEmpty) ? 'Adresse requise' : null,
            ),
            const SizedBox(height: 14),
          ],
          if (!_kind.usesOnlineId && !state.psnSignedIn) ...[
            PsnAccountCard(onChanged: () => setState(() => _account.text = state.settings.psnAccountId)),
            const SizedBox(height: 14),
          ],
          if (_kind.usesOnlineId)
            GlassTextField(
              controller: _onlineId,
              enabled: !_busy,
              label: 'Identifiant en ligne PSN',
              icon: Icons.person_rounded,
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Identifiant requis' : null,
            )
          else
            GlassTextField(
              controller: _account,
              enabled: !_busy,
              label: 'ID de compte PSN',
              hint: 'AbCdEfGhIjk= ou numérique',
              icon: Icons.badge_rounded,
              helper: 'Ce n\'est pas votre pseudo : voir « Obtenir son ID de compte PSN » dans le README',
              validator: (v) =>
                  parsePsnAccountId(v ?? '') == null ? 'ID invalide (8 octets en Base64, ou nombre décimal)' : null,
            ),
          const SizedBox(height: 14),
          GlassTextField(
            controller: _pin,
            enabled: !_busy,
            keyboardType: TextInputType.number,
            maxLength: 8,
            big: true,
            label: 'Code affiché sur la console',
            hint: '00000000',
            icon: Icons.pin_rounded,
            validator: (v) => RegExp(r'^\d{8}$').hasMatch(v?.trim() ?? '') ? null : 'Le code contient 8 chiffres',
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            child: _error == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: GlassPanel(
                      tint: G.red,
                      tintStrength: 0.2,
                      shadow: false,
                      radius: 20,
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          const Icon(Icons.error_rounded, color: G.red),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(_error!, style: G.callout.copyWith(color: G.label)),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: 26),
          GlassButton(
            label: _busy ? 'Appairage en cours…' : 'Appairer',
            icon: Icons.link_rounded,
            prominent: true,
            expand: true,
            busy: _busy,
            height: 56,
            onTap: _submit,
          ),
          if (_busy) ...[
            const SizedBox(height: 12),
            GlassButton(
              label: 'Annuler',
              expand: true,
              onTap: () {
                state.core.cancelRegistration();
                setState(() => _busy = false);
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.n, required this.text});
  final int n;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: 26,
        height: 26,
        alignment: Alignment.center,
        decoration: const BoxDecoration(color: G.accent, shape: BoxShape.circle),
        child: Text(
          '$n',
          style: G.caption.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(text, style: G.body.copyWith(fontSize: 15, height: 1.35)),
        ),
      ),
    ],
  );
}
