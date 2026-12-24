/// Settings, the import ledger and the log, kept in the app's own folder.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'lumix/camera.dart';
import 'lumix/importer.dart';
import 'update.dart';

class Settings {
  /// The camera's Wi-Fi name, as its screen shows it (for example
  /// `TZ80-123ABC`). Empty: the phone is joined to it by hand.
  String ssid;
  String password;

  /// Where the camera answers; empty means the camera's usual 192.168.54.1.
  String address;
  ImportFilter filter;

  /// This phone's id as the camera knows it. Made once; the camera asks
  /// its owner again if it changes.
  String phoneId;

  /// The folder photos go to, chosen with Android's folder chooser (its
  /// address and its name for the screen). Empty: the gallery.
  String folderUri;
  String folderLabel;

  /// How the camera is reached: `direct` (Wi-Fi Direct), `hotspot` (the
  /// camera's own Wi-Fi) or `network` (both on the same Wi-Fi network).
  String mode;

  /// The Wi-Fi Direct group this phone opens for the camera. The name must
  /// start with DIRECT- and two letters; the password is made once, so the
  /// camera can remember the network.
  String groupName;
  String groupPassword;

  /// Look for a newer version by itself, and when that was last done
  /// (milliseconds since 1970).
  bool autoUpdate;
  int lastUpdateCheck;

  /// Where photos go, in words.
  String get destination => folderUri.isEmpty ? 'Pictures/Lumix' : folderLabel;

  Settings({
    this.ssid = '',
    this.password = '',
    this.address = '',
    this.filter = const ImportFilter(),
    required this.phoneId,
    this.folderUri = '',
    this.folderLabel = '',
    this.mode = 'direct',
    this.groupName = 'DIRECT-LX-Lumix',
    String? groupPassword,
    this.autoUpdate = true,
    this.lastUpdateCheck = 0,
  }) : groupPassword = groupPassword ?? newGroupPassword();

  Map<String, Object> toJson() => {
        'ssid': ssid,
        'password': password,
        'address': address,
        'filter': filter.toJson(),
        'phoneId': phoneId,
        'folderUri': folderUri,
        'folderLabel': folderLabel,
        'mode': mode,
        'groupName': groupName,
        'groupPassword': groupPassword,
        'autoUpdate': autoUpdate,
        'lastUpdateCheck': lastUpdateCheck,
      };

  factory Settings.fromJson(Map<String, dynamic> j) => Settings(
        ssid: j['ssid'] as String? ?? '',
        password: j['password'] as String? ?? '',
        address: j['address'] as String? ?? '',
        filter: j['filter'] is Map ? ImportFilter.fromJson((j['filter'] as Map).cast()) : const ImportFilter(),
        phoneId: j['phoneId'] as String? ?? newPhoneId(),
        folderUri: j['folderUri'] as String? ?? '',
        folderLabel: j['folderLabel'] as String? ?? '',
        mode: j['mode'] as String? ?? 'direct',
        groupName: j['groupName'] as String? ?? 'DIRECT-LX-Lumix',
        groupPassword: j['groupPassword'] as String?,
        autoUpdate: j['autoUpdate'] as bool? ?? true,
        lastUpdateCheck: (j['lastUpdateCheck'] as num?)?.toInt() ?? 0,
      );

  /// Eight digits: short enough to type on a camera.
  static String newGroupPassword() {
    final r = Random.secure();
    return List.generate(8, (_) => r.nextInt(10)).join();
  }

  static String newPhoneId() {
    final r = Random.secure();
    String hex(int n) => List.generate(n, (_) => r.nextInt(16).toRadixString(16)).join();
    return '${hex(8)}-${hex(4)}-4${hex(3)}-${hex(4)}-${hex(12)}';
  }
}

/// Everything the screens share.
class AppState {
  final Directory dir;
  Settings settings;
  final ImportLedger ledger;

  /// The camera as last found on a link without a fixed address (Wi-Fi
  /// Direct, a shared network). Not kept across restarts.
  LumixAddress? found;

  /// The last lines of what was said to the camera, for the Log page.
  final ValueNotifier<List<String>> log = ValueNotifier(const []);

  /// Newer versions of the app.
  late final Updater updater = Updater(this);

  AppState._(this.dir, this.settings, this.ledger);

  static Future<AppState> open() async {
    final dir = await getApplicationSupportDirectory();
    final f = File(p.join(dir.path, 'settings.json'));
    Settings s;
    try {
      s = Settings.fromJson(jsonDecode(await f.readAsString()) as Map<String, dynamic>);
    } catch (_) {
      s = Settings(phoneId: Settings.newPhoneId());
    }
    final ledger = ImportLedger(File(p.join(dir.path, 'imported.json')));
    await ledger.load();
    await Directory(p.join(dir.path, 'incoming')).create(recursive: true);
    final st = AppState._(dir, s, ledger);
    await st.save();
    return st;
  }

  Future<void> save() async {
    final f = File(p.join(dir.path, 'settings.json'));
    await f.writeAsString(jsonEncode(settings.toJson()));
  }

  void addLog(String line) {
    final t = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp = '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
    final next = [...log.value, '$stamp $line'];
    log.value = next.length > 500 ? next.sublist(next.length - 500) : next;
  }

  /// Where a file is written while it downloads (made in [open]).
  Directory get workDir => Directory(p.join(dir.path, 'incoming'));
}
