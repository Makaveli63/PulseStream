// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

import '../app.dart';
import '../models/console.dart';
import '../services/app_state.dart';
import '../util/bytes.dart';

enum ConsoleKind {
  ps5('PS5', 1000100),
  ps4v8('PS4 (système 8.0 ou plus)', 1000),
  ps4v7('PS4 (système 7.x)', 900),
  ps4old('PS4 (système < 7.0)', 800);

  const ConsoleKind(this.label, this.target);
  final String label;
  final int target;
  bool get usesOnlineId => this == ConsoleKind.ps4old;
}

/// Pairing ("registration") with a console, like the PIN flow of the
/// official app / PXPlay / chiaki.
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
            : 'Échec de l\'appairage. Vérifiez le code PIN (il expire après 5 minutes), '
                'l\'ID de compte PSN et que la console est allumée.';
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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${console.nickname} appairée avec succès'), behavior: SnackBarBehavior.floating),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final steps = _kind == ConsoleKind.ps5
        ? 'Sur la PS5 : Paramètres → Système → Lecture à distance → Associer un appareil.'
        : 'Sur la PS4 : Paramètres → Paramètres de connexion de la Lecture à distance → Ajouter un appareil.';
    return Scaffold(
      appBar: AppBar(title: const Text('Appairer une console')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Icon(Icons.info_outline_rounded, color: PBColors.primary),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Activez d\'abord la Lecture à distance sur la console. $steps '
                          'Un code à 8 chiffres s\'affiche : saisissez-le ci-dessous.',
                          style: const TextStyle(height: 1.4),
                        ),
                      ),
                    ]),
                  ),
                ),
                const SizedBox(height: 20),
                DropdownButtonFormField<ConsoleKind>(
                  initialValue: _kind,
                  decoration: const InputDecoration(labelText: 'Console'),
                  items: [for (final k in ConsoleKind.values) DropdownMenuItem(value: k, child: Text(k.label))],
                  onChanged: _busy ? null : (k) => setState(() => _kind = k!),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _host,
                  enabled: !_busy && !_broadcast,
                  decoration: const InputDecoration(
                    labelText: 'Adresse IP de la console',
                    hintText: '192.168.1.42',
                    prefixIcon: Icon(Icons.lan_rounded),
                  ),
                  validator: (v) => !_broadcast && (v == null || v.trim().isEmpty) ? 'Adresse requise' : null,
                ),
                SwitchListTile(
                  value: _broadcast,
                  onChanged: _busy ? null : (v) => setState(() => _broadcast = v),
                  title: const Text('Rechercher par diffusion (broadcast)'),
                  subtitle: const Text('Si vous ne connaissez pas l\'adresse IP de la console'),
                ),
                SwitchListTile(
                  value: _remote,
                  onChanged: _busy ? null : (v) => setState(() => _remote = v),
                  title: const Text('Console sur un autre réseau'),
                  subtitle: const Text('Adresse fixe : VPN, IP publique avec redirection de ports'),
                ),
                const SizedBox(height: 8),
                if (_kind.usesOnlineId)
                  TextFormField(
                    controller: _onlineId,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      labelText: 'Identifiant en ligne PSN',
                      prefixIcon: Icon(Icons.person_rounded),
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty) ? 'Identifiant requis' : null,
                  )
                else
                  TextFormField(
                    controller: _account,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      labelText: 'ID de compte PSN',
                      hintText: 'Base64 (ex. AbCdEfGhIjk=) ou numérique',
                      prefixIcon: Icon(Icons.badge_rounded),
                      helperText: 'Voir le README : « Obtenir son ID de compte PSN »',
                    ),
                    validator: (v) => parsePsnAccountId(v ?? '') == null
                        ? 'ID invalide (8 octets en Base64, ou nombre décimal)'
                        : null,
                  ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _pin,
                  enabled: !_busy,
                  keyboardType: TextInputType.number,
                  maxLength: 8,
                  style: const TextStyle(fontSize: 22, letterSpacing: 6, fontWeight: FontWeight.w700),
                  decoration: const InputDecoration(
                    labelText: 'Code PIN affiché sur la console',
                    prefixIcon: Icon(Icons.pin_rounded),
                    counterText: '',
                  ),
                  validator: (v) =>
                      RegExp(r'^\d{8}$').hasMatch(v?.trim() ?? '') ? null : 'Le code contient 8 chiffres',
                ),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(_error!, style: const TextStyle(color: PBColors.circle)),
                ],
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: _busy ? null : _submit,
                  icon: _busy
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.link_rounded),
                  label: Text(_busy ? 'Appairage en cours…' : 'Appairer'),
                ),
                if (_busy)
                  TextButton(
                    onPressed: () {
                      state.core.cancelRegistration();
                      setState(() => _busy = false);
                    },
                    child: const Text('Annuler'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
