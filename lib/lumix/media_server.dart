/// The camera's UPnP media server (ContentDirectory): lists the card.
library;

import 'dart:async';
import 'dart:convert';

import 'package:xml/xml.dart';

import 'camera.dart';
import 'models.dart';

/// Lists every file on the card through UPnP `Browse`.
class LumixMediaServer {
  final LumixCamera camera;

  /// Files per `Browse` page. The camera is slow to build big answers;
  /// Image App asks for small pages.
  final int pageSize;

  Uri? _control;

  LumixMediaServer(this.camera, {this.pageSize = 50});

  void Function(String)? get _log => camera.log;

  /// Finds the ContentDirectory control address from the device
  /// description; falls back to the usual one.
  Future<Uri> control() async {
    if (_control != null) return _control!;
    final desc = camera.address.defaultDescription;
    try {
      final xml = XmlDocument.parse(await camera.getText(desc));
      for (final s in xml.findAllElements('service', namespace: '*')) {
        final type = s.findElements('serviceType', namespace: '*').firstOrNull?.innerText ?? '';
        if (!type.contains('ContentDirectory')) continue;
        final url = s.findElements('controlURL', namespace: '*').firstOrNull?.innerText.trim();
        if (url != null && url.isNotEmpty) {
          _control = desc.resolve(url);
          _log?.call('media server: ${_control!.path}');
          return _control!;
        }
      }
    } catch (e) {
      _log?.call('no device description ($e); using the usual address');
    }
    return _control = camera.address.defaultBrowse;
  }

