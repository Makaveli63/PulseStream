// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/app_state.dart';
import '../ui/glass.dart';

class LogsScreen extends StatefulWidget {
  const LogsScreen({super.key});

  @override
  State<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends State<LogsScreen> {
  final state = AppState.instance;
  late final StreamSubscription _sub;

  @override
  void initState() {
    super.initState();
    _sub = state.core.logs.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  String _fmt(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final logs = state.logs.reversed.take(400).toList();
    return GlassPage(
      title: 'Journal',
      subtitle: 'Messages du moteur Remote Play',
      maxWidth: 1000,
      actions: [
        GlassIconButton(
          icon: Icons.copy_rounded,
          tooltip: 'Copier',
          onTap: () {
            Clipboard.setData(ClipboardData(text: state.logs.map((l) => '${_fmt(l.time)} ${l.message}').join('\n')));
            showGlassToast(context, 'Journal copié');
          },
        ),
        GlassIconButton(
          icon: Icons.delete_outline_rounded,
          tooltip: 'Effacer',
          onTap: () => setState(state.logs.clear),
        ),
      ],
      children: [
        GlassPanel(
          radius: 26,
          padding: const EdgeInsets.all(16),
          child: logs.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(20),
                  child: Center(child: Text('Aucun message', style: G.callout)),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final l in logs)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: SelectableText(
                          '${_fmt(l.time)}  ${l.message}',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            height: 1.4,
                            color: l.isError ? G.red : (l.isWarning ? G.orange : G.secondary),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}
