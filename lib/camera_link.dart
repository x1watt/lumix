/// Getting onto the camera's network, and off it again.
library;

import 'app_state.dart';
import 'lumix/camera.dart';
import 'lumix/importer.dart';
import 'lumix/models.dart';
import 'platform/device.dart';

/// The camera, reachable: its Wi-Fi joined (unless a test address is set)
/// and this app's traffic kept on it. [close] gives the Wi-Fi back.
class CameraLink {
  final LumixCamera camera;
  final bool _joined;

  /// "On TZ81-1A2B3C", for the screen; empty for a test camera.
  final String note;

  CameraLink._(this.camera, this._joined, this.note);

  /// Throws a [LumixException] in plain words when the Wi-Fi cannot be joined.
  static Future<CameraLink> open(AppState st) async {
    final s = st.settings;
    // The test camera is on the home network: no camera Wi-Fi to join.
    final test = s.address.trim().isNotEmpty;
    var note = '';
    if (!test) {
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
      note = s.ssid.isNotEmpty ? 'On ${s.ssid}' : 'On the current Wi-Fi';
    }
    return CameraLink._(LumixCamera(LumixAddress.parse(s.address), log: st.addLog), !test, note);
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
