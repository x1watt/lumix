/// A stand-in Lumix for tests and for trying the app without a camera.
///
/// It answers the same requests a camera does (docs/protocol.md), all on
/// one port: `cam.cgi`, the device description, `Browse`, and the files.
/// The app reaches it with the address `<host>:<port>` in Settings.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One file the test camera holds.
class TestFile {
  final String name; // P1000001.JPG
  final List<int> bytes;
  final DateTime taken;
  TestFile(this.name, this.bytes, this.taken);

  String get stem => name.split('.').first.substring(1); // 1000001
  String get ext => name.split('.').last.toUpperCase();
}

class TestCamera {
  final List<TestFile> files;

  /// Phones the camera has accepted. The first [register] of an unknown
  /// id is accepted too, as if its owner pressed yes on the camera, unless
  /// [refuseNew] is set.
  final Set<String> accepted = {};
  bool refuseNew;

  /// Requests seen, for tests.
  final List<String> requests = [];

  HttpServer? _server;
  String mode = 'rec';

  TestCamera(this.files, {this.refuseNew = false});

  int get port => _server!.port;

  /// Files from a folder (JPG, RW2, MP4), sorted by name.
  static Future<TestCamera> fromFolder(String path) async {
    final files = <TestFile>[];
    final list = await Directory(path).list().where((e) => e is File).cast<File>().toList();
    list.sort((a, b) => a.path.compareTo(b.path));
    var n = 1000001;
    for (final f in list) {
      final ext = f.path.split('.').last.toUpperCase();
      if (!['JPG', 'JPEG', 'RW2', 'MP4'].contains(ext)) continue;
      files.add(TestFile('P${n++}.${ext == 'JPEG' ? 'JPG' : ext}', await f.readAsBytes(), await f.lastModified()));
    }
    return TestCamera(files);
  }

  Future<void> start({String host = '127.0.0.1', int port = 0}) async {
    _server = await HttpServer.bind(host, port);
    _server!.listen(_handle);
  }

  Future<void> stop() async => _server?.close(force: true);

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    requests.add('${req.method} $path${req.uri.query.isEmpty ? '' : '?${req.uri.query}'}');
    final res = req.response;
    try {
      if (path == '/cam.cgi') {
        res.headers.contentType = ContentType('text', 'xml', charset: 'utf-8');
        res.write(_cam(req.uri.queryParameters));
      } else if (path == '/Server0/ddd') {
        res.headers.contentType = ContentType('text', 'xml', charset: 'utf-8');
        res.write(_description);
      } else if (path == '/Server0/CDS_control' && req.method == 'POST') {
        final body = await utf8.decoder.bind(req).join();
        if (mode != 'play') {
          res.statusCode = 500;
          res.write('not in playback');
        } else {
          res.headers.contentType = ContentType('text', 'xml', charset: 'utf-8');
          res.write(_browse(body, req.requestedUri));
        }
      } else if (path.startsWith('/DO') || path.startsWith('/DT') || path.startsWith('/DL')) {
        final f = _file(path.substring(3));
        if (f == null) {
          res.statusCode = 404;
        } else {
          res.headers.contentType = ContentType.binary;
          res.headers.contentLength = f.bytes.length;
          res.add(f.bytes); // thumbnail and screen copy are the same bytes; tests only
        }
      } else {
        res.statusCode = 404;
      }
    } finally {
      await res.close();
    }
  }

  TestFile? _file(String rest) {
    final stem = rest.split('.').first;
    final ext = rest.split('.').length > 1 ? rest.split('.').last.toUpperCase() : '';
    for (final f in files) {
      if (f.stem == stem && f.ext == ext) return f;
    }
    return null;
  }

  String _cam(Map<String, String> q) {
    String reply(String result, [String extra = '']) =>
        '<?xml version="1.0" encoding="UTF-8"?><camrply><result>$result</result>$extra</camrply>';
    switch (q['mode']) {
      case 'accctrl':
        final id = q['value'] ?? '';
        if (accepted.contains(id)) return reply('ok');
        if (refuseNew) return reply('err_reject');
        accepted.add(id);
        return reply('ok');
      case 'camcmd':
        if (q['value'] == 'playmode') mode = 'play';
        if (q['value'] == 'recmode') mode = 'rec';
        return reply('ok');
      case 'getstate':
        return reply('ok',
            '<state><batt>3/3</batt><cammode>$mode</cammode><sdcardstatus>write_enable</sdcardstatus></state>');
      default:
        return reply('err_param');
    }
  }

  static const _description = '<?xml version="1.0"?>'
      '<root xmlns="urn:schemas-upnp-org:device-1-0"><device>'
      '<friendlyName>Test Lumix</friendlyName><serviceList><service>'
      '<serviceType>urn:schemas-upnp-org:service:ContentDirectory:1</serviceType>'
      '<controlURL>/Server0/CDS_control</controlURL>'
      '</service></serviceList></device></root>';

  String _browse(String body, Uri requested) {
    int field(String name) =>
        int.tryParse(RegExp('<$name>(\\d+)</$name>').firstMatch(body)?.group(1) ?? '') ?? 0;
    final start = field('StartingIndex');
    final count = field('RequestedCount');
    final page = files.skip(start).take(count == 0 ? files.length : count).toList();
    final base = 'http://${requested.host}:${requested.port}';
    final items = StringBuffer();
    for (final f in page) {
      final isVideo = f.ext == 'MP4';
      final mime = isVideo ? 'video/mp4' : (f.ext == 'RW2' ? 'image/x-panasonic-rw2' : 'image/jpeg');
      final cls = isVideo ? 'object.item.videoItem' : 'object.item.imageItem.photo';
      items.write('<item id="${f.stem}" parentID="0" restricted="1">'
          '<dc:title>${f.name}</dc:title><upnp:class>$cls</upnp:class>'
          '<dc:date>${f.taken.toIso8601String().split('.').first}</dc:date>'
          '<res protocolInfo="http-get:*:$mime:DLNA.ORG_PN=JPEG_LRG" size="${f.bytes.length}">$base/DO${f.stem}.${f.ext}</res>'
          '<res protocolInfo="http-get:*:image/jpeg:DLNA.ORG_PN=JPEG_MED">$base/DL${f.stem}.${f.ext}</res>'
          '<res protocolInfo="http-get:*:image/jpeg:DLNA.ORG_PN=JPEG_TN">$base/DT${f.stem}.${f.ext}</res>'
          '</item>');
    }
    final didl = '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/" '
        'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">$items</DIDL-Lite>';
    final escaped = const HtmlEscape(HtmlEscapeMode.element).convert(didl);
    return '<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
        '<s:Body><u:BrowseResponse xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1">'
        '<Result>$escaped</Result><NumberReturned>${page.length}</NumberReturned>'
        '<TotalMatches>${files.length}</TotalMatches><UpdateID>1</UpdateID>'
        '</u:BrowseResponse></s:Body></s:Envelope>';
  }
}
