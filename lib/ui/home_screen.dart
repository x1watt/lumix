import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../camera_link.dart';
import '../lumix/importer.dart';
import '../platform/device.dart';
import '../platform/direct.dart';
import '../update.dart';
import 'browse_screen.dart';
import 'direct_screen.dart';
import 'log_screen.dart';
import 'settings_screen.dart';
import 'wifi_picker.dart';

/// One screen: which camera, one button to import what is new, and how it
/// is going.
class HomeScreen extends StatefulWidget {
  final AppState state;
  const HomeScreen(this.state, {super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  AppState get st => widget.state;

  LumixImporter? _importer;
  StreamSubscription<ImportProgress>? _sub;
  ImportProgress? _progress;
  String? _wifiNote;

  bool get _busy => _importer != null;

  @override
  void initState() {
    super.initState();
    Direct.state.addListener(_linkChanged);
    st.updater.status.addListener(_linkChanged);
    st.updater.auto();
  }

  void _linkChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    Direct.state.removeListener(_linkChanged);
    st.updater.status.removeListener(_linkChanged);
    _sub?.cancel();
    _importer?.cancel();
    super.dispose();
  }

  bool get _direct => st.settings.mode == 'direct' && st.settings.address.trim().isEmpty;
  bool get _hotspot => st.settings.mode == 'hotspot' && st.settings.address.trim().isEmpty;

  /// Wi-Fi Direct is up and the camera was found on it.
  bool get _linked => Direct.state.value.formed && st.found != null;

  /// The connect screen for the way Settings names; true when the camera
  /// is chosen (its Wi-Fi) or connected (Wi-Fi Direct).
  Future<bool> _pickCamera() async {
    final picked = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => _direct ? DirectScreen(st) : WifiPicker(st)));
    if (mounted) setState(() {});
    return picked == true;
  }

  /// The camera card: connect; with the camera's own Wi-Fi, import straight away.
  Future<void> _cameraTapped() async {
    if (!Device.isAndroid || !(_direct || _hotspot)) return;
    final hotspot = _hotspot;
    if (await _pickCamera() && mounted && hotspot) await _import();
  }

  /// Nothing to import from yet: the connect screen first.
  Future<bool> _haveCamera() async {
    final s = st.settings;
    if (!Device.isAndroid || s.address.trim().isNotEmpty) return true;
    if (_direct) return _linked || (await _pickCamera() && mounted);
    if (_hotspot) return s.ssid.isNotEmpty || (await _pickCamera() && mounted);
    return true;
  }

  Future<void> _disconnect() async {
    await Direct.stop();
    st.found = null;
    st.addLog('Wi-Fi Direct closed');
    if (mounted) setState(() {});
  }

  Future<void> _import() async {
    if (!await _haveCamera()) return;
    setState(() {
      _progress = const ImportProgress('connecting');
      _wifiNote = null;
    });
    st.addLog('--- import');
    final CameraLink link;
    try {
      link = await CameraLink.open(st);
    } catch (e) {
      if (mounted) setState(() => _progress = ImportProgress('failed', message: LumixImporter.plainError(e)));
      return;
    }
    if (!mounted) return link.close();
    final importer = link.importer(st);
    setState(() {
      _importer = importer;
      _wifiNote = link.note.isEmpty ? null : link.note;
    });
    _sub = importer.run().listen((p) {
      if (mounted) setState(() => _progress = p);
    }, onDone: () async {
      await link.close();
      if (mounted) setState(() => _importer = null);
    });
  }

  Future<void> _browse() async {
    if (!await _haveCamera() || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => BrowseScreen(st)));
    if (mounted) setState(() {});
  }

  void _stop() => _importer?.cancel();

  Future<void> _openSettings() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => SettingsScreen(st)));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = st.settings;
    final theme = Theme.of(context);
    final cameraLine = s.address.trim().isNotEmpty
        ? 'Test camera at ${s.address}'
        : _direct
            ? (_linked ? 'Connected over Wi-Fi Direct (${st.found})' : 'Tap to connect over Wi-Fi Direct')
            : _hotspot
                ? (s.ssid.isNotEmpty ? 'Wi-Fi ${s.ssid}' : 'Tap to choose the camera\'s Wi-Fi')
                : 'On the same Wi-Fi network as this phone';
    return Scaffold(
      appBar: AppBar(
        title: const Text('Lumix'),
        actions: [
          IconButton(
            tooltip: 'Log',
            icon: const Icon(Icons.receipt_long_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LogScreen(st))),
          ),
          IconButton(tooltip: 'Settings', icon: const Icon(Icons.settings_outlined), onPressed: _openSettings),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _UpdateCard(st.updater),
          Card(
            child: ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Camera'),
              subtitle: Text(cameraLine),
              trailing: _direct && _linked
                  ? IconButton(tooltip: 'Disconnect', icon: const Icon(Icons.link_off), onPressed: _busy ? null : _disconnect)
                  : const Icon(Icons.wifi_find),
              onTap: _busy ? null : _cameraTapped,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
            icon: Icon(_busy ? Icons.stop : Icons.download),
            label: Text(_busy ? 'Stop' : 'Import new photos'),
            onPressed: _busy ? _stop : _import,
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('Browse and choose photos'),
            onPressed: _busy ? null : _browse,
          ),
          const SizedBox(height: 8),
          Text(
            '${st.ledger.length} files imported so far. Photos go to ${s.destination}.',
            style: theme.textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          if (_progress != null) _ProgressCard(_progress!, _wifiNote),
          const SizedBox(height: 16),
          _HowTo(st.settings.mode),
        ],
      ),
    );
  }
}

