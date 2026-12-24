import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../lumix/image_loader.dart';
import '../lumix/models.dart';

/// A picture from the camera, shown as soon as it is fetched and kept on
/// screen while a better one loads. Nothing (the background) until then.
class CameraImage extends StatefulWidget {
  final Uri? url;
  final CameraImageLoader loader;
  final BoxFit fit;
  final int? cacheWidth;
  final Widget? placeholder;

  const CameraImage(
      {super.key, required this.url, required this.loader, this.fit = BoxFit.contain, this.cacheWidth, this.placeholder});

  @override
  State<CameraImage> createState() => _CameraImageState();
}

class _CameraImageState extends State<CameraImage> {
  Uint8List? _bytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CameraImage old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) {
      _bytes = null;
      _failed = false;
      _load();
    }
  }

  void _load() {
    final url = widget.url;
    if (url == null) return;
    final hit = widget.loader.peek(url);
    if (hit != null) {
      _bytes = hit;
      return;
    }
    widget.loader.get(url).then((b) {
      if (mounted && widget.url == url) setState(() => _bytes = b);
    }, onError: (_) {
      if (mounted && widget.url == url) setState(() => _failed = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final b = _bytes;
    if (b != null) {
      return Image.memory(b,
          fit: widget.fit,
          cacheWidth: widget.cacheWidth,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const Center(child: Icon(Icons.broken_image_outlined)));
    }
    if (_failed || widget.url == null) {
      return widget.placeholder ?? const Center(child: Icon(Icons.image_not_supported_outlined));
    }
    return widget.placeholder ?? const SizedBox.shrink();
  }
}

/// One photo full screen; swipe for the next, pinch to zoom.
class PhotoViewer extends StatefulWidget {
  final List<LumixItem> items;
  final int initial;
  final CameraImageLoader thumbs;
  final CameraImageLoader previews;
  final ValueNotifier<Set<String>> selected;
  final void Function(LumixItem) onToggle;
  final bool Function(LumixItem) isSaved;

  const PhotoViewer({
    super.key,
    required this.items,
    required this.initial,
    required this.thumbs,
    required this.previews,
    required this.selected,
    required this.onToggle,
    required this.isSaved,
  });

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  late final PageController _pages = PageController(initialPage: widget.initial);
  late int _index = widget.initial;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.items[_index];
    final width = (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round();
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(item.title),
            Text(_details(item), style: const TextStyle(fontSize: 12, color: Colors.white70)),
          ],
        ),
        actions: [
          ValueListenableBuilder<Set<String>>(
            valueListenable: widget.selected,
            builder: (_, selected, _) {
              final on = selected.contains(item.id);
              return IconButton(
                tooltip: on ? 'Selected for download' : 'Select for download',
                icon: Icon(on ? Icons.check_circle : Icons.radio_button_unchecked),
                onPressed: () => widget.onToggle(item),
              );
            },
          ),
        ],
      ),
      body: PageView.builder(
        controller: _pages,
        itemCount: widget.items.length,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (_, i) {
          final it = widget.items[i];
          final thumb = CameraImage(url: it.thumbnail, loader: widget.thumbs);
          final big = it.viewable;
          return InteractiveViewer(
            maxScale: 6,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // The thumbnail at once, the screen copy over it when it arrives.
                thumb,
                if (big != null && big != it.thumbnail)
                  CameraImage(
                    key: ValueKey(big),
                    url: big,
                    loader: widget.previews,
                    cacheWidth: width * 2,
                    placeholder: const Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)),
                      ),
                    ),
                  ),
                if (it.kind == 'video')
                  const Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('Video: download it to play it.', style: TextStyle(color: Colors.white70)),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  String _details(LumixItem i) {
    final parts = <String>[
      '${_index + 1} of ${widget.items.length}',
      if (i.taken != null) _date(i.taken!),
      if (i.size > 0) '${(i.size / (1024 * 1024)).toStringAsFixed(1)} MB',
      if (widget.isSaved(i)) 'saved',
    ];
    return parts.join(' · ');
  }

  static String _date(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }
}
