import 'package:flutter_test/flutter_test.dart';
import 'package:lumix/lumix/ssid.dart';

void main() {
  test('Lumix hotspot names', () {
    for (final s in ['TZ80-1A2B3C', 'GX80-0D4E5F', 'DMC-TZ70-123ABC', 'LX100M2-A1B2C3', 'FZ1000-9F8E7D', 'LUMIX G9', 'DC-G9-ABC123']) {
      expect(looksLikeLumix(s), isTrue, reason: s);
    }
    for (final s in ['FRITZ!Box 7590 XY', 'Vodafone-ABCDEF', 'MEO-1A2B3C', 'eduroam', 'Pixel_1234', 'NOS-9F8E']) {
      expect(looksLikeLumix(s), isFalse, reason: s);
    }
  });

  test('a Lumix first, then by strength', () {
    final l = WifiNetwork.sorted(const [
      WifiNetwork('Home', -40, true),
      WifiNetwork('TZ80-1A2B3C', -70, false),
      WifiNetwork('Neighbour', -60, true),
    ]);
    expect(l.map((n) => n.ssid), ['TZ80-1A2B3C', 'Home', 'Neighbour']);
  });
}
