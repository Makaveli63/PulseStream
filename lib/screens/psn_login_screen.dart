// SPDX-License-Identifier: AGPL-3.0-only
//
// "Se connecter avec PlayStation Network".
// Android: Sony's sign-in page in an in-app WebView; the redirect is caught
// automatically. Desktop: the page opens in the browser; once signed in, the
// user copies the final address and the app picks it up from the clipboard.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../services/app_state.dart';
import '../services/psn_auth.dart';
import '../ui/glass.dart';

class PsnLoginScreen extends StatefulWidget {
  const PsnLoginScreen({super.key, this.gamesOnly = false});

  /// Desktop, already signed in: only the step that unlocks the game list.
  final bool gamesOnly;

  /// Pushes the screen; returns true when signed in.
  static Future<bool> open(BuildContext context, {bool gamesOnly = false}) async =>
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => PsnLoginScreen(gamesOnly: gamesOnly)),
      ) ??
      false;

  @override
  State<PsnLoginScreen> createState() => _PsnLoginScreenState();
}

class _PsnLoginScreenState extends State<PsnLoginScreen> {
  final state = AppState.instance;
  final _paste = TextEditingController();
  WebViewController? _web;
  Timer? _clipboardTimer;
  bool _busy = false;
  bool _browserOpened = false;
  String? _error;
  int _progress = 0;

  /// Sign in with the PlayStation App: on desktop by scanning the QR code,
  /// on a phone the app is opened directly to approve the sign-in.
  bool _qr = true;

  bool get _phone => Platform.isAndroid || Platform.isIOS;
  bool _gettingNpsso = false;

  /// Desktop: signed in, now waiting for the copied ssocookie page (NPSSO:
  /// game list, key art). Phones read it from the WebView on their own.
  bool _npssoStep = false;
  bool _npssoOpened = false;

  bool get _inApp => Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

  @override
  void initState() {
    super.initState();
    if (_inApp) {
      _web = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(Colors.transparent)
        ..setNavigationDelegate(
          NavigationDelegate(
            onProgress: (p) => mounted ? setState(() => _progress = p) : null,
            onPageFinished: (url) {
              if (_gettingNpsso && url.startsWith(PsnAuth.ssoCookieUrl.toString())) _readNpsso();
            },
            onNavigationRequest: (req) {
              final code = PsnAuth.codeFromUrl(req.url);
              if (code != null) {
                _finish(code);
                return NavigationDecision.prevent;
              }
              return NavigationDecision.navigate;
            },
            onUrlChange: (change) {
              final code = PsnAuth.codeFromUrl(change.url ?? '');
              if (code != null) _finish(code);
            },
          ),
        )
        ..loadRequest(PsnAuth.loginUrl(qr: _qr, duid: AppState.instance.psnClientDuid));
    } else {
      _npssoStep = widget.gamesOnly;
      // Desktop: watch the clipboard for the redirect address, then for the
      // ssocookie page.
      _clipboardTimer = Timer.periodic(const Duration(milliseconds: 800), (_) async {
        if (_busy) return;
        if (_npssoStep) {
          if (!_npssoOpened) return;
          final data = await Clipboard.getData(Clipboard.kTextPlain);
          final npsso = PsnAuth.npssoFrom(data?.text ?? '');
          if (npsso != null) _useNpsso(npsso);
          return;
        }
        if (!_browserOpened) return;
        final data = await Clipboard.getData(Clipboard.kTextPlain);
        final code = PsnAuth.codeFromUrl(data?.text ?? '');
        if (code != null) {
          _paste.text = data!.text!;
          _finish(code);
        }
      });
    }
  }

  @override
  void dispose() {
    _clipboardTimer?.cancel();
    _paste.dispose();
    super.dispose();
  }

  Future<void> _openBrowser() async {
    await Clipboard.setData(const ClipboardData(text: ''));
    final ok = await launchUrl(
      PsnAuth.loginUrl(qr: _qr, duid: AppState.instance.psnClientDuid),
      mode: LaunchMode.externalApplication,
    );
    setState(() {
      _browserOpened = ok;
      _error = ok ? null : 'Impossible d\'ouvrir le navigateur.';
    });
  }

