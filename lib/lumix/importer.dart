/// Copies what is new on the card to this device, once.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'camera.dart';
import 'media_server.dart';
import 'models.dart';

/// Which files to take.
class ImportFilter {
  final bool jpeg;
  final bool raw;
  final bool video;
  const ImportFilter({this.jpeg = true, this.raw = true, this.video = false});

  bool takes(LumixItem i) {
    if (i.kind == 'video') return video;
    if (i.isRaw) return raw;
    if (i.kind == 'image') return jpeg;
    return false;
  }

  Map<String, Object> toJson() => {'jpeg': jpeg, 'raw': raw, 'video': video};
  factory ImportFilter.fromJson(Map<String, dynamic> j) =>
      ImportFilter(jpeg: j['jpeg'] != false, raw: j['raw'] != false, video: j['video'] == true);
}

/// The files already imported, by [LumixItem.ledgerKey]. Kept as a small
/// JSON list next to the app's settings; written after every file, so an
/// import cut short never takes a file twice.
class ImportLedger {
  final File file;
  final Set<String> _keys = {};

  ImportLedger(this.file);

  Future<void> load() async {
    if (!await file.exists()) return;
    try {
      final list = jsonDecode(await file.readAsString()) as List;
      _keys.addAll(list.cast<String>());
    } catch (_) {
      // A damaged ledger means files may be offered again; never a crash.
    }
  }

  bool has(LumixItem i) => _keys.contains(i.ledgerKey);
  int get length => _keys.length;

  Future<void> add(LumixItem i) async {
    _keys.add(i.ledgerKey);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(_keys.toList()));
    await tmp.rename(file.path);
  }

  Future<void> clear() async {
    _keys.clear();
    if (await file.exists()) await file.delete();
  }
}

/// Hands a downloaded file to where photos are kept (the gallery on
/// Android, a folder on a desktop). Returns where it went, for the screen.
typedef PhotoSaver = Future<String> Function(File downloaded, LumixItem item);

/// How an import is going.
class ImportProgress {
  final String stage; // connecting, listing, downloading, done, failed
  final int done;
  final int total;
  final LumixItem? current;
  final int bytes;
  final int currentSize;
  final String? message;
  final List<String> saved;

  const ImportProgress(this.stage,
      {this.done = 0,
      this.total = 0,
      this.current,
      this.bytes = 0,
      this.currentSize = 0,
      this.message,
      this.saved = const []});
}

/// One import: connect, list, download what is new.
class LumixImporter {
  final LumixCamera camera;
  final ImportLedger ledger;
  final PhotoSaver save;
  final Directory workDir;
  final String phoneId;
  final String phoneName;
  final ImportFilter filter;

  bool _cancel = false;

  LumixImporter({
    required this.camera,
    required this.ledger,
    required this.save,
    required this.workDir,
    required this.phoneId,
    required this.phoneName,
    this.filter = const ImportFilter(),
  });

  void cancel() => _cancel = true;

  /// Asks the camera to accept this phone and to show its card.
  Future<void> connect() async {
    await camera.register(phoneId, phoneName);
    await camera.playMode();
  }

  /// Runs the import of everything new, reporting each step. Ends with
  /// `done` or `failed`.
  Stream<ImportProgress> run() async* {
    _cancel = false;
    final saved = <String>[];
    try {
      yield const ImportProgress('connecting');
      await connect();

      yield const ImportProgress('listing');
      final all = await LumixMediaServer(camera).listAll();
      final todo = all.where((i) => filter.takes(i) && !ledger.has(i)).toList();
      camera.log?.call('${all.length} files on the card, ${todo.length} new to import');
      await for (final e in _copy(todo, saved)) {
        yield e;
      }
    } catch (e) {
      camera.log?.call('failed: $e');
      yield ImportProgress('failed', message: plainError(e), saved: saved);
    }
  }

  /// Copies exactly [items] (chosen by hand), whether or not they were
  /// imported before. The camera must be connected ([connect]).
  Stream<ImportProgress> download(List<LumixItem> items) async* {
    _cancel = false;
    final saved = <String>[];
    try {
      await for (final e in _copy(items, saved)) {
        yield e;
      }
    } catch (e) {
      camera.log?.call('failed: $e');
      yield ImportProgress('failed', message: plainError(e), saved: saved);
    }
  }

  Stream<ImportProgress> _copy(List<LumixItem> todo, List<String> saved) async* {
    for (var n = 0; n < todo.length; n++) {
      if (_cancel) {
        yield ImportProgress('done', done: n, total: todo.length, message: 'Stopped.', saved: saved);
        return;
      }
      final item = todo[n];
      final part = File(p.join(workDir.path, '${item.title}.part'));
      try {
        await for (final got in _download(item, part)) {
          yield ImportProgress('downloading',
              done: n, total: todo.length, current: item, bytes: got, currentSize: item.size, saved: saved);
        }
        final where = await save(part, item);
        await ledger.add(item);
        saved.add(where);
      } on LumixException catch (e) {
        if (!_cancel) rethrow;
        camera.log?.call('stopped: ${e.message}');
      } finally {
        if (await part.exists()) await part.delete();
      }
    }
    yield ImportProgress('done',
        done: todo.length,
        total: todo.length,
        saved: saved,
        message: _cancel
            ? 'Stopped.'
            : todo.isEmpty
                ? 'Nothing new on the camera.'
                : null);
  }

  /// Streams one file to [part], reporting the bytes so far. The size is
  /// checked against what the server announced when it announced one.
  Stream<int> _download(LumixItem item, File part) async* {
    camera.log?.call('> GET ${item.original.path}');
    final req = await camera.http.getUrl(item.original).timeout(camera.timeout);
    final res = await req.close().timeout(camera.timeout);
    if (res.statusCode != 200) {
      await res.drain<void>();
      throw LumixException('The camera answered HTTP ${res.statusCode} for ${item.title}.');
    }
    final sink = part.openWrite();
    var got = 0;
    var lastReport = 0;
    try {
      // A stalled camera (gone out of range) ends the import, not the app.
      await for (final chunk in res.timeout(const Duration(seconds: 20))) {
        if (_cancel) throw LumixException('Stopped.');
        sink.add(chunk);
        got += chunk.length;
        if (got - lastReport >= 256 * 1024) {
          lastReport = got;
          yield got;
        }
      }
    } finally {
      await sink.close();
    }
    if (item.size > 0 && got != item.size) {
      throw LumixException('${item.title} arrived with $got of ${item.size} bytes.');
    }
    camera.log?.call('< ${item.title}: $got bytes');
    yield got;
  }

  /// An error in words for the screen.
  static String plainError(Object e) {
    if (e is LumixException) return e.message;
    if (e is TimeoutException || e is SocketException) {
      return 'The camera did not answer. Is Wi-Fi on in the camera, and this device on its network?';
    }
    return e.toString();
  }
}
