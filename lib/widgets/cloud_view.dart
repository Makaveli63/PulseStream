// SPDX-License-Identifier: AGPL-3.0-only
//
// Home: "Remote Play | PS Cloud" tabs and the PS Cloud catalog grid.
import 'package:material_ui/material_ui.dart';

import '../screens/psn_login_screen.dart';
import '../services/cloud.dart';
import '../ui/glass.dart';
import 'game_backdrop.dart';

/// Pill-shaped tabs at the top of the home screen.
class HomeModeTabs extends StatelessWidget {
  const HomeModeTabs({super.key, required this.value, required this.onChanged});
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    const items = [
      (Icons.sports_esports_rounded, 'Remote Play'),
      (Icons.cloud_rounded, 'PS Cloud'),
    ];
    return Center(
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: ShapeDecoration(
          shape: const StadiumBorder(side: BorderSide(color: Color(0x33FFFFFF))),
          color: const Color(0xFF2A2B30),
          shadows: const [BoxShadow(color: Color(0x55000000), blurRadius: 18, offset: Offset(0, 6))],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < items.length; i++)
              Pressable(
                scale: 0.96,
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  height: 42,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  decoration: ShapeDecoration(
                    shape: const StadiumBorder(),
                    color: i == value ? const Color(0xFF3D8BFF) : Colors.transparent,
                    shadows: i == value
                        ? const [BoxShadow(color: Color(0x660A84FF), blurRadius: 14, offset: Offset(0, 4))]
                        : const [],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(items[i].$1, size: 20, color: i == value ? Colors.white : G.secondary),
                      const SizedBox(width: 8),
                      Text(
                        items[i].$2,
                        style: G.body.copyWith(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: i == value ? Colors.white : G.secondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// PS Cloud catalog: PlayStation Plus Premium games streamed from Sony.
class CloudView extends StatefulWidget {
  const CloudView({super.key, required this.onPlay});
  final ValueChanged<CloudGame> onPlay;

  @override
  State<CloudView> createState() => _CloudViewState();
}

class _CloudViewState extends State<CloudView> {
  final cat = CloudCatalog.instance;
  CloudFilter _filter = CloudFilter.all;
  final _search = TextEditingController();

  // The page scrolls as a whole (the grid is shrink-wrapped), so every card
  // would be built at once: ~1600 covers made each tap lag. Cards are added
  // by pages while the page scrolls down instead.
  static const _page = 36;
  int _limit = _page;
  int _total = 0;
  ScrollPosition? _pos;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final p = Scrollable.maybeOf(context)?.position;
    if (p != _pos) {
      _pos?.removeListener(_onScroll);
      _pos = p?..addListener(_onScroll);
    }
  }

  void _onScroll() {
    final p = _pos;
    if (p == null || !p.hasContentDimensions || _limit >= _total) return;
    if (p.extentAfter < 900) setState(() => _limit += _page);
  }

  void _resetLimit() => _limit = _page;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => cat.load());
  }

  @override
  void dispose() {
    _pos?.removeListener(_onScroll);
    _search.dispose();
    super.dispose();
  }

  Widget _message(IconData icon, String title, String text, {String? action, VoidCallback? onAction}) => GlassPanel(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
        child: Column(
          children: [
            Icon(icon, size: 46, color: G.accent),
            const SizedBox(height: 12),
            Text(title, style: G.title.copyWith(fontSize: 21), textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(text, style: G.callout, textAlign: TextAlign.center),
            if (action != null) ...[
              const SizedBox(height: 18),
              GlassButton(label: action, prominent: true, onTap: onAction),
            ],
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: cat,
      builder: (context, _) {
        if (!cat.available) {
          return _message(
            Icons.cloud_off_rounded,
            'PS Cloud bientôt ici',
            'Le jeu dans le cloud n\'est pas disponible sur cet appareil '
                '(Android, iPhone, iPad et Windows uniquement).',
          );
        }
        if (!cat.signedIn) {
          return _message(
            Icons.cloud_rounded,
            'Jouez sans console',
            'Les jeux PlayStation Plus Premium tournent sur les serveurs de Sony. '
                'Connectez-vous (ou reconnectez-vous) à PlayStation Network pour voir le catalogue.',
            action: 'Se connecter à PSN',
            onAction: () async {
              final ok = await PsnLoginScreen.open(context);
              if (ok) cat.load(force: true);
              if (mounted) setState(() {});
            },
          );
        }
        if (cat.games.isEmpty && cat.loading) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 80),
            child: Column(
              children: [
                CircularProgressIndicator(color: G.accent),
                SizedBox(height: 16),
                Text('Chargement du catalogue PS Plus…'),
              ],
            ),
          );
        }
        if (cat.games.isEmpty && cat.error != null) {
          return _message(Icons.error_outline_rounded, 'Catalogue indisponible', cat.error!,
              action: 'Réessayer', onAction: () => cat.load(force: true));
        }
        final all = cat.filtered(_filter, _search.text);
        _total = all.length;
        final list = all.length > _limit ? all.sublist(0, _limit) : all;
        final width = MediaQuery.sizeOf(context).width;
        final columns = width > 1180 ? 7 : (width > 900 ? 6 : (width > 600 ? 4 : 3));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (cat.warning != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: GlassPanel(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline_rounded, color: G.orange),
                      const SizedBox(width: 12),
                      Expanded(child: Text(_warningFr(cat.warning!), style: G.callout)),
                      GlassButton(
                        label: 'Se reconnecter',
                        onTap: () async {
                          final ok = await PsnLoginScreen.open(context);
                          if (ok) cat.load(force: true);
                        },
                      ),
                    ],
                  ),
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: GlassSegmented<CloudFilter>(
                    value: _filter,
                    values: CloudFilter.values,
                    label: (f) => switch (f) {
                      CloudFilter.all => 'Tous',
                      CloudFilter.ps5 => 'PS5',
                      CloudFilter.ps4 => 'PS4',
                      CloudFilter.ps3 => 'PS3',
                      CloudFilter.owned => 'Mes jeux',
                    },
                    onChanged: (f) => setState(() {
                      _filter = f;
                      _resetLimit();
                    }),
                  ),
                ),
                const SizedBox(width: 10),
                GlassIconButton(
                  icon: Icons.refresh_rounded,
                  tooltip: 'Actualiser',
                  onTap: cat.loading ? null : () => cat.load(force: true),
                ),
              ],
            ),
            const SizedBox(height: 10),
            GlassTextField(
              controller: _search,
              label: 'Rechercher un jeu',
              icon: Icons.search_rounded,
              onChanged: (_) => setState(_resetLimit),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
              child: Text(
                '${all.length} jeu${all.length > 1 ? 'x' : ''}${cat.loading ? ' · actualisation…' : ''}',
                style: G.caption,
              ),
            ),
            if (all.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Text('Aucun jeu', style: G.callout, textAlign: TextAlign.center),
              )
            else
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.zero,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.62,
                ),
                itemCount: list.length,
                itemBuilder: (context, i) => _CloudCard(game: list[i], onTap: () => widget.onPlay(list[i])),
              ),
            if (list.length < all.length)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Center(
                  child: GlassButton(label: 'Afficher plus', onTap: () => setState(() => _limit += _page * 2)),
                ),
              ),
          ],
        );
      },
    );
  }

  static String _warningFr(String w) {
    final l = w.toLowerCase();
    if (l.contains('expired') || l.contains('log in')) {
      return 'Session PlayStation expirée : reconnectez-vous pour voir vos jeux.';
    }
    return w;
  }
}

