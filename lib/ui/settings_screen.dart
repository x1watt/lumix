import 'package:flutter/material.dart';

import '../app_state.dart';
import '../lumix/importer.dart';

class SettingsScreen extends StatefulWidget {
  final AppState state;
  const SettingsScreen(this.state, {super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _ssid;
  late final TextEditingController _password;
  late final TextEditingController _address;
  late ImportFilter _filter;

  Settings get s => widget.state.settings;

  @override
  void initState() {
    super.initState();
    _ssid = TextEditingController(text: s.ssid);
    _password = TextEditingController(text: s.password);
    _address = TextEditingController(text: s.address);
    _filter = s.filter;
    // Saved as typed: the main screen redraws as soon as this one is
    // popped, before dispose would run.
    for (final c in [_ssid, _password, _address]) {
      c.addListener(_save);
    }
  }

  @override
  void dispose() {
    _ssid.dispose();
    _password.dispose();
    _address.dispose();
    super.dispose();
  }

  void _save() {
    if (!mounted) return;
    s.ssid = _ssid.text.trim();
    s.password = _password.text;
    s.address = _address.text.trim();
    s.filter = _filter;
    widget.state.save();
  }

  void _setFilter(ImportFilter f) {
    setState(() => _filter = f);
    _save();
  }

  Future<void> _forget() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Import everything again?'),
        content: const Text('The app forgets which files it already imported. '
            'The next import copies every file on the card again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Forget')),
        ],
      ),
    );
    if (yes == true) {
      await widget.state.ledger.clear();
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Camera Wi-Fi', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          TextField(
            controller: _ssid,
            decoration: const InputDecoration(
              labelText: 'Wi-Fi name',
              hintText: 'As the camera shows it, for example TZ80-123ABC',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Password',
              hintText: 'Leave empty if the camera shows none',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 4),
          Text('Leave the name empty if you join the camera in the phone\'s Wi-Fi settings yourself.',
              style: theme.textTheme.bodySmall),
          const SizedBox(height: 24),
          Text('What to import', style: theme.textTheme.titleSmall),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('JPEG photos'),
            value: _filter.jpeg,
            onChanged: (v) => _setFilter(ImportFilter(jpeg: v!, raw: _filter.raw, video: _filter.video)),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('RAW photos (RW2)'),
            value: _filter.raw,
            onChanged: (v) => _setFilter(ImportFilter(jpeg: _filter.jpeg, raw: v!, video: _filter.video)),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Videos'),
            value: _filter.video,
            onChanged: (v) => _setFilter(ImportFilter(jpeg: _filter.jpeg, raw: _filter.raw, video: v!)),
          ),
          const SizedBox(height: 16),
          Text('Advanced', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          TextField(
            controller: _address,
            decoration: const InputDecoration(
              labelText: 'Camera address',
              hintText: 'Empty for the camera (192.168.54.1)',
              helperText: 'host:port reaches a test camera on the home network.',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Import everything again'),
            subtitle: Text('${widget.state.ledger.length} files remembered as imported'),
            trailing: const Icon(Icons.restart_alt),
            onTap: _forget,
          ),
        ],
      ),
    );
  }
}
