/// The camera's own HTTP commands (`cam.cgi`), as Panasonic Image App uses
/// them on Lumix models with Wi-Fi (about 2013 onwards). See docs/protocol.md.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:xml/xml.dart';

import 'models.dart';

/// Where the camera answers. A camera's own hotspot always puts it at
/// 192.168.54.1: commands on port 80, the media server on 60606 and the
/// files on 50001. [LumixAddress.parse] also takes `host:port` (the test
/// camera serves everything on one port).
class LumixAddress {
  final String host;
  final int commandPort;
  final int mediaPort;

  const LumixAddress(this.host, {this.commandPort = 80, this.mediaPort = 60606});

  static const camera = LumixAddress('192.168.54.1');

  factory LumixAddress.parse(String text) {
    final t = text.trim();
    if (t.isEmpty) return camera;
    final i = t.lastIndexOf(':');
    if (i > 0) {
      final port = int.tryParse(t.substring(i + 1));
      if (port != null) return LumixAddress(t.substring(0, i), commandPort: port, mediaPort: port);
    }
    return LumixAddress(t);
  }

  Uri command(Map<String, String> query) =>
      Uri(scheme: 'http', host: host, port: commandPort, path: '/cam.cgi', queryParameters: query);

  /// The usual control address of the ContentDirectory service. Discovery
  /// (the device description) is tried first; this is the fallback.
  Uri get defaultBrowse => Uri(scheme: 'http', host: host, port: mediaPort, path: '/Server0/CDS_control');

  /// Where the device description usually is.
  Uri get defaultDescription => Uri(scheme: 'http', host: host, port: mediaPort, path: '/Server0/ddd');

  @override
  String toString() =>
      commandPort == 80 && mediaPort == 60606 ? host : '$host:$commandPort';
}

/// Talks to the camera. Every reply is XML: `<camrply><result>ok</result>…`.
class LumixCamera {
  final LumixAddress address;
  final HttpClient _http;
  final void Function(String line)? log;

  /// How long one command may take. The camera is on the same hotspot, so
  /// anything slower than this means it is not there.
  final Duration timeout;

  LumixCamera(this.address, {HttpClient? http, this.log, this.timeout = const Duration(seconds: 8)})
      : _http = http ?? (HttpClient()..connectionTimeout = const Duration(seconds: 5)) {
    // The headers are written by [get] and [post], spelled as a camera expects.
    _http.userAgent = null;
  }

  /// A GET the way a small embedded server expects it: header names in
  /// their usual capitals (Dart writes them in lower case otherwise), no
  /// offer of compression.
  Future<HttpClientRequest> get(Uri uri) async {
    final req = await _http.getUrl(uri).timeout(timeout);
    _plain(req, uri);
    return req;
  }

  /// A POST with a stated length. Without it Dart sends the body in
  /// chunks, which cameras do not read.
  Future<HttpClientRequest> post(Uri uri, List<int> body, Map<String, String> headers) async {
    final req = await _http.postUrl(uri).timeout(timeout);
    _plain(req, uri);
    headers.forEach((k, v) => req.headers.set(k, v, preserveHeaderCase: true));
    req.headers.set('Content-Length', '${body.length}', preserveHeaderCase: true);
    req.add(body);
    return req;
  }

  static void _plain(HttpClientRequest req, Uri uri) {
    req.headers.removeAll(HttpHeaders.acceptEncodingHeader);
    req.headers.set('Host', uri.port == 80 ? uri.host : '${uri.host}:${uri.port}', preserveHeaderCase: true);
    req.headers.set('User-Agent', 'Lumix/1.0', preserveHeaderCase: true);
    req.headers.set('Accept', '*/*', preserveHeaderCase: true);
  }

  void close() => _http.close(force: true);

  /// Asks the camera to accept this phone. The first time, the camera asks
  /// its owner on its screen; afterwards it answers at once. [id] must stay
  /// the same for this phone, or the camera asks again.
  Future<void> register(String id, String name) async {
    final r = await _cmd({'mode': 'accctrl', 'type': 'req_acc', 'value': id, 'value2': name});
    final result = _result(r);
    // Some models add a word after ok (ok_under_research...); all mean yes.
    if (!result.startsWith('ok')) {
      throw LumixException(result == 'err_reject'
          ? 'The camera refused this phone. Accept the connection on the camera.'
          : 'The camera said "$result" when asked to connect.');
    }
  }

  /// Puts the camera in playback, where its media server lists the card.
  Future<void> playMode() async => _ok(await _cmd({'mode': 'camcmd', 'value': 'playmode'}));

  /// Back to shooting.
  Future<void> recMode() async => _ok(await _cmd({'mode': 'camcmd', 'value': 'recmode'}));

  /// The camera's state: battery, card, mode. Flat map of the elements in
  /// `<state>`; which keys appear depends on the model.
  Future<Map<String, String>> state() async {
    final doc = await _cmd({'mode': 'getstate'});
    _ok(doc);
    final out = <String, String>{};
    final state = doc.findAllElements('state').firstOrNull;
    if (state != null) {
      for (final e in state.childElements) {
        out[e.name.local] = e.innerText.trim();
      }
    }
    return out;
  }

  Future<XmlDocument> _cmd(Map<String, String> query) async {
    final uri = address.command(query);
    log?.call('> ${uri.path}?${uri.query}');
    final body = await getText(uri);
    log?.call('< ${body.trim().replaceAll(RegExp(r'\s+'), ' ')}');
    try {
      return XmlDocument.parse(body);
    } on XmlException {
      // Some models answer a few commands as plain text: `ok,TZ81-1A2B3C,remote`.
      final word = RegExp(r'^\s*([a-z_]+)\s*(,|$)').firstMatch(body)?.group(1);
      if (word != null) return XmlDocument.parse('<camrply><result>$word</result></camrply>');
      throw LumixException('The camera answered something that is not XML.');
    }
  }

  /// A plain GET with the timeout, as text.
  Future<String> getText(Uri uri) async {
    final req = await get(uri);
    final res = await req.close().timeout(timeout);
    final body = await res.transform(utf8.decoder).join().timeout(timeout);
    if (res.statusCode != 200) {
      throw LumixException('HTTP ${res.statusCode} from ${uri.path}');
    }
    return body;
  }

  /// The client, for the media server and downloads.
  HttpClient get http => _http;

  static String _result(XmlDocument doc) =>
      doc.findAllElements('result').firstOrNull?.innerText.trim() ?? '';

  static void _ok(XmlDocument doc) {
    final r = _result(doc);
    if (!r.startsWith('ok')) throw LumixException('The camera said "$r".');
  }
}
