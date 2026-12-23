/// Telling a Lumix hotspot from the other Wi-Fi networks around.
library;

/// A Lumix names its hotspot after the model and a code of its own:
/// `TZ80-1A2B3C`, `GX80-0D4E5F`, `DMC-TZ70-123ABC`, `LX100M2-A1B2C3`,
/// `FZ1000-9F8E7D`, and some models `LUMIX-...`.
bool looksLikeLumix(String ssid) {
  final s = ssid.trim().toUpperCase();
  if (s.contains('LUMIX') || s.startsWith('DMC-') || s.startsWith('DC-')) return true;
  return RegExp(r'^[A-Z]{1,4}\d{1,4}[A-Z0-9]{0,3}-[0-9A-F]{6}$').hasMatch(s);
}

/// A nearby network, as the scan reports it.
class WifiNetwork {
  final String ssid;
  final int level; // dBm, higher is stronger
  final bool secure;
  const WifiNetwork(this.ssid, this.level, this.secure);

  bool get isLumix => looksLikeLumix(ssid);

  /// 0 to 4 bars.
  int get bars => level >= -55 ? 4 : level >= -67 ? 3 : level >= -78 ? 2 : level >= -88 ? 1 : 0;

  /// Lumix hotspots first, then by strength.
  static List<WifiNetwork> sorted(Iterable<WifiNetwork> all) => all.toList()
    ..sort((a, b) {
      if (a.isLumix != b.isLumix) return a.isLumix ? -1 : 1;
      return b.level.compareTo(a.level);
    });
}
