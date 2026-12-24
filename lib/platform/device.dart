/// What only the device can do: join the camera's Wi-Fi and keep photos
/// where the system shows them. Android goes through the `lumix/device`
/// channel (MainActivity.kt); a desktop has its own Wi-Fi and a folder.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../lumix/models.dart';
import '../lumix/ssid.dart';

class Device {
  static const _ch = MethodChannel('lumix/device');

  static bool get isAndroid => Platform.isAndroid;

  /// This app's version, as Android knows it ("0.4.0"); empty elsewhere.
  static Future<String> appVersion() async {
    if (!isAndroid) return '';
    return await _ch.invokeMethod<String>('appVersion') ?? '';
  }

  /// Hands a downloaded APK to Android's installer. Returns `confirm` when
  /// Android asks the person, `done` when it went through by itself.
  /// Throws a [LumixException] with Android's reason when it refuses.
  static Future<String> installApk(String path) async {
    try {
      return await _ch.invokeMethod<String>('installApk', {'path': path}) ?? 'confirm';
    } on PlatformException catch (e) {
      throw LumixException(e.message ?? 'The update could not be installed.');
    }
  }

  /// Nearby Wi-Fi networks, Lumix hotspots first. Throws [WifiScanError]
  /// when Android will not tell (permission refused, location off).
  static Future<List<WifiNetwork>> scanWifi() async {
    if (!isAndroid) return const [];
    try {
      final raw = await _ch.invokeListMethod<Map>('scanWifi') ?? const [];
      return WifiNetwork.sorted(raw.map((m) => WifiNetwork(
            m['ssid'] as String,
            (m['level'] as num).toInt(),
            m['secure'] == true,
          )));
    } on PlatformException catch (e) {
      throw WifiScanError(e.code);
    }
  }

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

  /// Android's folder chooser, memory cards included. Returns the folder's
  /// address and a name for the screen, or null when the person backed out.
  static Future<({String uri, String label})?> pickFolder() async {
    if (!isAndroid) return null;
    final m = await _ch.invokeMapMethod<String, dynamic>('pickFolder');
    if (m == null) return null;
    return (uri: m['uri'] as String, label: m['label'] as String);
  }

  /// Keeps a downloaded file with the other photos: [folder] when one was
  /// chosen ([pickFolder]), else the gallery (Pictures/Lumix, Movies/Lumix
  /// for videos) on Android, ~/Pictures/Lumix on a desktop. Returns where
  /// it went.
  static Future<String> keep(File downloaded, LumixItem item, {String folder = ''}) async {
    if (isAndroid) {
      try {
        return await _keepAndroid(downloaded, item, folder);
      } on PlatformException catch (e) {
        throw LumixException(e.message ?? 'Could not save ${item.title}.');
      }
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

  static Future<String> _keepAndroid(File downloaded, LumixItem item, String folder) async {
    {
      return await _ch.invokeMethod<String>('keep', {
            'folder': folder,
            'path': downloaded.path,
            'name': item.title,
            'mime': item.mime,
            'video': item.kind == 'video',
            'taken': item.taken?.millisecondsSinceEpoch,
          }) ??
          item.title;
    }
  }
}

/// Why the scan gave nothing: `denied` or `location_off`.
class WifiScanError implements Exception {
  final String code;
  WifiScanError(this.code);

  String get message => switch (code) {
        'denied' => 'Android shows nearby Wi-Fi networks only to apps with the location permission. Allow Location (precise) for Lumix in the phone settings. The app does not use your location.',
        'location_off' => 'Android lists Wi-Fi networks only while Location is switched on. Switch it on and tap Refresh.',
        _ => 'The Wi-Fi list is not available ($code).',
      };
}
