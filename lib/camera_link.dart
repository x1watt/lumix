/// Getting onto the camera's network, and off it again.
library;

import 'dart:io';

import 'app_state.dart';
import 'lumix/camera.dart';
import 'lumix/finder.dart';
import 'lumix/importer.dart';
import 'lumix/models.dart';
import 'platform/device.dart';
import 'platform/direct.dart';

/// The camera, reachable, and this app's traffic kept on its link.
/// [close] gives a joined Wi-Fi back; a Wi-Fi Direct link stays up until
/// the person disconnects, since making it takes a step on the camera.
class CameraLink {
  final LumixCamera camera;
  final bool _joined;

  /// "On TZ81-1A2B3C", for the screen; empty for a test camera.
  final String note;

  CameraLink._(this.camera, this._joined, this.note);

  /// Throws a [LumixException] in plain words when the camera cannot be reached.
  static Future<CameraLink> open(AppState st) async {
    final s = st.settings;
    // The test camera is on the home network: nothing to join.
    if (s.address.trim().isNotEmpty) {
      return CameraLink._(LumixCamera(LumixAddress.parse(s.address), log: st.addLog), false, '');
    }
    switch (s.mode) {
      case 'hotspot':
        st.addLog(s.ssid.isNotEmpty
            ? 'joining Wi-Fi "${s.ssid}" (${s.password.isEmpty ? 'open' : 'with password'})'
            : 'using the Wi-Fi the phone is on');
        final ok = s.ssid.isNotEmpty ? await Device.joinCamera(s.ssid, s.password) : await Device.useCurrentWifi();
        st.addLog(ok ? 'Wi-Fi joined' : 'Wi-Fi not joined');
        if (!ok) {
          throw LumixException(s.ssid.isNotEmpty
              ? 'Could not join "${s.ssid}". Turn on Wi-Fi in the camera (Wi-Fi > New Connection > Remote Shooting & View) and try again.'
              : 'This phone is not on a Wi-Fi network. Tap Camera to choose the camera\'s Wi-Fi.');
        }
        return CameraLink._(LumixCamera(LumixAddress.camera, log: st.addLog), true,
            s.ssid.isNotEmpty ? 'On ${s.ssid}' : 'On the current Wi-Fi');
      case 'network':
        await Device.useCurrentWifi();
        final a = await _known(st) ?? (await locate(st))?.address;
        if (a == null) {
          throw LumixException('No camera answered on this Wi-Fi network. On the camera choose Wi-Fi > New Connection > '
              'Remote Shooting & View > Via Network and join the network this phone is on.');
        }
        return CameraLink._(LumixCamera(a, log: st.addLog), false, 'On the shared Wi-Fi');
      default:
        // Wi-Fi Direct needs no binding; an old one would send traffic elsewhere.
        await Device.leaveCamera();
        var a = await _known(st);
        if (a == null) {
          if (!Direct.state.value.formed) {
            throw LumixException('The camera is not connected. Tap Camera to connect it over Wi-Fi Direct.');
          }
          a = (await locate(st))?.address;
        }
        if (a == null) {
          throw LumixException('Wi-Fi Direct is on, but no camera answered. Tap Camera and connect it again.');
        }
        return CameraLink._(LumixCamera(a, log: st.addLog), false, 'Over Wi-Fi Direct');
    }
  }

  /// The camera where it was last found, if it still answers there.
  static Future<LumixAddress?> _known(AppState st) async {
    final a = st.found;
    if (a == null) return null;
    if (await CameraFinder().probe(a.host, [a.commandPort]) != null) return a;
    st.addLog('the camera no longer answers at $a');
    return st.found = null;
  }

  /// Looks for the camera on the link the settings name, and remembers it.
  /// While waiting for the camera this runs again and again: [said] keeps
  /// the lines already logged, so each is written once.
  static Future<FoundCamera?> locate(AppState st, {bool sweep = true, Set<String>? said}) async {
    final finder = CameraFinder(log: (line) {
      if (said == null || said.add(line)) st.addLog(line);
    });
    final locals = <String>[];
    final hints = <String>[];
    if (st.settings.mode == 'network') {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        // Not mobile data, not a tunnel.
        if (RegExp(r'^(rmnet|ccmni|tun|dummy|v4-)').hasMatch(i.name)) continue;
        locals.addAll(i.addresses.map((a) => a.address));
      }
    } else {
      final d = Direct.state.value;
      // Android always gives a group owner this address.
      final local = d.localIp.isNotEmpty ? d.localIp : (d.owner ? '192.168.49.1' : '');
      if (local.isNotEmpty) locals.add(local);
      // The members of this phone's own group, where Android names them.
      if (d.owner) hints.addAll(d.clientIps);
      if (d.formed && !d.owner) {
        if (d.ownerAddress.isNotEmpty) hints.add(d.ownerAddress);
        if (d.ownerAddress != '192.168.54.1') hints.add('192.168.54.1');
      }
    }
    final found = await finder.find(locals: locals, hints: hints, sweep: sweep);
    if (found != null) {
      st.addLog('camera at ${found.address} (${found.how})');
      st.found = found.address;
    }
    return found;
  }

  /// An importer on this camera, saving where Settings says.
  LumixImporter importer(AppState st) {
    final s = st.settings;
    return LumixImporter(
      camera: camera,
      ledger: st.ledger,
      save: (file, item) => Device.keep(file, item, folder: st.settings.folderUri),
      workDir: st.workDir,
      // Image App's ids are upper case; some models are particular.
      phoneId: s.phoneId.toUpperCase(),
      phoneName: 'Lumix for Android',
      filter: s.filter,
    );
  }

  Future<void> close() async {
    camera.close();
    if (_joined) await Device.leaveCamera();
  }
}