class _CloudCard extends StatelessWidget {
  const _CloudCard({required this.game, required this.onTap});
  final CloudGame game;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final img = game.imageUrl.isNotEmpty ? game.imageUrl : game.landscapeUrl;
    return Pressable(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              decoration: ShapeDecoration(
                shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(18)),
                shadows: const [BoxShadow(color: Color(0x66000000), blurRadius: 14, offset: Offset(0, 6))],
              ),
              child: ClipRSuperellipse(
                borderRadius: BorderRadius.circular(18),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: Colors.white.withValues(alpha: 0.08)),
                    if (img.isNotEmpty)
                      Image(
                        image: ResizeImage.resizeIfNeeded(360, null, gameImageProvider(img)),
                        fit: BoxFit.cover,
                        errorBuilder: (_, e, _) {
                          CloudCatalog.instance.imageFailed(img, e);
                          final alt = game.storeImage;
                          if (alt.isEmpty || alt == img) return _fallback();
                          return Image(
                            image: ResizeImage.resizeIfNeeded(360, null, gameImageProvider(alt)),
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => _fallback(),
                          );
                        },
                      )
                    else
                      _fallback(),
                    if (game.platform.isNotEmpty)
                      Positioned(
                        left: 7,
                        top: 7,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: ShapeDecoration(
                            shape: const StadiumBorder(),
                            color: Colors.black.withValues(alpha: 0.6),
                          ),
                          child: Text(game.platformLabel,
                              style: G.caption.copyWith(color: G.label, fontSize: 10.5, fontWeight: FontWeight.w700)),
                        ),
                      ),
                    if (game.owned)
                      const Positioned(
                        right: 7,
                        top: 7,
                        child: Icon(Icons.check_circle_rounded, color: G.green, size: 20),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(game.name,
              style: G.body.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
              maxLines: 2,
              overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }

  Widget _fallback() => Center(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Text(game.name, style: G.caption, textAlign: TextAlign.center, maxLines: 4),
        ),
      );
}
