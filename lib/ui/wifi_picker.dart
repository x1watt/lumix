import 'package:flutter/material.dart';

import '../app_state.dart';
import '../lumix/ssid.dart';
import '../platform/device.dart';

/// The nearby Wi-Fi networks, a Lumix first. Tapping one keeps its name
/// (and asks the password only if it has one) and returns true.
class WifiPicker extends StatefulWidget {
  final AppState state;
  const WifiPicker(this.state, {super.key});

  @override
  State<WifiPicker> createState() => _WifiPickerState();
}

class _WifiPickerState extends State<WifiPicker> {
  List<WifiNetwork>? _list;
  String? _error;
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _error = null;
    });
    try {
      final list = await Device.scanWifi();
      if (mounted) setState(() => _list = list);
    } on WifiScanError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _pick(WifiNetwork n) async {
    final s = widget.state.settings;
    var password = n.ssid == s.ssid ? s.password : '';
    if (n.secure) {
      final typed = await _askPassword(n.ssid, password);
      if (typed == null) return;
      password = typed;
    } else {
      password = '';
    }
    s.ssid = n.ssid;
    s.password = password;
    s.address = ''; // the real camera, not a test one
    await widget.state.save();
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<String?> _askPassword(String ssid, String current) {
    final c = TextEditingController(text: current);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ssid),
        content: TextField(
          controller: c,
          autofocus: true,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Password', helperText: 'As the camera shows it'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Connect')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final list = _list ?? const <WifiNetwork>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Choose the camera'),
        actions: [
          IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: _scanning ? null : _scan),
        ],
      ),
      body: Column(
        children: [
          if (_scanning) const LinearProgressIndicator(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Turn on Wi-Fi in the camera (Remote Shooting & View), then tap its network.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ),
          if (_error == null && !_scanning && _list != null && list.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('No Wi-Fi networks found. Tap Refresh.'),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: list.length,
              itemBuilder: (_, i) {
                final n = list[i];
                return ListTile(
                  leading: Icon(n.isLumix ? Icons.photo_camera : _wifiIcon(n.bars)),
                  title: Text(n.ssid),
                  subtitle: Text([
                    if (n.isLumix) 'Looks like a Lumix',
                    n.secure ? 'Password' : 'Open',
                  ].join(' · ')),
                  onTap: () => _pick(n),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  static IconData _wifiIcon(int bars) => switch (bars) {
        4 => Icons.network_wifi,
        3 => Icons.network_wifi_3_bar,
        2 => Icons.network_wifi_2_bar,
        1 => Icons.network_wifi_1_bar,
        _ => Icons.signal_wifi_0_bar,
      };
}