class _ProgressCard extends StatelessWidget {
  final ImportProgress p;
  final String? wifiNote;
  const _ProgressCard(this.p, this.wifiNote);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    String title;
    double? value;
    String? detail;
    switch (p.stage) {
      case 'connecting':
        title = 'Connecting to the camera';
      case 'listing':
        title = 'Reading the card';
      case 'downloading':
        title = 'Importing ${p.done + 1} of ${p.total}';
        final file = p.currentSize > 0 ? p.bytes / p.currentSize : 0.0;
        value = p.total == 0 ? null : (p.done + file.clamp(0.0, 1.0)) / p.total;
        detail = '${p.current?.title ?? ''}  ${_mb(p.bytes)}${p.currentSize > 0 ? ' of ${_mb(p.currentSize)}' : ''}';
      case 'done':
        title = p.message ?? 'Imported ${p.saved.length} ${p.saved.length == 1 ? 'file' : 'files'}';
        value = 1;
        if (p.message != null && p.saved.isNotEmpty) detail = 'Imported ${p.saved.length} before stopping.';
      default:
        title = 'Import failed';
        detail = p.message;
    }
    final failed = p.stage == 'failed';
    return Card(
      color: failed ? theme.colorScheme.errorContainer : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            if (wifiNote != null && !failed) Text(wifiNote!, style: theme.textTheme.bodySmall),
            if (!failed && p.stage != 'done') ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: value),
            ],
            if (detail != null) ...[const SizedBox(height: 8), Text(detail)],
            if (p.stage == 'done' && p.saved.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final s in p.saved.reversed.take(5)) Text(s, style: theme.textTheme.bodySmall),
              if (p.saved.length > 5) Text('and ${p.saved.length - 5} more', style: theme.textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }

  static String _mb(int b) => '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
}

class _HowTo extends StatelessWidget {
  final String mode;
  const _HowTo(this.mode);

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('On the camera', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Text(
              switch (mode) {
                'hotspot' =>
                  '1. Press the Wi-Fi button, or open Wi-Fi in the menu, and choose New Connection > Remote Shooting & View.\n'
                      '2. Tap Camera above and choose its Wi-Fi from the list (enter the password if the camera shows one).\n'
                      '3. The first time, accept the connection on the camera.',
                'network' =>
                  '1. Open Wi-Fi in the menu and choose New Connection > Remote Shooting & View.\n'
                      '2. Press DISP., choose Via Network and join the Wi-Fi network this phone is on.\n'
                      '3. The first time, accept the connection on the camera.',
                _ => '1. Tap Camera above. The phone shows what to choose on the camera.\n'
                    '2. On the camera, connect with Wi-Fi Direct and pick this phone.\n'
                    '3. Back here, import new photos or browse the card.',
              },
              style: style,
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown while a newer version downloads and once it is ready to install.
class _UpdateCard extends StatelessWidget {
  final Updater updater;
  const _UpdateCard(this.updater);

  @override
  Widget build(BuildContext context) {
    final u = updater.status.value;
    final v = u.update?.version ?? '';
    final (String title, Widget? trailing) = switch (u.stage) {
      'downloading' => ('Downloading version $v (${(u.progress * 100).round()} %)', null),
      'ready' => ('Version $v is ready', FilledButton(onPressed: updater.install, child: const Text('Install'))),
      'installing' => ('Installing version $v', null),
      'failed' when u.update != null => (
          'Version $v was not installed. ${u.message}',
          TextButton(onPressed: updater.install, child: const Text('Try again')),
        ),
      _ => ('', null),
    };
    if (title.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: ListTile(
          leading: const Icon(Icons.system_update),
          title: Text(title),
          trailing: trailing,
        ),
      ),
    );
  }
}
