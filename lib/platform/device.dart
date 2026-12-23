/// What only the device can do: join the camera's Wi-Fi and keep photos
/// where the system shows them. Android goes through the `lumix/device`
/// channel (MainActivity.kt); a desktop has its own Wi-Fi and a folder.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../lumix/models.dart';

class Device {
  static const _ch = MethodChannel('lumix/device');

  static bool get isAndroid => Platform.isAndroid;

  /// Joins the camera's hotspot and sends this app's traffic over it,
  /// although it has no internet. Android asks the person once with its
  /// own dialog. Returns false when the network was not found or the
  /// person said no.
  static Future<bool> joinCamera(String ssid, String password) async {
    if (!isAndroid) return true;
    return await _ch.invokeMethod<bool>('joinCamera', {'ssid': ssid, 'password': password}) ?? false;
  }

  /// When the phone is already on the camera's Wi-Fi (joined in the
  /// system settings): keep this app's traffic on that Wi-Fi rather than
  /// mobile data. Returns the Wi-Fi name when Android tells it.
  static Future<bool> useCurrentWifi() async {
    if (!isAndroid) return true;
    return await _ch.invokeMethod<bool>('useCurrentWifi') ?? false;
  }

  /// Gives the network back, so the phone returns to its usual Wi-Fi.
  static Future<void> leaveCamera() async {
    if (!isAndroid) return;
    await _ch.invokeMethod<void>('leaveCamera');
  }

  /// Keeps a downloaded file with the other photos: the gallery
  /// (Pictures/Lumix, Movies/Lumix for videos) on Android, ~/Pictures/Lumix
  /// on a desktop. Returns where it went.
  static Future<String> keep(File downloaded, LumixItem item) async {
    if (isAndroid) {
      return await _ch.invokeMethod<String>('keep', {
            'path': downloaded.path,
            'name': item.title,
            'mime': item.mime,
            'video': item.kind == 'video',
            'taken': item.taken?.millisecondsSinceEpoch,
          }) ??
          item.title;
    }
    final home = Platform.environment['HOME'] ?? Directory.current.path;
    final dir = Directory(p.join(home, 'Pictures', 'Lumix'));
    await dir.create(recursive: true);
    var target = File(p.join(dir.path, item.title));
    var n = 1;
    while (await target.exists()) {
      final stem = p.basenameWithoutExtension(item.title);
      target = File(p.join(dir.path, '$stem-${n++}${p.extension(item.title)}'));
    }
    await downloaded.copy(target.path);
    return target.path;
  }
}