  /// Every file on the card, newest last as the camera orders them.
  /// Containers (folders) are walked, three levels deep at most.
  /// [onPage] gets each page as it arrives, for a list that fills while
  /// the camera is still answering.
  Future<List<LumixItem>> listAll({void Function(List<LumixItem> page)? onPage}) async {
    final out = <LumixItem>[];
    // Just switched to playback, the media server takes a moment to answer:
    // the first page is asked a few times before giving up.
    for (var attempt = 1;; attempt++) {
      try {
        final first = await browse('0', 0, pageSize);
        await _walk('0', out, 0, onPage, first);
        return out;
      } catch (e) {
        if (out.isNotEmpty || attempt >= 5) rethrow;
        _log?.call('media server not ready ($e), asking again');
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
  }

  Future<void> _walk(
      String objectId, List<LumixItem> out, int depth, void Function(List<LumixItem>)? onPage,
      [BrowsePage? first]) async {
    var start = 0;
    while (true) {
      final page = start == 0 && first != null ? first : await browse(objectId, start, pageSize);
      out.addAll(page.items);
      if (page.items.isNotEmpty) onPage?.call(page.items);
      if (depth < 3) {
        for (final c in page.containers) {
          await _walk(c, out, depth + 1, onPage);
        }
      }
      start += page.returned;
      if (page.returned == 0 || start >= page.total) break;
    }
  }

  /// One `Browse` page.
  Future<BrowsePage> browse(String objectId, int start, int count) async {
    final url = await control();
    final body = '<?xml version="1.0" encoding="utf-8"?>'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
        's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>'
        '<u:Browse xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1" '
        'xmlns:pana="urn:schemas-panasonic-com:pana">'
        '<ObjectID>${_esc(objectId)}</ObjectID>'
        '<BrowseFlag>BrowseDirectChildren</BrowseFlag>'
        '<Filter>*</Filter>'
        '<StartingIndex>$start</StartingIndex>'
        '<RequestedCount>$count</RequestedCount>'
        '<SortCriteria></SortCriteria>'
        // Image App names itself; some models answer only to it.
        '<pana:X_FromCP>LumixLink2.0</pana:X_FromCP>'
        '</u:Browse></s:Body></s:Envelope>';
    _log?.call('> Browse $objectId from $start');
    final req = await camera.post(url, utf8.encode(body), const {
      'Content-Type': 'text/xml; charset="utf-8"',
      'SOAPACTION': '"urn:schemas-upnp-org:service:ContentDirectory:1#Browse"',
    });
    final res = await req.close().timeout(camera.timeout);
    final text = await res.transform(utf8.decoder).join().timeout(camera.timeout);
    if (res.statusCode != 200) {
      _log?.call('< HTTP ${res.statusCode}: ${text.length > 300 ? text.substring(0, 300) : text}');
      throw LumixException('The media server answered HTTP ${res.statusCode}.');
    }
    final page = parseBrowse(text);
    _log?.call('< ${page.returned} of ${page.total} (${page.items.length} files, ${page.containers.length} folders)');
    return page;
  }

  static String _esc(String s) =>
      s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

  /// Reads a `BrowseResponse`: the counts and the DIDL-Lite inside `Result`,
  /// which is XML escaped as text.
  static BrowsePage parseBrowse(String soap) {
    final env = XmlDocument.parse(soap);
    String field(String name) => env.findAllElements(name, namespace: '*').firstOrNull?.innerText.trim() ?? '';
    final returned = int.tryParse(field('NumberReturned')) ?? 0;
    final total = int.tryParse(field('TotalMatches')) ?? 0;
    final didlText = field('Result');
    final items = <LumixItem>[];
    final containers = <String>[];
    if (didlText.isNotEmpty) {
      final didl = XmlDocument.parse(didlText);
      for (final c in didl.findAllElements('container', namespace: '*')) {
        final id = c.getAttribute('id');
        if (id != null) containers.add(id);
      }
      for (final it in didl.findAllElements('item', namespace: '*')) {
        final item = parseItem(it);
        if (item != null) items.add(item);
      }
    }
    return BrowsePage(returned, total, items, containers);
  }

  /// One `<item>`. A Lumix lists several `<res>` per file: the original
  /// (`DO…`), a screen-sized copy (`DL…`) and a thumbnail (`DT…`). The
  /// original is the one that is not a thumbnail or a screen copy, and
  /// failing a name to go by, the biggest.
  static LumixItem? parseItem(XmlElement it) {
    final id = it.getAttribute('id') ?? '';
    // dc:title, upnp:class, dc:date: matched by local name, whatever prefix.
    final title = it.findAllElements('title', namespace: '*').firstOrNull?.innerText.trim() ?? '';
    final cls = it.findAllElements('class', namespace: '*').firstOrNull?.innerText ?? '';
    final kind = cls.contains('imageItem')
        ? 'image'
        : cls.contains('videoItem')
            ? 'video'
            : 'other';
    final dateText = it.findAllElements('date', namespace: '*').firstOrNull?.innerText.trim();

    final res = <_Res>[];
    for (final r in it.findElements('res', namespace: '*')) {
      final url = Uri.tryParse(r.innerText.trim());
      if (url == null || !url.hasScheme) continue;
      final info = r.getAttribute('protocolInfo') ?? '';
      final parts = info.split(':');
      final mime = parts.length > 2 ? parts[2] : '';
      final size = int.tryParse(r.getAttribute('size') ?? '') ?? 0;
      res.add(_Res(url, mime, size, info));
    }
    if (res.isEmpty) return null;

    bool isThumb(_Res r) {
      final name = r.url.pathSegments.isEmpty ? '' : r.url.pathSegments.last.toUpperCase();
      return r.info.contains('_TN') || r.info.contains('_SM') || name.startsWith('DT');
    }

    bool isScreen(_Res r) {
      final name = r.url.pathSegments.isEmpty ? '' : r.url.pathSegments.last.toUpperCase();
      return name.startsWith('DL') || r.info.contains('JPEG_MED');
    }

    final byName = res.where((r) {
      final name = r.url.pathSegments.isEmpty ? '' : r.url.pathSegments.last.toUpperCase();
      return name.startsWith('DO');
    }).toList();
    final full = byName.isNotEmpty
        ? byName.first
        : (res.where((r) => !isThumb(r) && !isScreen(r)).toList()..sort((a, b) => b.size.compareTo(a.size)))
                .firstOrNull ??
            (res.toList()..sort((a, b) => b.size.compareTo(a.size))).first;
    final thumb = res.where(isThumb).firstOrNull;
    final screen = res.where((r) => isScreen(r) && !isThumb(r) && r != full).firstOrNull;

    final name = title.isNotEmpty ? title : full.url.pathSegments.last;
    return LumixItem(
      id: id,
      title: name,
      kind: kind,
      original: full.url,
      size: full.size,
      mime: full.mime.isNotEmpty ? full.mime : _mimeFor(name),
      thumbnail: thumb?.url,
      preview: screen?.url,
      taken: dateText == null ? null : DateTime.tryParse(dateText),
    );
  }

  static String _mimeFor(String name) {
    final n = name.toLowerCase();
    if (n.endsWith('.jpg') || n.endsWith('.jpeg')) return 'image/jpeg';
    if (n.endsWith('.rw2')) return 'image/x-panasonic-rw2';
    if (n.endsWith('.mp4')) return 'video/mp4';
    if (n.endsWith('.mts')) return 'video/mp2t';
    return 'application/octet-stream';
  }
}

class _Res {
  final Uri url;
  final String mime;
  final int size;
  final String info;
  _Res(this.url, this.mime, this.size, this.info);
}

/// One `Browse` answer.
class BrowsePage {
  final int returned;
  final int total;
  final List<LumixItem> items;
  final List<String> containers;
  BrowsePage(this.returned, this.total, this.items, this.containers);
}
