# Lumix

Copy the photos from a Panasonic Lumix camera to an Android phone over
Wi-Fi. No cable, no Panasonic account, no internet.

- **Wi-Fi Direct**: the camera connects to the phone, and the phone keeps
  its own Wi-Fi. The camera's own Wi-Fi network and a shared access point
  work too (Settings > Connection).
- One button: **Import new photos**. The app reads the card and copies
  only what it has not copied before.
- Photos land in the gallery under **Pictures/Lumix** (videos under
  Movies/Lumix), with the date they were taken.
- JPEG, RAW (RW2) and, if you want, videos.
- **Browse and choose photos**: the card as a grid of thumbnails. Tap a
  photo to look at it full screen (swipe for the next, pinch to zoom),
  tap its circle to choose it, then download what you chose.
- Settings > **Save to**: the gallery, or any folder on the phone or on a
  memory card.
- A Log page shows every request to the camera and its answer.
- The app updates itself from the releases here: it looks when it starts,
  downloads a newer version and offers to install it (Settings > Updates).

## Using it

1. In the app, tap **Camera**. It shows what to choose on the camera.
2. On the camera: Wi-Fi > Wi-Fi Function > New Connection > **Remote
   Shooting & View**, press DISP., then **Direct > Wi-Fi Direct** and pick
   the phone in the list. Accept the invitation Android shows.
   If the phone is not in the list: **Via Network > From List**, pick
   `DIRECT-LX-Lumix` and enter the password the app shows.
3. Tap **Import new photos** or **Browse and choose photos**. The first
   time, the camera asks whether to accept the phone.

[docs/wifi-direct.md](docs/wifi-direct.md) compares the ways to connect
and says what is proven so far.

## How it works

The camera answers plain HTTP commands (`cam.cgi`) and runs a UPnP media
server, at 192.168.54.1 on its own network and at a found address over
Wi-Fi Direct. [docs/protocol.md](docs/protocol.md)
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
