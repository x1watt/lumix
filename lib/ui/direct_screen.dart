import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../camera_link.dart';
import '../platform/direct.dart';

/// Connecting the camera over Wi-Fi Direct: what to do on the camera, what
/// is happening, and the nearby devices. Returns true once the camera
/// answers.
class DirectScreen extends StatefulWidget {
  final AppState state;
  const DirectScreen(this.state, {super.key});

  @override
  State<DirectScreen> createState() => _DirectScreenState();
}

class _DirectScreenState extends State<DirectScreen> {
  AppState get st => widget.state;

  String? _error;
  Timer? _timer;
  bool _finding = false;
  bool _done = false;
  int _tries = 0;
  final _said = <String>{};

  @override
  void initState() {
    super.initState();
    Direct.state.addListener(_changed);
    _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    Direct.state.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    // Somebody joined: look at once, not at the next round.
    if (Direct.state.value.clients.isNotEmpty) _look(now: true);
  }

  Future<void> _start() async {
    final s = st.settings;
    st.addLog('--- Wi-Fi Direct');
    try {
      await Direct.start(name: s.groupName, password: s.groupPassword, log: st.addLog);
    } on DirectError catch (e) {
      if (mounted) setState(() => _error = e.message);
      return;
    }
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _look());
  }

  /// While a group exists, keep asking it for the camera.
  Future<void> _look({bool now = false}) async {
    final d = Direct.state.value;
    if (_finding || _done || !d.formed) return;
    _tries++;
    // Android names who joined this phone's group. With nobody in it, a
    // look now and then is enough (in case a phone does not tell).
    if (!now && d.owner && d.clients.isEmpty && _tries % 5 != 0) return;
    _finding = true;
    try {
      // Trying every address is slow; do it on every other round.
      final found = await CameraLink.locate(st, sweep: _tries.isOdd, said: _said);
      if (found != null && mounted && !_done) {
        _done = true;
        await Direct.quiet();
        if (mounted) Navigator.of(context).pop(true);
      }
    } finally {
      _finding = false;
    }
  }

  Future<void> _ask(DirectPeer p) async {
    final ok = await Direct.connect(p.address);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('${p.name} could not be asked. Try again in a moment.')));
    }
  }

  String _status(DirectState d) {
    if (!d.formed) return 'Waiting for the camera.';
    if (d.owner && d.clients.isEmpty) return 'This phone is ready. Waiting for the camera to join.';
    return 'Connected. Looking for the camera on the link.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = st.settings;
    final d = Direct.state.value;
    final me = d.myName.isEmpty ? 'this phone' : d.myName;
    Widget step(int n, String text) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 24, child: Text('$n.', style: theme.textTheme.bodyMedium)),
            Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
          ]),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('Connect the camera')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_error != null)
            Text(_error!, style: TextStyle(color: theme.colorScheme.error))
          else ...[
            Text('On the camera', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            step(1, 'Wi-Fi > Wi-Fi Function > New Connection > Remote Shooting & View.'),
            step(2, 'Press DISP. to change the method, then choose Direct > Wi-Fi Direct.'),
            step(3, 'Choose "$me" in the list on the camera.'),
            step(4, 'Accept the invitation that Android shows on this phone.'),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(children: [
                  const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 12),
                  Expanded(child: Text(_status(d))),
                ]),
              ),
            ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('The phone is not in the camera\'s list'),
              childrenPadding: const EdgeInsets.only(bottom: 12),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'In step 2 choose Via Network > From List instead. Pick the network below and enter its password. '
                  'The camera keeps it under History for next time.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 8),
                SelectableText('Network: ${d.name.isEmpty ? s.groupName : d.name}'),
                SelectableText('Password: ${d.password.isEmpty ? s.groupPassword : d.password}'),
              ],
            ),
            const SizedBox(height: 8),
            Text('Nearby Wi-Fi Direct devices', style: theme.textTheme.titleSmall),
            if (d.peers.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text('None seen yet.', style: theme.textTheme.bodySmall),
              ),
            for (final p in d.peers)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.settings_input_antenna),
                title: Text(p.name.isEmpty ? p.address : p.name),
                subtitle: Text(switch (p.status) {
                  'connected' => 'Connected',
                  'invited' => 'Asked, waiting for an answer',
                  'failed' => 'Did not connect',
                  'available' => 'Tap to connect from the phone',
                  _ => 'Not available',
                }),
                onTap: p.status == 'available' || p.status == 'failed' ? () => _ask(p) : null,
              ),
          ],
        ],
      ),
    );
  }
}
