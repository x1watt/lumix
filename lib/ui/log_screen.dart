import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';

/// What was said to the camera and what it answered: the first place to
/// look when a model behaves differently.
class LogScreen extends StatelessWidget {
  final AppState state;
  const LogScreen(this.state, {super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Log'),
        actions: [
          IconButton(
            tooltip: 'Copy',
            icon: const Icon(Icons.copy),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: state.log.value.join('\n')));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Log copied')));
            },
          ),
        ],
      ),
      body: ValueListenableBuilder<List<String>>(
        valueListenable: state.log,
        builder: (context, lines, _) => lines.isEmpty
            ? const Center(child: Text('Nothing yet. Start an import.'))
            : ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: lines.length,
                itemBuilder: (_, i) => Text(
                  lines[i],
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
      ),
    );
  }
}
