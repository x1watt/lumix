import 'package:flutter_test/flutter_test.dart';
import 'package:lumix/update.dart';

void main() {
  test('which version is newer', () {
    expect(Updater.newer('v0.4.0', '0.3.1'), isTrue);
    expect(Updater.newer('0.4.1', '0.4.0'), isTrue);
    expect(Updater.newer('0.10.0', '0.9.9'), isTrue);
    expect(Updater.newer('0.4.0', '0.4.0'), isFalse);
    expect(Updater.newer('0.3.9', '0.4.0'), isFalse);
    expect(Updater.newer('v0.4.0', '0.4.0+12'), isFalse);
    expect(Updater.newer('1.0', '0.9.9'), isTrue);
  });

  test('an update is a newer published release with an APK', () {
    Map<String, dynamic> release({String tag = 'v0.4.1', bool draft = false, bool pre = false, String file = 'lumix-0.4.1.apk'}) => {
          'tag_name': tag,
          'draft': draft,
          'prerelease': pre,
          'body': 'notes',
          'assets': [
            {'name': 'checksums.txt', 'browser_download_url': 'https://example.org/c.txt', 'size': 10},
            {'name': file, 'browser_download_url': 'https://example.org/$file', 'size': 52000000},
          ],
        };
    final u = Updater.fromRelease(release(), '0.4.0');
    expect(u, isNotNull);
    expect(u!.version, '0.4.1');
    expect(u.apk.toString(), 'https://example.org/lumix-0.4.1.apk');
    expect(u.size, 52000000);
    expect(Updater.fromRelease(release(), '0.4.1'), isNull, reason: 'already installed');
    expect(Updater.fromRelease(release(draft: true), '0.4.0'), isNull);
    expect(Updater.fromRelease(release(pre: true), '0.4.0'), isNull);
    expect(Updater.fromRelease(release(file: 'lumix.zip'), '0.4.0'), isNull, reason: 'no APK');
  });
}
