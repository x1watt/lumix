import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../camera_link.dart';
import '../lumix/image_loader.dart';
import '../lumix/importer.dart';
import '../lumix/media_server.dart';
import '../lumix/models.dart';
import 'photo_viewer.dart';

/// The card as a grid of thumbnails: tap a photo to look at it, tap its
/// circle to choose it, then download what was chosen.
class BrowseScreen extends StatefulWidget {
  final AppState state;
  const BrowseScreen(this.state, {super.key});

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> {
  AppState get st => widget.state;

  CameraLink? _link;
  LumixImporter? _importer;
  CameraImageLoader? _thumbs;
  CameraImageLoader? _previews;

  final List<LumixItem> _items = [];
  String _stage = 'connecting'; // connecting, listing, ready, failed
  String? _error;

  /// Chosen files, by id. Shared with the viewer.
  final ValueNotifier<Set<String>> _selected = ValueNotifier(const {});

  StreamSubscription<ImportProgress>? _sub;
  ImportProgress? _progress;
  bool _closed = false;

  bool get _downloading => _sub != null;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    setState(() {
      _stage = 'connecting';
      _error = null;
      _items.clear();
    });
    st.addLog('--- browse');
    try {
      final link = await CameraLink.open(st);
      if (_closed) {
        await link.close();
        return;
      }
      _link = link;
      _importer = link.importer(st);
      _thumbs = CameraImageLoader(link.camera);
      _previews = CameraImageLoader(link.camera, parallel: 1, maxEntries: 6);
      await _importer!.connect();
      if (_closed) return;
      setState(() => _stage = 'listing');
      await LumixMediaServer(link.camera).listAll(onPage: (page) {
        if (!_closed) setState(() => _items.addAll(page));
      });
      if (!_closed) setState(() => _stage = 'ready');
    } catch (e) {
      st.addLog('failed: $e');
      if (!_closed) {
        setState(() {
          _stage = 'failed';
          _error = LumixImporter.plainError(e);
        });
      }
    }
  }

  @override
  void dispose() {
    _closed = true;
    _sub?.cancel();
    _importer?.cancel();
    _thumbs?.close();
    _previews?.close();
    _link?.close();
    _selected.dispose();
    super.dispose();
  }

  void _toggle(LumixItem i) {
    final next = {..._selected.value};
    if (!next.remove(i.id)) next.add(i.id);
    _selected.value = next;
  }

  void _select(Iterable<LumixItem> items) => _selected.value = {for (final i in items) i.id};

  void _download() {
    final chosen = _items.where((i) => _selected.value.contains(i.id)).toList();
    if (chosen.isEmpty || _importer == null) return;
    setState(() => _progress = ImportProgress('downloading', total: chosen.length));
    _sub = _importer!.download(chosen).listen((p) {
      if (_closed) return;
      // What is saved leaves the selection; its tile shows the saved mark.
      final left = {..._selected.value}..removeAll(chosen.take(p.saved.length).map((i) => i.id));
      if (left.length != _selected.value.length) _selected.value = left;
      setState(() => _progress = p);
    }, onDone: () {
      if (_closed) return;
      setState(() => _sub = null);
    });
  }