  Future<void> _finish(String code) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final account = await PsnAuth.accountFromCode(code);
      await state.psnSignIn(account);
      if (!_inApp) {
        // desktop: second step in the browser for the game list
        if (!mounted) return;
        showGlassToast(context, account.onlineId != null ? 'Connecté : ${account.onlineId}' : 'Connecté au PSN');
        setState(() {
          _busy = false;
          _npssoStep = true;
        });
        await _openNpssoPage();
        return;
      }
      await _fetchNpsso(); // last played game, best effort
      if (!mounted) return;
      showGlassToast(context, account.onlineId != null ? 'Connecté : ${account.onlineId}' : 'Connecté au PSN');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
      _web?.loadRequest(PsnAuth.loginUrl(qr: _qr, duid: AppState.instance.psnClientDuid));
    }
  }

  Future<void> _openNpssoPage() async {
    await Clipboard.setData(const ClipboardData(text: ''));
    final ok = await launchUrl(PsnAuth.ssoCookieUrl, mode: LaunchMode.externalApplication);
    if (mounted) setState(() => _npssoOpened = ok);
  }

  Future<void> _useNpsso(String npsso) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await PsnAuth.appTokensFromNpsso(npsso); // fails on a bad copy
      await state.psnAttachNpsso(npsso);
      await Clipboard.setData(const ClipboardData(text: '')); // it is a session key
      if (!mounted) return;
      showGlassToast(context, 'Vos jeux sont liés');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Clé non reconnue : reconnectez-vous sur la page Sony puis recopiez.';
      });
    }
  }

  List<Widget> _npssoSteps() => [
    GlassPanel(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Dernière étape : vos jeux', style: G.headline),
          const SizedBox(height: 6),
          Text(
            'Pour afficher vos jeux et leurs images, PulseStream a besoin de la clé de session Sony.',
            style: G.caption.copyWith(color: G.secondary, fontWeight: FontWeight.w400, height: 1.4),
          ),
          const SizedBox(height: 18),
          _step(1, 'Une page Sony s\'ouvre dans le navigateur avec un petit texte qui commence par {"npsso":…'),
          const SizedBox(height: 16),
          _step(2, 'Sélectionnez tout et copiez (Ctrl+A puis Ctrl+C).'),
          const SizedBox(height: 16),
          _step(3, 'Revenez ici : PulseStream la détecte automatiquement.'),
          const SizedBox(height: 10),
          Text(
            'Si la page demande de se connecter, connectez-vous puis rouvrez-la.',
            style: G.caption.copyWith(color: G.tertiary, fontWeight: FontWeight.w400, height: 1.4),
          ),
          const SizedBox(height: 22),
          GlassButton(
            label: _npssoOpened ? 'Rouvrir la page' : 'Ouvrir la page',
            icon: Icons.open_in_new_rounded,
            prominent: true,
            expand: true,
            height: 54,
            onTap: _openNpssoPage,
          ),
          const SizedBox(height: 10),
          GlassButton(
            label: 'Plus tard',
            expand: true,
            height: 46,
            onTap: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    ),
    if (_npssoOpened) ...[
      const SizedBox(height: 18),
      GlassPanel(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 12),
                Text('En attente du texte copié…', style: G.callout),
              ],
            ),
            const SizedBox(height: 14),
            GlassTextField(
              controller: _paste,
              label: 'Ou collez le texte ici',
              icon: Icons.key_rounded,
              onChanged: (v) {
                final npsso = PsnAuth.npssoFrom(v);
                if (npsso != null) _useNpsso(npsso);
              },
            ),
          ],
        ),
      ),
    ],
  ];

  /// Phone: Sony's page shows a QR code that encodes a PlayStation App link
  /// (id.sonyentertainmentnetwork.com/id/PSsignin/?code=…). Open that link
  /// directly: the PlayStation App asks to approve, and once back here the
  /// page (still polling) completes the sign-in on its own.
  Future<void> _openPsApp() async {
    final web = _web;
    if (web == null) return;
    String? code, cid;
    for (var i = 0; i < 20 && code == null; i++) {
      try {
        final raw = await web.runJavaScriptReturningResult(
          'JSON.stringify({c:((document.body.innerText||"").match(/\\b\\d{6}\\b/)||[""])[0],u:location.href})',
        );
        var text = raw is String ? raw : '$raw';
        if (text.startsWith('"')) text = jsonDecode(text) as String; // double-encoded on Android
        final j = jsonDecode(text) as Map<String, dynamic>;
        final c = j['c'] as String? ?? '';
        if (c.isNotEmpty) {
          code = c;
          cid = Uri.tryParse(j['u'] as String? ?? '')?.queryParameters['cid'];
        }
      } catch (_) {}
      if (code == null) await Future.delayed(const Duration(milliseconds: 400));
    }
    if (!mounted) return;
    if (code == null) {
      showGlassToast(context, 'La page de Sony charge encore, réessayez', icon: Icons.hourglass_top_rounded);
      return;
    }
    final link = Uri.https('id.sonyentertainmentnetwork.com', '/id/PSsignin/', {
      'code': code,
      if (cid != null && cid.isNotEmpty) 'cid': cid,
      'service_entity': 'urn:service-entity:psn',
    });
    final ok = await launchUrl(link, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      showGlassToast(context, 'Appli PlayStation introuvable', icon: Icons.error_rounded);
    }
  }

  void _setQr(bool qr) {
    setState(() => _qr = qr);
    _web?.loadRequest(PsnAuth.loginUrl(qr: qr, duid: AppState.instance.psnClientDuid));
  }

  /// After sign-in, the WebView holds Sony's single sign-on cookie: read it
  /// (ssocookie page) to open the PlayStation App session (game list).
  Completer<void>? _npssoDone;

  Future<void> _fetchNpsso() async {
    final web = _web;
    if (web == null) return;
    _npssoDone = Completer<void>();
    _gettingNpsso = true;
    await web.loadRequest(PsnAuth.ssoCookieUrl);
    await _npssoDone!.future.timeout(const Duration(seconds: 12), onTimeout: () {});
    _gettingNpsso = false;
  }

  Future<void> _readNpsso() async {
    try {
      final raw = await _web!.runJavaScriptReturningResult('document.body.innerText');
      var text = raw is String ? raw : '$raw';
      if (text.startsWith('"')) text = (jsonDecode(text) as String?) ?? text; // JSON-encoded on Android
      final npsso = PsnAuth.npssoFrom(text);
      if (npsso != null) await state.psnAttachNpsso(npsso);
    } catch (_) {
    } finally {
      _npssoDone?.complete();
    }
  }

  @override
  Widget build(BuildContext context) {
    return GlassPage(
      title: 'PlayStation Network',
      subtitle: 'Connexion sécurisée sur la page officielle de Sony',
      maxWidth: 620,
      children: [
        if (_error != null) ...[
          GlassPanel(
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
          const SizedBox(height: 16),
        ],
        if (_busy)
          GlassPanel(
            padding: const EdgeInsets.all(32),
            child: Column(
              children: [
                const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.6)),
                const SizedBox(height: 18),
                Text('Récupération de votre compte…', style: G.headline),
              ],
            ),
          )
        else if (_npssoStep)
          ..._npssoSteps()
        else ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: GlassSegmented<bool>(
              value: _qr,
              values: const [true, false],
              label: (v) => v ? (_phone ? 'Appli PlayStation' : 'Code QR (appli PlayStation)') : 'E-mail et mot de passe',
              onChanged: _setQr,
            ),
          ),
          if (_phone && _qr) ...[
            GlassButton(
              label: 'Se connecter avec l\'appli PlayStation',
              icon: Icons.open_in_new_rounded,
              prominent: true,
              expand: true,
              height: 54,
              onTap: _openPsApp,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 10, 4, 14),
              child: Text(
                'L\'appli PlayStation s\'ouvre : validez la connexion, puis revenez dans PulseStream. '
                'Le compte est lié automatiquement.',
                style: G.caption.copyWith(color: G.secondary, fontWeight: FontWeight.w400, height: 1.4),
              ),
            ),
          ],
          if (_inApp) _webView() else ..._desktopSteps(),
        ],
        const SizedBox(height: 18),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.lock_rounded, size: 16, color: G.tertiary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Votre mot de passe est saisi uniquement sur le site de Sony. PulseStream conserve votre identifiant '
                'de compte et un jeton de session sur cet appareil, pour lister vos consoles et jouer via Internet. '
                'Vous pouvez vous déconnecter à tout moment dans les Réglages.',
                style: G.caption.copyWith(color: G.tertiary, fontWeight: FontWeight.w400, height: 1.4),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _webView() => SizedBox(
    height: MediaQuery.sizeOf(context).height * (_phone && _qr ? 0.42 : 0.68),
    child: GlassPanel(
      radius: 30,
      child: Stack(
        children: [
          ClipRSuperellipse(
            borderRadius: BorderRadius.circular(30),
            child: WebViewWidget(controller: _web!),
          ),
          if (_progress < 100)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(value: _progress / 100, minHeight: 2, backgroundColor: Colors.transparent),
            ),
        ],
      ),
    ),
  );

  List<Widget> _desktopSteps() => [
    GlassPanel(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _step(
            1,
            _qr
                ? 'Ouvrez la page de connexion, puis scannez le QR code avec votre téléphone '
                      '(appli PlayStation ou appareil photo) et validez.'
                : 'Ouvrez la page de connexion PlayStation dans votre navigateur et connectez-vous.',
          ),
          const SizedBox(height: 16),
          _step(2, 'Une page presque vide affiche « redirect » : copiez son adresse (Ctrl+L puis Ctrl+C).'),
          const SizedBox(height: 16),
          _step(3, 'Revenez ici : PulseStream la détecte automatiquement.'),
          const SizedBox(height: 22),
          GlassButton(
            label: _browserOpened ? 'Rouvrir la page de connexion' : 'Ouvrir la page de connexion',
            icon: Icons.open_in_new_rounded,
            prominent: true,
            expand: true,
            height: 54,
            onTap: _openBrowser,
          ),
        ],
      ),
    ),
    if (_browserOpened) ...[
      const SizedBox(height: 18),
      GlassPanel(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 12),
                Text('En attente de l\'adresse copiée…', style: G.callout),
              ],
            ),
            const SizedBox(height: 14),
            GlassTextField(
              controller: _paste,
              label: 'Ou collez l\'adresse ici',
              icon: Icons.link_rounded,
              onChanged: (v) {
                final code = PsnAuth.codeFromUrl(v);
                if (code != null) _finish(code);
              },
            ),
          ],
        ),
      ),
    ],
  ];

  Widget _step(int n, String text) => Row(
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
