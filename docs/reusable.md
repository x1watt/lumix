# Reusable pieces

Code here that another app could take as it is.

| piece | where | what it does |
|---|---|---|
| `LumixCamera` | lib/lumix/camera.dart | `cam.cgi` commands of a Lumix: connect, playback, state |
| `LumixMediaServer` | lib/lumix/media_server.dart | UPnP ContentDirectory `Browse` with paging and DIDL-Lite parsing; works for any UPnP media server, not only a Lumix (only the `X_FromCP` line is Panasonic's) |
| `ImportLedger` | lib/lumix/importer.dart | remembers what was already taken, by a key, written after each file with a rename so a cut import never repeats a file |
| `LumixImporter._download` | lib/lumix/importer.dart | streamed HTTP download to a temp file with progress, a stall timeout and a size check |
| `TestCamera` | lib/lumix/test_camera.dart | a stand-in HTTP/UPnP device on one port, for tests and for trying the app with no camera |
| `joinCamera` / `useCurrentWifi` | MainActivity.kt + lib/platform/device.dart | join a Wi-Fi with no internet by name and bind the process to it (any device with its own hotspot: cameras, drones, boards) |
| `keep` | MainActivity.kt | copy a file into the gallery through MediaStore, off the main thread, with no storage permission |
| `looksLikeLumix`, `WifiNetwork` | lib/lumix/ssid.dart | Lumix hotspot name rule; nearby networks with bars, a Lumix first |
| `scanWifi` | MainActivity.kt | Wi-Fi scan with the permission request, throttle fallback and a 10 s cap; needs ACCESS_FINE_LOCATION on every Android version and Location on |
| `CameraImageLoader` | lib/lumix/image_loader.dart | fetch images from a small device a few at a time, newest request first, with a bounded memory cache |
| `CameraImage` | lib/ui/photo_viewer.dart | widget showing bytes from a loader, keeping the old picture while the next loads |
| `CameraLink` | lib/camera_link.dart | join the camera Wi-Fi, hand out a camera and an importer, give the Wi-Fi back |
| `pickFolder` / `keepInFolder` / `folderLabel` | MainActivity.kt + lib/platform/device.dart | Android folder chooser with a lasting write permission (memory cards too), writing a file there, and a readable name for the folder |
| `CameraFinder` | lib/lumix/finder.dart | find a device with no known address on a small link: known addresses, an SSDP search sent out of one chosen interface, then every address of the /24 (any UPnP device on Wi-Fi Direct or a shared network; only the `cam.cgi` check is Lumix) |
| `Direct` (Kotlin) + `Direct`/`DirectState` (Dart) | Direct.kt + lib/platform/direct.dart | Wi-Fi Direct for Android: own group with a fixed name and password on 2.4 GHz, staying visible, peer list, asking a peer, group state with member addresses, as one `ValueNotifier` |
| `TestCamera.answerSearch` | lib/lumix/test_camera.dart | SSDP responder for a stand-in device, multicast or one plain port for tests |
| `DirectScreen` | lib/ui/direct_screen.dart | connect screen: steps for the other device, live status, nearby devices, returns once the device answers |
| `Updater` (Dart) | lib/update.dart | self-update from GitHub releases: version comparison, newest release with an APK, download with progress and a size check, state as one `ValueNotifier` (change the repo address for another app) |
| `Updater` (Kotlin) | Updater.kt | install an APK through `PackageInstaller` with a status receiver; no FileProvider; later updates can pass without a question on Android 12+ |