  void _view(int index) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PhotoViewer(
        items: _items,
        initial: index,
        thumbs: _thumbs!,
        previews: _previews!,
        selected: _selected,
        onToggle: _toggle,
        isSaved: st.ledger.has,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Photos on the camera'),
            Text(_subtitle, style: theme.textTheme.bodySmall),
          ],
        ),
        actions: [
          if (_items.isNotEmpty && !_downloading)
            PopupMenuButton<String>(
              onSelected: (v) => switch (v) {
                'new' => _select(_items.where((i) => !st.ledger.has(i))),
                'all' => _select(_items),
                _ => _select(const []),
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'new', child: Text('Select not yet saved')),
                PopupMenuItem(value: 'all', child: Text('Select all')),
                PopupMenuItem(value: 'none', child: Text('Clear selection')),
              ],
            ),
        ],
      ),
      body: Column(
        children: [
          if (_stage == 'connecting' || _stage == 'listing') const LinearProgressIndicator(),
          Expanded(child: _body(theme)),
        ],
      ),
      bottomNavigationBar: _bottom(theme),
    );
  }

  String get _subtitle => switch (_stage) {
        'connecting' => 'Connecting to the camera',
        'listing' => 'Reading the card, ${_items.length} so far',
        'failed' => 'Not connected',
        _ => '${_items.length} ${_items.length == 1 ? 'file' : 'files'}',
      };

  Widget _body(ThemeData theme) {
    if (_stage == 'failed' && _items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error ?? '', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: _open, child: const Text('Try again')),
            ],
          ),
        ),
      );
    }
    if (_stage == 'ready' && _items.isEmpty) {
      return const Center(child: Text('The card is empty.'));
    }
    return ValueListenableBuilder<Set<String>>(
      valueListenable: _selected,
      builder: (_, selected, _) => GridView.builder(
        padding: const EdgeInsets.all(2),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 140, mainAxisSpacing: 2, crossAxisSpacing: 2),
        itemCount: _items.length,
        itemBuilder: (_, i) {
          final item = _items[i];
          return _Tile(
            key: ValueKey(item.id),
            item: item,
            thumbs: _thumbs!,
            selected: selected.contains(item.id),
            saved: st.ledger.has(item),
            onTap: () => _view(i),
            onToggle: _downloading ? null : () => _toggle(item),
          );
        },
      ),
    );
  }

  Widget? _bottom(ThemeData theme) {
    final p = _progress;
    if (_downloading && p != null) {
      final file = p.currentSize > 0 ? (p.bytes / p.currentSize).clamp(0.0, 1.0) : 0.0;
      return _Bar(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                      'Downloading ${(p.done + 1).clamp(1, p.total)} of ${p.total}  ${p.current?.title ?? ''}'),
                ),
                TextButton(onPressed: _importer?.cancel, child: const Text('Stop')),
              ],
            ),
            LinearProgressIndicator(value: p.total == 0 ? null : (p.done + file) / p.total),
          ],
        ),
      );
    }
    return ValueListenableBuilder<Set<String>>(
      valueListenable: _selected,
      builder: (_, selected, _) {
        if (selected.isEmpty) {
          if (p == null || (p.stage != 'done' && p.stage != 'failed')) return const SizedBox.shrink();
          final n = p.saved.length;
          final text = p.stage == 'failed'
              ? '${p.message ?? 'Download failed.'}${n > 0 ? ' $n saved before.' : ''}'
              : '${p.message == null ? '' : '${p.message} '}$n ${n == 1 ? 'file' : 'files'} saved to ${st.settings.destination}.';
          return _Bar(
            color: p.stage == 'failed' ? theme.colorScheme.errorContainer : null,
            child: Text(text),
          );
        }
        final chosen = _items.where((i) => selected.contains(i.id));
        final bytes = chosen.fold<int>(0, (a, i) => a + i.size);
        final n = selected.length;
        return _Bar(
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            icon: const Icon(Icons.download),
            label: Text('Download $n ${n == 1 ? 'file' : 'files'}${bytes > 0 ? ' (${_size(bytes)})' : ''}'),
            onPressed: _download,
          ),
        );
      },
    );
  }

  static String _size(int b) => b >= 1024 * 1024 * 1024
      ? '${(b / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB'
      : '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
}

class _Bar extends StatelessWidget {
  final Widget child;
  final Color? color;
  const _Bar({required this.child, this.color});

  @override
  Widget build(BuildContext context) => Material(
        color: color ?? Theme.of(context).colorScheme.surfaceContainer,
        child: SafeArea(
          top: false,
          child: Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 10), child: child),
        ),
      );
}

class _Tile extends StatelessWidget {
  final LumixItem item;
  final CameraImageLoader thumbs;
  final bool selected;
  final bool saved;
  final VoidCallback onTap;
  final VoidCallback? onToggle;

  const _Tile({
    super.key,
    required this.item,
    required this.thumbs,
    required this.selected,
    required this.saved,
    required this.onTap,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      onLongPress: onToggle,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: scheme.surfaceContainerHighest),
          CameraImage(url: item.thumbnail, loader: thumbs, fit: BoxFit.cover, cacheWidth: 280),
          if (selected) ColoredBox(color: scheme.primary.withValues(alpha: 0.35)),
          // What it is, bottom left.
          Positioned(
            left: 4,
            bottom: 4,
            child: Row(
              children: [
                if (saved) const _Badge(icon: Icons.download_done, tooltip: 'Saved on this phone'),
                if (item.kind == 'video') const _Badge(icon: Icons.videocam, tooltip: 'Video'),
                if (item.isRaw) const _Badge(text: 'RAW'),
              ],
            ),
          ),
          // The circle that chooses it, top right; a generous target.
          Positioned(
            top: 0,
            right: 0,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onToggle,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 6, 14),
                child: Semantics(
                  label: selected ? 'Selected' : 'Select',
                  button: true,
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: selected ? scheme.primary : Colors.black38,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: selected ? Icon(Icons.check, size: 16, color: scheme.onPrimary) : null,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final IconData? icon;
  final String? text;
  final String? tooltip;
  const _Badge({this.icon, this.text, this.tooltip});

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(right: 3),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
        child: icon != null
            ? Icon(icon, size: 14, color: Colors.white, semanticLabel: tooltip)
            : Text(text!, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600)),
      );
}
