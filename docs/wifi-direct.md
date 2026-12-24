# Reaching the camera: the ways, and Wi-Fi Direct

The camera is a DMC-TZ81 (TZ80 / ZS60 elsewhere). Its manual, "About
connections", gives these ways to connect a phone under Wi-Fi > Wi-Fi
Function > New Connection > Remote Shooting & View (DISP. changes the
method):

| on the camera | what happens | from Android |
|---|---|---|
| Direct > Manual Connection | the camera opens a Wi-Fi network and shows its name | join it by name (`WifiNetworkSpecifier`); Android shows its own dialog; the phone leaves its Wi-Fi meanwhile. Setting: **Camera Wi-Fi** |
| Direct > Wi-Fi Direct | "Set the device to Wi-Fi Direct mode", then the phone is picked **on the camera screen** | the phone must be visible and accept (`WifiP2pManager`). Setting: **Wi-Fi Direct** |
| Direct > WPS Connection | push button or PIN, the phone as a WPS client | not possible: Android removed WPS for joining networks in version 9 |
| Via Network > From List / WPS | the camera joins an access point (WPA2, WPA, WEP, open) | phone on the same access point, camera found by a search. Setting: **Same Wi-Fi network**. The access point can also be the group below |

## What the app does for Wi-Fi Direct

`Direct.kt` (Android) and `lib/platform/direct.dart`:

1. The phone opens a Wi-Fi Direct group of its own, `DIRECT-LX-Lumix`,
   with a password made once (eight digits), on 2.4 GHz. It owns the
   group, so its address is always 192.168.49.1 and it hands the camera
   an address. The phone keeps its normal Wi-Fi and internet.
2. It keeps searching for Wi-Fi Direct devices. That is also what makes it
   show up in the camera's list.
3. The camera joins in one of three ways:
   - picked on the camera (Direct > Wi-Fi Direct); Android asks the person
     to accept the invitation;
   - tapped in the app's list of nearby devices (the phone asks the camera);
   - as a plain Wi-Fi client: Via Network > From List > `DIRECT-LX-Lumix`
     with the password. No Android prompt, and the camera keeps it in
     History.
4. The camera's address is not known beforehand, so `CameraFinder`
   (`lib/lumix/finder.dart`) looks for it: addresses Android names for the
   members, then an SSDP search for a media server sent out of the group's
   interface, then `cam.cgi` on every address of 192.168.49.x.
5. The link stays up between imports and browsing; Disconnect on the main
   screen closes the group.

If the group cannot be opened (some phones refuse it while on certain
Wi-Fi channels), the phone stays visible only; the camera and the phone
then agree between them who owns the group. As a member the phone tries
the owner's address and 192.168.54.1.

No traffic binding is needed: Android routes a Wi-Fi Direct subnet for
every app. An old binding to a camera Wi-Fi is dropped first.

## What is proven, and what is not

Proven on a TANK2 (Android 14), 2026-12-24, with this computer joined to
the phone's group as a Wi-Fi client and running the stand-in camera:

- the group opens on channel 11 while the phone stays on its 5 GHz Wi-Fi;
- the member gets 192.168.49.x; the search out of `p2p0` finds the camera
  with no address typed;
- the grid, the viewer and downloads work over the group; files are
  identical to the originals.

Not proven, needs the real camera:

- that the TZ81 lists the phone under Wi-Fi Direct and completes the
  invitation with it (this computer's Wi-Fi chip cannot play a Wi-Fi
  Direct device);
- which side owns the group when the phone is visible only;
- that the camera answers the search and `cam.cgi` the same over this link
  as on its own hotspot.

The Log page records each step: the group, who owns it, the addresses,
what the search found.
