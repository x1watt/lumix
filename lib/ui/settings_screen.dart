import 'package:flutter/material.dart';

import '../app_state.dart';
import '../lumix/importer.dart';
import '../platform/device.dart';
import '../update.dart';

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
    Device.appVersion().then((v) {
      if (mounted) setState(() => _version = v);
    });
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

  Future<void> _chooseFolder() async {
    try {
      final f = await Device.pickFolder();
      if (f == null) return;
      s.folderUri = f.uri;
      s.folderLabel = f.label;
      await widget.state.save();
      if (mounted) setState(() {});
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('The folder chooser is not available on this phone.')));
    }
  }

  Future<void> _useGallery() async {
    s.folderUri = '';
    s.folderLabel = '';
    await widget.state.save();
    if (mounted) setState(() {});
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

  String _version = '';

  Future<void> _setMode(String mode) async {
    setState(() => widget.state.settings.mode = mode);
    widget.state.found = null;
    await widget.state.save();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Connection', style: theme.textTheme.titleSmall),
          RadioGroup<String>(
            groupValue: s.mode,
            onChanged: (m) => _setMode(m!),
            child: const Column(
              children: [
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'direct',
                  title: Text('Wi-Fi Direct'),
                  subtitle: Text('The camera connects to this phone. The phone keeps its Wi-Fi.'),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'hotspot',
                  title: Text('Camera Wi-Fi'),
                  subtitle: Text('The phone joins the network the camera opens.'),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'network',
                  title: Text('Same Wi-Fi network'),
                  subtitle: Text('Camera and phone are both on one access point (Via Network).'),
                ),
              ],
            ),
          ),
          if (s.mode == 'hotspot') ...[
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
          ],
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
          if (Device.isAndroid) ...[
            const SizedBox(height: 16),
            Text('Save to', style: theme.textTheme.titleSmall),
            RadioGroup<bool>(
              groupValue: s.folderUri.isNotEmpty,
              onChanged: (chosen) => chosen == true ? _chooseFolder() : _useGallery(),
              child: Column(
                children: [
                  const RadioListTile<bool>(
                    contentPadding: EdgeInsets.zero,
                    value: false,
                    title: Text('Gallery'),
                    subtitle: Text('Pictures/Lumix, videos in Movies/Lumix'),
                  ),
                  RadioListTile<bool>(
                    contentPadding: EdgeInsets.zero,
                    value: true,
                    title: const Text('A folder'),
                    subtitle: Text(s.folderUri.isEmpty
                        ? 'Any folder on the phone or on a memory card'
                        : s.folderLabel),
                  ),
                ],
              ),
            ),
            if (s.folderUri.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.folder_open),
                  label: const Text('Change folder'),
                  onPressed: _chooseFolder,
                ),
              ),
          ],
          if (Device.isAndroid) ...[
            const SizedBox(height: 16),
            Text('Updates', style: theme.textTheme.titleSmall),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Update automatically'),
              subtitle: const Text('Looks for a newer version when the app starts and downloads it.'),
              value: s.autoUpdate,
              onChanged: (v) async {
                setState(() => s.autoUpdate = v);
                await widget.state.save();
              },
            ),
            ValueListenableBuilder<UpdateStatus>(
              valueListenable: widget.state.updater.status,
              builder: (_, u, _) => ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Check for updates'),
                subtitle: Text(switch (u.stage) {
                  'checking' => 'Checking',
                  'downloading' => 'Downloading version ${u.update!.version} (${(u.progress * 100).round()} %)',
                  'ready' => 'Version ${u.update!.version} is ready. Tap to install.',
                  'installing' => 'Installing version ${u.update!.version}',
                  _ => u.message.isNotEmpty ? u.message : 'Version $_version is installed',
                }),
                trailing: const Icon(Icons.system_update),
                onTap: u.stage == 'ready' ? widget.state.updater.install : () => widget.state.updater.check(),
              ),
            ),
          ],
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
