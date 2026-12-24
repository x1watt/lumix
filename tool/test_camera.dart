// Runs the stand-in Lumix on this machine, serving the pictures in a folder.
//
//   dart run tool/test_camera.dart <folder> [port]
//
// Then in the app: Settings > Camera address = <this machine's IP>:<port>.
import 'dart:io';

import 'package:lumix/lumix/test_camera.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('usage: dart run tool/test_camera.dart <folder> [port]');
    exit(64);
  }
  final cam = await TestCamera.fromFolder(args[0]);
  final port = args.length > 1 ? int.parse(args[1]) : 8954;
  await cam.start(host: '0.0.0.0', port: port);
  // Found without an address too, like a camera on Wi-Fi Direct.
  try {
    await cam.answerSearch();
  } catch (e) {
    stderr.writeln('not answering searches: $e');
  }
  stdout.writeln('Test Lumix on port ${cam.port} with ${cam.files.length} files');
  ProcessSignal.sigint.watch().listen((_) async {
    await cam.stop();
    exit(0);
  });
}
