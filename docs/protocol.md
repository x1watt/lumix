# How a Lumix talks over Wi-Fi

Lumix cameras with Wi-Fi (about 2013 onwards: TZ, ZS, LX, GX, G, FZ...)
speak to Panasonic Image App with plain HTTP and UPnP. Nothing is
encrypted beyond the Wi-Fi itself. This is what the app uses.

## 1. The camera's hotspot

On the camera: Wi-Fi > New Connection > Remote Shooting & View (newer
models: the Wi-Fi button, then the same choice). The camera becomes a
Wi-Fi access point and shows its name, for example `TZ80-123ABC`, and on
newer models a password or a QR code. The camera is always `192.168.54.1`.

The network has no internet, so Android would send an app's traffic over
mobile data. The app asks Android for that Wi-Fi by name
(`WifiNetworkSpecifier`, Android 10+) and binds its process to it
(`bindProcessToNetwork`), see `MainActivity.kt`.

The other ways to reach the camera (Wi-Fi Direct, a shared access point),
where its address has to be found, are in [wifi-direct.md](wifi-direct.md).

Ports:

| port | what |
|---|---|
| 80 | `cam.cgi`, the camera's commands |
| 60606 | the UPnP media server (device description, ContentDirectory) |
| 50001 | the files themselves |

## 2. Commands: `cam.cgi`

Every answer is XML: `<camrply><result>ok</result>...</camrply>`.

| request | what it does |
|---|---|
| `cam.cgi?mode=accctrl&type=req_acc&value=<id>&value2=<name>` | asks to connect. The first time, the camera asks its owner on its screen. `<id>` must stay the same for one phone (the app makes a UUID once). Answers `ok` (some models `ok_...`), or `err_reject` |
| `cam.cgi?mode=camcmd&value=playmode` | playback: the media server lists the card only in this mode |
| `cam.cgi?mode=camcmd&value=recmode` | back to shooting |
| `cam.cgi?mode=getstate` | `<state>` with battery, mode, card status (keys vary by model) |

## 3. Listing the card: UPnP ContentDirectory

The device description (`http://192.168.54.1:60606/Server0/ddd` on the
models known) names the ContentDirectory control URL, usually
`/Server0/CDS_control`. The app reads it and falls back to that path.

`Browse` is a SOAP POST with `SOAPACTION:
"urn:schemas-upnp-org:service:ContentDirectory:1#Browse"`, `ObjectID` `0`,
`BrowseDirectChildren`, small pages (`RequestedCount` 50). Image App adds
`<pana:X_FromCP>LumixLink2.0</pana:X_FromCP>` to the body (namespace
`urn:schemas-panasonic-com:pana`), and some models answer only with it, so
the app sends it too.

The answer's `Result` is DIDL-Lite escaped as text. Each `<item>` has
`dc:title` (`P1000123.JPG`), `upnp:class` (`object.item.imageItem...` or
`object.item.videoItem`), often `dc:date`, and several `<res>`:

| file name | what |
|---|---|
| `DO1000123.JPG` | the original |
| `DL1000123.JPG` | a screen-sized copy |
| `DT1000123.JPG` | a thumbnail (`JPEG_TN`) |

The app takes the `DO` one; without a name to go by, the biggest that is
not a thumbnail. RAW files (`.RW2`) and videos are items like the others.
Containers (folders), if a model lists them, are walked three levels deep.

## 4. Downloading

A plain GET of the `res` URL, streamed to a temporary file, checked
against the `size` the server announced, then copied into the gallery
(MediaStore, Pictures/Lumix or Movies/Lumix). The app remembers each file
by name and size (`imported.json`) and takes it only once.

The app's grid fetches the `DT` thumbnails, two at a time (the camera is
a small server), and the viewer fetches the `DL` screen copy.

## 5. What is not known yet

The camera this is written for is a DMC-TZ81 (sold as TZ80 / ZS60
elsewhere); nothing below has been checked on it yet.


Written from Image App behaviour as others documented it, and tested
against the stand-in camera (`lib/lumix/test_camera.dart`), not yet
against a real camera. Models differ: if one answers differently, the Log
page shows every request and answer; copy it and adjust here first.

- Newer models (2018+, with Bluetooth) may need a password and a
  different pairing; the hotspot flow above still exists on most.
- Some models may refuse `Browse` without a recent `getstate`, or need
  `mode=getinfo&type=capability` first.
- The camera can also push to a PC ("Send images to PC", SMB). Not used.
