import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../lumix/camera.dart';
import '../lumix/importer.dart';
import '../platform/device.dart';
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
  void dispose() {
    _sub?.cancel();
    _importer?.cancel();
    super.dispose();
  }

  /// The Wi-Fi list; true when a camera network was chosen.
  Future<bool> _pickCamera() async {
    final picked = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => WifiPicker(st)));
    if (mounted) setState(() {});
    return picked == true;
  }

  /// The camera card: choose a camera, then import straight away.
  Future<void> _chooseAndImport() async {
    if (await _pickCamera() && mounted) await _import();
  }

  Future<void> _import() async {
    final s0 = st.settings;
    // No camera chosen yet (and no test address): the Wi-Fi list first.
    if (Device.isAndroid && s0.ssid.isEmpty && s0.address.trim().isEmpty) {
      if (!await _pickCamera() || !mounted) return;
    }
    setState(() {
      _progress = const ImportProgress('connecting');
      _wifiNote = null;
    });
    final s = st.settings;
    st.addLog('--- import');
    // The test camera is on the home network: no camera Wi-Fi to join.
    final testAddress = s.address.trim().isNotEmpty;
    if (!testAddress) {
      final ok = s.ssid.isNotEmpty ? await Device.joinCamera(s.ssid, s.password) : await Device.useCurrentWifi();
      if (!mounted) return;
      if (!ok) {
        setState(() {
          _progress = ImportProgress('failed',
              message: s.ssid.isNotEmpty
                  ? 'Could not join "${s.ssid}". Turn on Wi-Fi in the camera (Wi-Fi > New Connection > Remote Shooting & View) and try again.'
                  : 'This phone is not on a Wi-Fi network. Tap Camera to choose the camera\'s Wi-Fi.');
        });
        return;
      }
      _wifiNote = s.ssid.isNotEmpty ? 'On ${s.ssid}' : 'On the current Wi-Fi';
    }
    final camera = LumixCamera(LumixAddress.parse(s.address), log: st.addLog);
    final importer = LumixImporter(
      camera: camera,
      ledger: st.ledger,
      save: Device.keep,
      workDir: st.workDir,
      phoneId: s.phoneId,
      phoneName: 'Lumix for Android',
      filter: s.filter,
    );
    setState(() => _importer = importer);
    _sub = importer.run().listen((p) {
      if (mounted) setState(() => _progress = p);
    }, onDone: () async {
      camera.close();
      if (!testAddress) await Device.leaveCamera();
      if (mounted) setState(() => _importer = null);
    });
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
        : s.ssid.isNotEmpty
            ? 'Wi-Fi ${s.ssid}'
            : 'Tap to choose the camera\'s Wi-Fi';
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
          Card(
            child: ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Camera'),
              subtitle: Text(cameraLine),
              trailing: const Icon(Icons.wifi_find),
              onTap: _busy ? null : _chooseAndImport,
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
          Text(
            '${st.ledger.length} files imported so far. Photos go to Pictures/Lumix.',
            style: theme.textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          if (_progress != null) _ProgressCard(_progress!, _wifiNote),
          const SizedBox(height: 16),
          const _HowTo(),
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
  const _HowTo();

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
              '1. Press the Wi-Fi button, or open Wi-Fi in the menu, and choose New Connection > Remote Shooting & View.\n'
              '2. Tap Camera above and choose its Wi-Fi from the list (enter the password if the camera shows one).\n'
              '3. The first time, accept the connection on the camera.',
              style: style,
            ),
          ],
        ),
      ),
    );
  }
}
