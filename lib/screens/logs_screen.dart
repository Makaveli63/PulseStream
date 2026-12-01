// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../services/app_state.dart';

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
    final logs = state.logs.reversed.toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Journal'),
        actions: [
          IconButton(
            tooltip: 'Copier',
            icon: const Icon(Icons.copy_rounded),
            onPressed: () {
              Clipboard.setData(ClipboardData(
                  text: state.logs.map((l) => '${_fmt(l.time)} ${l.message}').join('\n')));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Journal copié')));
            },
          ),
          IconButton(
            tooltip: 'Effacer',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: () => setState(state.logs.clear),
          ),
        ],
      ),
      body: logs.isEmpty
          ? const Center(child: Text('Aucun message', style: TextStyle(color: Colors.white54)))
          : ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: logs.length,
              itemBuilder: (context, i) {
                final l = logs[i];
                final color = l.isError ? PBColors.circle : (l.isWarning ? PBColors.standby : Colors.white70);
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: SelectableText(
                    '${_fmt(l.time)}  ${l.message}',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: color),
                  ),
                );
              },
            ),
    );
  }
}
