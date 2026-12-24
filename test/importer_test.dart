import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumix/lumix/camera.dart';
import 'package:lumix/lumix/image_loader.dart';
import 'package:lumix/lumix/importer.dart';
import 'package:lumix/lumix/media_server.dart';
import 'package:lumix/lumix/models.dart';
import 'package:lumix/lumix/test_camera.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late TestCamera cam;

  List<int> bytes(int n, int seed) => List.generate(n, (i) => (i * 7 + seed) & 0xff);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('lumix_test');
    cam = TestCamera([
      for (var i = 0; i < 7; i++) TestFile('P100000$i.JPG', bytes(300000 + i * 1000, i), DateTime(2026, 12, 1, 10, i)),
      TestFile('P1000007.RW2', bytes(900000, 9), DateTime(2026, 12, 1, 11)),
      TestFile('P1000008.MP4', bytes(500000, 8), DateTime(2026, 12, 1, 12)),
    ]);
    await cam.start();
  });

  tearDown(() async {
    await cam.stop();
    await tmp.delete(recursive: true);
  });

  LumixImporter importer({ImportFilter filter = const ImportFilter(), ImportLedger? ledger, List<File>? kept}) {
    final camera = LumixCamera(LumixAddress('127.0.0.1', commandPort: cam.port, mediaPort: cam.port));
    final out = Directory(p.join(tmp.path, 'out'))..createSync(recursive: true);
    return LumixImporter(
      camera: camera,
      ledger: ledger ?? ImportLedger(File(p.join(tmp.path, 'imported.json'))),
      workDir: tmp,
      phoneId: 'phone-1',
      phoneName: 'test',
      filter: filter,
      save: (f, item) async {
        final target = File(p.join(out.path, item.title));
        await f.copy(target.path);
        kept?.add(target);
        return target.path;
      },
    );
  }

  test('imports every photo once, byte for byte, then nothing new', () async {
    final kept = <File>[];
    final ledger = ImportLedger(File(p.join(tmp.path, 'imported.json')));
    final events = await importer(ledger: ledger, kept: kept).run().toList();
    expect(events.last.stage, 'done');
    // 7 JPEG + 1 RW2 (videos are off by default).
    expect(kept.length, 8);
    for (final f in cam.files.where((f) => f.ext != 'MP4')) {
      final got = await File(p.join(tmp.path, 'out', f.name)).readAsBytes();
      expect(got, f.bytes, reason: f.name);
    }
    // The order a camera expects: accept this phone, playback, then Browse.
    expect(cam.requests.first, startsWith('GET /cam.cgi?mode=accctrl&type=req_acc&value=phone-1'));
    expect(cam.requests.indexWhere((r) => r.contains('playmode')),
        lessThan(cam.requests.indexWhere((r) => r.startsWith('POST'))));

    // A second import, with the ledger read back from disk, takes nothing.
    final again = ImportLedger(File(p.join(tmp.path, 'imported.json')));
    await again.load();
    expect(again.length, 8);
    final second = await importer(ledger: again).run().toList();
    expect(second.last.stage, 'done');
    expect(second.last.saved, isEmpty);
    expect(second.last.message, 'Nothing new on the camera.');
  });

  test('pages through the card in small Browse pages', () async {
    final camera = LumixCamera(LumixAddress('127.0.0.1', commandPort: cam.port, mediaPort: cam.port));
    await camera.register('x', 'y');
    await camera.playMode();
    final all = await LumixMediaServer(camera, pageSize: 2).listAll();
    expect(all.map((i) => i.title), cam.files.map((f) => f.name));
    expect(cam.requests.where((r) => r.startsWith('POST')).length, 5);
    camera.close();
  });

  test('the filter picks JPEG, RAW and video', () async {
    final kept = <File>[];
    await importer(filter: const ImportFilter(jpeg: false, raw: true, video: true), kept: kept).run().toList();
    expect(kept.map((f) => p.basename(f.path)), ['P1000007.RW2', 'P1000008.MP4']);
  });

  test('a camera that refuses the phone ends in a plain failure', () async {
    cam.refuseNew = true;
    final events = await importer().run().toList();
    expect(events.last.stage, 'failed');
    expect(events.last.message, contains('Accept the connection on the camera'));
  });

  test('no camera at the address ends in a plain failure', () async {
    final imp = importer();
    await cam.stop();
    final events = await imp.run().toList();
    expect(events.last.stage, 'failed');
    expect(events.last.message, contains('did not answer'));
  });

  test('reads a Lumix item: the original, not the screen copy or the thumbnail', () {
    const soap = '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>'
        '<u:BrowseResponse xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1"><Result>'
        '&lt;DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/"&gt;'
        '&lt;item id="1001234" parentID="0" restricted="1"&gt;&lt;dc:title&gt;P1001234.JPG&lt;/dc:title&gt;'
        '&lt;upnp:class&gt;object.item.imageItem.photo&lt;/upnp:class&gt;&lt;dc:date&gt;2026-12-20T14:03:11&lt;/dc:date&gt;'
        '&lt;res protocolInfo="http-get:*:image/jpeg:DLNA.ORG_PN=JPEG_TN"&gt;http://192.168.54.1:50001/DT1001234.JPG&lt;/res&gt;'
        '&lt;res protocolInfo="http-get:*:image/jpeg:DLNA.ORG_PN=JPEG_LRG" size="2400000"&gt;http://192.168.54.1:50001/DL1001234.JPG&lt;/res&gt;'
        '&lt;res protocolInfo="http-get:*:image/jpeg:DLNA.ORG_PN=JPEG_LRG" size="5123456"&gt;http://192.168.54.1:50001/DO1001234.JPG&lt;/res&gt;'
        '&lt;/item&gt;&lt;/DIDL-Lite&gt;</Result><NumberReturned>1</NumberReturned><TotalMatches>1</TotalMatches>'
        '</u:BrowseResponse></s:Body></s:Envelope>';
    final page = LumixMediaServer.parseBrowse(soap);
    expect(page.total, 1);
    final LumixItem i = page.items.single;
    expect(i.title, 'P1001234.JPG');
    expect(i.original.path, '/DO1001234.JPG');
    expect(i.size, 5123456);
    expect(i.thumbnail!.path, '/DT1001234.JPG');
    expect(i.kind, 'image');
    expect(i.taken, DateTime(2026, 12, 20, 14, 3, 11));
  });

  test('the address: the camera by default, host:port for a test camera', () {
    expect(LumixAddress.parse('').host, '192.168.54.1');
    expect(LumixAddress.parse('').commandPort, 80);
    expect(LumixAddress.parse('').defaultBrowse.toString(), 'http://192.168.54.1:60606/Server0/CDS_control');
    final t = LumixAddress.parse('192.168.178.122:8954');
    expect([t.host, t.commandPort, t.mediaPort], ['192.168.178.122', 8954, 8954]);
  });

  test('downloads exactly the chosen files, also ones imported before', () async {
    final kept = <File>[];
    final ledger = ImportLedger(File(p.join(tmp.path, 'imported.json')));
    final imp = importer(ledger: ledger, kept: kept);
    await imp.connect();
    final seen = <int>[];
    final all = await LumixMediaServer(imp.camera, pageSize: 4).listAll(onPage: (page) => seen.add(page.length));
    expect(seen, [4, 4, 1]);
    final chosen = [all[1], all[8]]; // a JPEG and the video
    for (var round = 0; round < 2; round++) {
      final events = await imp.download(chosen).toList();
      expect(events.last.stage, 'done');
      expect(events.last.saved.length, 2);
    }
    expect(kept.map((f) => p.basename(f.path)), ['P1000001.JPG', 'P1000008.MP4', 'P1000001.JPG', 'P1000008.MP4']);
    expect(ledger.has(all[1]), isTrue);
    expect(ledger.has(all[0]), isFalse);
  });

  test('thumbnails and screen copies: listed, fetched a few at a time, kept', () async {
    final imp = importer();
    await imp.connect();
    final all = await LumixMediaServer(imp.camera).listAll();
    expect(all.first.thumbnail!.path, '/DT1000000.JPG');
    expect(all.first.preview!.path, '/DL1000000.JPG');
    expect(all.first.viewable, all.first.preview);
    final loader = CameraImageLoader(imp.camera, parallel: 2, maxEntries: 3);
    final got = await Future.wait(all.take(5).map((i) => loader.get(i.thumbnail!)));
    expect(got[2], cam.files[2].bytes);
    // Only the last three stay in memory; a kept one is not asked again.
    final asked = cam.requests.where((r) => r.startsWith('GET /DT')).length;
    expect(asked, 5);
    final keptOnes = all.take(5).where((i) => loader.peek(i.thumbnail!) != null).toList();
    expect(keptOnes.length, 3);
    await loader.get(keptOnes.first.thumbnail!);
    expect(cam.requests.where((r) => r.startsWith('GET /DT')).length, 5);
    loader.close();
  });

  test('requests are spelled for an embedded server: capitals, a length, no chunks', () async {
    final server = await ServerSocket.bind('127.0.0.1', 0);
    final seen = StringBuffer();
    server.listen((sock) {
      sock.listen((data) {
        final text = String.fromCharCodes(data);
        seen.write(text);
        if (text.startsWith('GET ')) {
          sock.write('HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n');
        } else if (seen.toString().contains('</s:Envelope>')) {
          sock.write('HTTP/1.1 500 Internal Server Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n');
          sock.close();
        }
      });
    });
    final camera = LumixCamera(LumixAddress('127.0.0.1', commandPort: server.port, mediaPort: server.port));
    await expectLater(
        LumixMediaServer(camera).browse('0', 0, 15), throwsA(isA<LumixException>()));
    final text = seen.toString();
    expect(text, contains('POST /Server0/CDS_control HTTP/1.1\r\n'));
    expect(text, contains('\r\nSOAPACTION: "urn:schemas-upnp-org:service:ContentDirectory:1#Browse"\r\n'));
    expect(text, contains('\r\nContent-Type: text/xml; charset="utf-8"\r\n'));
    expect(text, contains(RegExp(r'\r\nContent-Length: \d+\r\n')));
    expect(text, contains('\r\nHost: 127.0.0.1:${server.port}\r\n'));
    expect(text.toLowerCase(), isNot(contains('transfer-encoding')));
    expect(text.toLowerCase(), isNot(contains('accept-encoding')));
    camera.close();
    await server.close();
  });

  test('a plain-text answer to the connection request counts as yes', () async {
    final server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((req) {
      req.response.write(req.uri.queryParameters['mode'] == 'accctrl' ? 'ok,TZ81-1A2B3C,remote' : 'err_reject');
      req.response.close();
    });
    final camera = LumixCamera(LumixAddress('127.0.0.1', commandPort: server.port, mediaPort: server.port));
    await camera.register('ID', 'phone');
    await expectLater(camera.playMode(), throwsA(isA<LumixException>()));
    camera.close();
    await server.close(force: true);
  });
}
