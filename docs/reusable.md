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
