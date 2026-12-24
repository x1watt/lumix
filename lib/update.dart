/// Newer versions of this app, from its GitHub releases.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'app_state.dart';
import 'lumix/models.dart';
import 'platform/device.dart';

/// A release newer than the installed version.
class AppUpdate {
  final String version; // 0.4.1
  final Uri apk;
  final int size;
  final String notes;
  const AppUpdate(this.version, this.apk, this.size, this.notes);
}

/// Where the update stands, for the screens.
class UpdateStatus {
  /// idle, checking, downloading, ready, installing, failed
  final String stage;
  final AppUpdate? update;
  final double progress;
  final String message;
  const UpdateStatus(this.stage, {this.update, this.progress = 0, this.message = ''});
}

class Updater {
  static final latest = Uri.parse('https://api.github.com/repos/x1watt/lumix/releases/latest');

  final AppState st;
  final Uri source;
  final ValueNotifier<UpdateStatus> status = ValueNotifier(const UpdateStatus('idle'));
  File? _file;

  Updater(this.st, {Uri? source}) : source = source ?? latest;

  /// Is version [a] newer than [b]? Numbers compared part by part; a
  /// leading v and anything after + or - are ignored.
  static bool newer(String a, String b) {
    List<int> parts(String v) => v
        .replaceFirst(RegExp(r'^v'), '')
        .split(RegExp(r'[+-]'))
        .first
        .split('.')
        .map((x) => int.tryParse(x) ?? 0)
        .toList();
    final x = parts(a), y = parts(b);
    for (var i = 0; i < 3; i++) {
      final m = i < x.length ? x[i] : 0, n = i < y.length ? y[i] : 0;
      if (m != n) return m > n;
    }
    return false;
  }

  /// The update in a GitHub release (its JSON), if it is newer than
  /// [current] and carries an APK.
  static AppUpdate? fromRelease(Map<String, dynamic> release, String current) {
    final tag = release['tag_name'] as String? ?? '';
    if (release['draft'] == true || release['prerelease'] == true || !newer(tag, current)) return null;
    for (final a in (release['assets'] as List? ?? const []).cast<Map<String, dynamic>>()) {
      final name = a['name'] as String? ?? '';
      final url = Uri.tryParse(a['browser_download_url'] as String? ?? '');
      if (name.endsWith('.apk') && url != null) {
        return AppUpdate(tag.replaceFirst(RegExp(r'^v'), ''), url, (a['size'] as num?)?.toInt() ?? 0,
            release['body'] as String? ?? '');
      }
    }
    return null;
  }

  /// At start: once in twelve hours, when Settings allows it, look for a
  /// newer version and download it. Says nothing when there is none or
  /// the phone is offline.
  Future<void> auto() async {
    final s = st.settings;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!s.autoUpdate || now - s.lastUpdateCheck < const Duration(hours: 12).inMilliseconds) return;
    await check(quiet: true);
  }

  /// Looks now. With an update, downloads it and ends in `ready`.
  Future<void> check({bool quiet = false}) async {
    if (const {'checking', 'downloading', 'installing'}.contains(status.value.stage)) return;
    final current = await Device.appVersion();
    if (current.isEmpty) return;
    status.value = const UpdateStatus('checking');
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await http.getUrl(source);
      req.headers.set(HttpHeaders.userAgentHeader, 'lumix-android');
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final res = await req.close().timeout(const Duration(seconds: 15));
      final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) throw LumixException('The release list answered HTTP ${res.statusCode}.');
      st.settings.lastUpdateCheck = DateTime.now().millisecondsSinceEpoch;
      await st.save();
      final update = fromRelease(jsonDecode(body) as Map<String, dynamic>, current);
      if (update == null) {
        status.value = UpdateStatus('idle', message: quiet ? '' : 'Version $current is the newest.');
        return;
      }
      st.addLog('update: version ${update.version} is available (installed: $current)');
      await _download(http, update);
    } catch (e) {
      st.addLog('update: $e');
      status.value = UpdateStatus(quiet ? 'idle' : 'failed',
          message: quiet ? '' : (e is LumixException ? e.message : 'Could not look for updates. Check the internet connection.'));
    } finally {
      http.close(force: true);
    }
  }

  Future<void> _download(HttpClient http, AppUpdate u) async {
    final file = File(p.join(st.dir.path, 'update', 'lumix-${u.version}.apk'));
    await file.parent.create(recursive: true);
    // Older downloads are of no use any more.
    await for (final e in file.parent.list()) {
      if (e.path != file.path) await e.delete(recursive: true);
    }
    if (!(u.size > 0 && await file.exists() && await file.length() == u.size)) {
      status.value = UpdateStatus('downloading', update: u);
      final req = await http.getUrl(u.apk);
      req.headers.set(HttpHeaders.userAgentHeader, 'lumix-android');
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) throw LumixException('The download answered HTTP ${res.statusCode}.');
      final part = File('${file.path}.part');
      final sink = part.openWrite();
      var got = 0;
      final total = u.size > 0 ? u.size : res.contentLength;
      try {
        await for (final chunk in res.timeout(const Duration(seconds: 30))) {
          sink.add(chunk);
          got += chunk.length;
          if (total > 0) status.value = UpdateStatus('downloading', update: u, progress: got / total);
        }
      } finally {
        await sink.close();
      }
      if (u.size > 0 && got != u.size) throw LumixException('The download was cut short.');
      await part.rename(file.path);
    }
    _file = file;
    status.value = UpdateStatus('ready', update: u);
  }

  /// Hands the downloaded version to Android.
  Future<void> install() async {
    final u = status.value.update;
    final f = _file;
    if (u == null || f == null) return;
    status.value = UpdateStatus('installing', update: u);
    try {
      await Device.installApk(f.path);
      // Android shows its question, or restarts the app with the new version.
      status.value = UpdateStatus('ready', update: u);
    } catch (e) {
      st.addLog('update: $e');
      status.value = UpdateStatus('failed', update: u, message: e is LumixException ? e.message : '$e');
    }
  }
}
