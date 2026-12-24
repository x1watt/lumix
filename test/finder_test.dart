import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumix/lumix/finder.dart';
import 'package:lumix/lumix/test_camera.dart';

void main() {
  late TestCamera cam;

  setUp(() async {
    cam = TestCamera([TestFile('P1000001.JPG', [1, 2, 3], DateTime(2026, 12, 24))]);
    await cam.start();
  });
  tearDown(() => cam.stop());

  test('a camera is whatever answers cam.cgi', () async {
    final f = CameraFinder();
    final a = await f.probe('127.0.0.1', [cam.port]);
    expect(a, isNotNull);
    expect(a!.commandPort, cam.port);
    expect(a.mediaPort, cam.port);
    // A port nobody listens on: no camera.
    final s = await ServerSocket.bind('127.0.0.1', 0);
    final dead = s.port;
    await s.close();
    expect(await f.probe('127.0.0.1', [dead]), isNull);
  });

  test('the search finds the camera without knowing its address', () async {
    await cam.answerSearch(port: 0);
    final log = <String>[];
    final f = CameraFinder(
      log: log.add,
      searchAddress: InternetAddress.loopbackIPv4,
      searchPort: cam.searchPort,
      listen: const Duration(milliseconds: 400),
    );
    final found = await f.find(locals: ['127.0.0.1'], sweep: false);
    expect(found, isNotNull);
    expect(found!.address.host, '127.0.0.1');
    expect(found.address.commandPort, cam.port);
    expect(found.how, 'answered the search');
    expect(cam.requests.where((r) => r.startsWith('M-SEARCH')), isNotEmpty);
  });

  test('with no answer to the search, each address is tried', () async {
    // Nobody answers searches on this port.
    final f = CameraFinder(
      searchAddress: InternetAddress.loopbackIPv4,
      searchPort: 9,
      listen: const Duration(milliseconds: 100),
      sweepPort: cam.port,
    );
    // "This device" is 127.0.0.77; the camera sits at 127.0.0.1.
    final found = await f.find(locals: ['127.0.0.77']);
    expect(found, isNotNull);
    expect(found!.address.host, '127.0.0.1');
    expect(found.how, 'found by trying each address');
  });

  test('a known address is tried first', () async {
    final f = CameraFinder(sweepPort: cam.port);
    // Port 80 on this machine is not a camera, so the hint fails and the
    // finder goes on; with nothing else to look at it finds none.
    expect(await f.find(locals: const [], hints: ['127.0.0.1'], sweep: false), isNull);
  });

  test('the answer to a search names the address', () {
    const answer = 'HTTP/1.1 200 OK\r\nLOCATION: http://192.168.49.23:60606/Server0/ddd\r\nST: x\r\n\r\n';
    expect(CameraFinder.parseSearchAnswer(answer, '192.168.49.23'), (host: '192.168.49.23', port: 60606));
    expect(CameraFinder.parseSearchAnswer('HTTP/1.1 200 OK\r\n\r\n', '10.0.0.2'), (host: '10.0.0.2', port: 60606));
    expect(CameraFinder.parseSearchAnswer('NOTIFY * HTTP/1.1\r\n\r\n', '10.0.0.2'), isNull);
  });
}
