/// Finding the camera on a link where its address is not known beforehand.
///
/// On its own hotspot a Lumix is always 192.168.54.1. Over Wi-Fi Direct, or
/// on a shared access point, it gets whatever address the other side hands
/// out. The finder asks the link the way Image App does (an SSDP search for
/// a media server), then checks likely addresses, then tries every address
/// of the small network. A camera is whatever answers `cam.cgi`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'camera.dart';

/// A camera that answered, and how it was found (for the log).
class FoundCamera {
  final LumixAddress address;
  final String how;
  const FoundCamera(this.address, this.how);
}

class CameraFinder {
  final void Function(String line)? log;

  /// Where the search is sent. The usual multicast group; a test sends it
  /// straight to its stand-in camera.
  final InternetAddress searchAddress;
  final int searchPort;

  /// How long answers to the search are collected.
  final Duration listen;

  /// The port `cam.cgi` is tried on when every address is tried in turn.
  final int sweepPort;

  CameraFinder({
    this.log,
    InternetAddress? searchAddress,
    this.searchPort = 1900,
    this.listen = const Duration(milliseconds: 1500),
    this.sweepPort = 80,
  }) : searchAddress = searchAddress ?? InternetAddress('239.255.255.250');

  /// Looks on the networks this device has the addresses [locals] on.
  /// [hints] are addresses worth trying first (the owner of a Wi-Fi Direct
  /// group, the usual camera address). Null when no camera answered.
  Future<FoundCamera?> find({
    required List<String> locals,
    List<String> hints = const [],
    bool sweep = true,
  }) async {
    for (final h in hints) {
      final a = await probe(h, [80]);
      if (a != null) return FoundCamera(a, 'known address');
    }
    for (final local in locals) {
      for (final hit in await search(local)) {
        final a = await probe(hit.host, {80, hit.port}.toList());
        if (a != null) return FoundCamera(a, 'answered the search');
        log?.call('${hit.host} answered the search but not cam.cgi');
      }
    }
    if (sweep) {
      for (final local in locals) {
        final a = await _sweep(local);
        if (a != null) return FoundCamera(a, 'found by trying each address');
      }
    }
    return null;
  }

  /// Is there a camera at [host]? Tries `cam.cgi` on each of [ports]; the
  /// media server is taken to be on 60606 when commands are on 80 (a real
  /// camera), else on the same port (the stand-in camera).
  Future<LumixAddress?> probe(String host, List<int> ports) async {
    final http = HttpClient()..connectionTimeout = const Duration(milliseconds: 900);
    try {
      for (final port in ports) {
        try {
          final uri = Uri(scheme: 'http', host: host, port: port, path: '/cam.cgi', queryParameters: {'mode': 'getstate'});
          final req = await http.getUrl(uri).timeout(const Duration(seconds: 2));
          final res = await req.close().timeout(const Duration(seconds: 2));
          final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 2));
          if (body.contains('camrply')) {
            return LumixAddress(host, commandPort: port, mediaPort: port == 80 ? 60606 : port);
          }
        } catch (_) {
          // not here; next
        }
      }
    } finally {
      http.close(force: true);
    }
    return null;
  }

  /// One SSDP search from the address [local]; the media servers that answered.
  Future<List<({String host, int port})>> search(String local) async {
    final found = <({String host, int port})>[];
    RawDatagramSocket socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress(local), 0);
    } catch (e) {
      log?.call('search from $local not possible ($e)');
      return found;
    }
    try {
      if (searchAddress.isMulticast) {
        // Send from this interface, not from wherever the default route points.
        try {
          socket.setRawOption(RawSocketOption(RawSocketOption.levelIPv4, RawSocketOption.IPv4MulticastInterface,
              InternetAddress(local).rawAddress));
        } catch (_) {}
        socket.multicastHops = 2;
      }
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final d = socket.receive();
        if (d == null) return;
        final hit = parseSearchAnswer(utf8.decode(d.data, allowMalformed: true), d.address.address);
        if (hit != null && !found.contains(hit)) found.add(hit);
      });
      for (final st in const ['urn:schemas-upnp-org:device:MediaServer:1', 'ssdp:all']) {
        final msg = 'M-SEARCH * HTTP/1.1\r\n'
            'HOST: 239.255.255.250:1900\r\n'
            'MAN: "ssdp:discover"\r\n'
            'MX: 1\r\n'
            'ST: $st\r\n\r\n';
        try {
          socket.send(utf8.encode(msg), searchAddress, searchPort);
        } catch (_) {}
      }
      await Future<void>.delayed(listen);
    } finally {
      socket.close();
    }
    log?.call(found.isEmpty
        ? 'search from $local: no answer'
        : 'search from $local: ${found.map((f) => '${f.host}:${f.port}').join(', ')}');
    return found;
  }

  /// The address in an answer to the search: its LOCATION, else who sent it.
  static ({String host, int port})? parseSearchAnswer(String text, String from) {
    if (!text.startsWith('HTTP/1.1 200')) return null;
    final loc = RegExp(r'^location:\s*(\S+)', caseSensitive: false, multiLine: true).firstMatch(text)?.group(1);
    final uri = loc == null ? null : Uri.tryParse(loc);
    if (uri == null || uri.host.isEmpty) return (host: from, port: 60606);
    return (host: uri.host, port: uri.hasPort ? uri.port : 80);
  }

  /// Every other address of [local]'s /24, a few at a time. The networks
  /// meant here hold two devices, so the first that answers is the camera.
  Future<LumixAddress?> _sweep(String local) async {
    final parts = local.split('.');
    if (parts.length != 4) return null;
    final base = parts.sublist(0, 3).join('.');
    final me = int.tryParse(parts[3]) ?? 0;
    final hosts = [for (var i = 1; i < 255; i++) if (i != me) '$base.$i'];
    log?.call('trying each address of $base.x');
    LumixAddress? hit;
    var next = 0;
    Future<void> worker() async {
      while (hit == null && next < hosts.length) {
        final host = hosts[next++];
        try {
          final s = await Socket.connect(host, sweepPort, timeout: const Duration(milliseconds: 400));
          s.destroy();
        } catch (_) {
          continue;
        }
        final a = await probe(host, [sweepPort]);
        if (a != null) hit ??= a;
      }
    }

    await Future.wait([for (var i = 0; i < 24; i++) worker()]);
    return hit;
  }
}
