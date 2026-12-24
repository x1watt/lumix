# Lumix

Copy the photos from a Panasonic Lumix camera to an Android phone over the
camera's own Wi-Fi. No cable, no Panasonic account, no internet.

- One button: **Import new photos**. The app joins the camera's Wi-Fi,
  reads the card and copies only what it has not copied before.
- Photos land in the gallery under **Pictures/Lumix** (videos under
  Movies/Lumix), with the date they were taken.
- JPEG, RAW (RW2) and, if you want, videos.
- **Browse and choose photos**: the card as a grid of thumbnails. Tap a
  photo to look at it full screen (swipe for the next, pinch to zoom),
  tap its circle to choose it, then download what you chose.
- Settings > **Save to**: the gallery, or any folder on the phone or on a
  memory card.
- A Log page shows every request to the camera and its answer.

## Using it

1. On the camera: Wi-Fi > New Connection > **Remote Shooting & View**. It
   shows its Wi-Fi name (and on newer models a password).
2. In the app: Settings, enter that name and password once.
3. Tap **Import new photos**. Android asks once whether the app may join
   the camera's Wi-Fi. The first time, the camera asks too: accept it.

## How it works

The camera is a Wi-Fi hotspot at 192.168.54.1 with plain HTTP commands
(`cam.cgi`) and a UPnP media server. [docs/protocol.md](docs/protocol.md)
has the details.

## Trying it without a camera

`lib/lumix/test_camera.dart` answers like a camera. Serve a folder of
pictures from a computer on the same network:

```sh
dart run tool/test_camera.dart ~/Pictures/some-folder 8954
```

and set Settings > Advanced > Camera address to `<computer IP>:8954`.

## Building

```sh
flutter test
flutter build apk --release --split-per-abi --target-platform android-arm64
```

Android 10 or newer. The Linux build works too when the computer is on the
camera's Wi-Fi (photos go to ~/Pictures/Lumix).
