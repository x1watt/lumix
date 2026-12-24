/// Fetches thumbnails and screen copies from the camera, a few at a time.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'camera.dart';
import 'models.dart';

/// The camera is a small server: asked for forty thumbnails at once it
/// stalls. This asks for [parallel] at a time, the most recently wanted
/// first (what is on screen now, not what was scrolled past), and keeps
/// the last [maxEntries] in memory.
class CameraImageLoader {
  final LumixCamera camera;
  final int parallel;
  final int maxEntries;

  final _cache = <Uri, Uint8List>{}; // in the order fetched
  final _pending = <Uri, Completer<Uint8List>>{};
  final _queue = <Uri>[];
  int _running = 0;
  bool _closed = false;

  CameraImageLoader(this.camera, {this.parallel = 2, this.maxEntries = 3000});

  /// Already fetched, or null.
  Uint8List? peek(Uri url) => _cache[url];

  Future<Uint8List> get(Uri url) {
    final hit = _cache[url];
    if (hit != null) return Future.value(hit);
    final waiting = _pending[url];
    if (waiting != null) {
      // Wanted again: move it to the front.
      if (_queue.remove(url)) _queue.add(url);
      return waiting.future;
    }
    final c = Completer<Uint8List>();
    c.future.ignore(); // a tile scrolled away leaves nobody listening
    _pending[url] = c;
    _queue.add(url);
    _pump();
    return c.future;
  }

  void _pump() {
    while (!_closed && _running < parallel && _queue.isNotEmpty) {
      final url = _queue.removeLast();
      _running++;
      _fetch(url).then((bytes) {
        _cache[url] = bytes;
        while (_cache.length > maxEntries) {
          _cache.remove(_cache.keys.first);
        }
        _pending.remove(url)?.complete(bytes);
      }, onError: (Object e) {
        _pending.remove(url)?.completeError(e);
      }).whenComplete(() {
        _running--;
        _pump();
      });
    }
  }

  Future<Uint8List> _fetch(Uri url) async {
    final req = await camera.http.getUrl(url).timeout(camera.timeout);
    final res = await req.close().timeout(camera.timeout);
    if (res.statusCode != 200) {
      await res.drain<void>();
      throw LumixException('HTTP ${res.statusCode} from ${url.path}');
    }
    final out = BytesBuilder(copy: false);
    await for (final chunk in res.timeout(const Duration(seconds: 20))) {
      out.add(chunk);
    }
    return out.takeBytes();
  }

  /// Stops asking; what waits fails.
  void close() {
    _closed = true;
    _queue.clear();
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(const SocketException('closed'));
    }
    _pending.clear();
  }
}
