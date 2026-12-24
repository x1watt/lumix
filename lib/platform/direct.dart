/// Wi-Fi Direct on Android (Direct.kt), as one state the screens watch.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A nearby Wi-Fi Direct device.
class DirectPeer {
  final String name;
  final String address;

  /// available, invited, connected, failed, unavailable
  final String status;
  const DirectPeer(this.name, this.address, this.status);
}

/// How Wi-Fi Direct stands.
class DirectState {
  /// The name this phone has in the camera's list.
  final String myName;
  final List<DirectPeer> peers;

  /// A group exists (with or without the camera in it yet).
  final bool formed;

  /// This phone owns the group and hands out the addresses.
  final bool owner;
  final String ownerAddress;

  /// The group's network name and, when this phone owns it, its password.
  final String name;
  final String password;

  /// This phone's address in the group.
  final String localIp;

  /// Devices in the group, when this phone owns it.
  final List<String> clients;

  /// Their addresses, where Android tells them.
  final List<String> clientIps;

  const DirectState({
    this.myName = '',
    this.peers = const [],
    this.formed = false,
    this.owner = false,
    this.ownerAddress = '',
    this.name = '',
    this.password = '',
    this.localIp = '',
    this.clients = const [],
    this.clientIps = const [],
  });

  DirectState copy({String? myName, List<DirectPeer>? peers}) => DirectState(
        myName: myName ?? this.myName,
        peers: peers ?? this.peers,
        formed: formed,
        owner: owner,
        ownerAddress: ownerAddress,
        name: name,
        password: password,
        localIp: localIp,
        clients: clients,
        clientIps: clientIps,
      );
}

class Direct {
  static const _ch = MethodChannel('lumix/device');
  static const _events = EventChannel('lumix/direct');

  static final ValueNotifier<DirectState> state = ValueNotifier(const DirectState());
  static StreamSubscription<dynamic>? _sub;
  static void Function(String line)? _log;

  /// Makes the phone visible to the camera and opens the group
  /// [name]/[password] (leave [name] empty to stay visible only). Throws a
  /// [DirectError] when the phone cannot (no Wi-Fi Direct, permission refused).
  static Future<void> start({String name = '', String password = '', void Function(String line)? log}) async {
    _log = log;
    _sub ??= _events.receiveBroadcastStream().listen(_onEvent);
    try {
      await _ch.invokeMethod<void>('directStart', {'name': name, 'password': password});
    } on PlatformException catch (e) {
      throw DirectError(e.code);
    }
  }

  /// Asks a device from the list to connect.
  static Future<bool> connect(String address) async =>
      await _ch.invokeMethod<bool>('directConnect', {'address': address}) ?? false;

  /// Stops searching once the camera is found; the link stays.
  static Future<void> quiet() => _ch.invokeMethod<void>('directQuiet');

  /// Closes the group.
  static Future<void> stop() async {
    await _ch.invokeMethod<void>('directStop');
    state.value = DirectState(myName: state.value.myName);
  }

  static void _onEvent(dynamic e) {
    final m = (e as Map).cast<String, dynamic>();
    final s = state.value;
    switch (m['type']) {
      case 'me':
        state.value = s.copy(myName: m['name'] as String? ?? '');
      case 'peers':
        state.value = s.copy(peers: [
          for (final p in (m['list'] as List).cast<Map>())
            DirectPeer(p['name'] as String? ?? '', p['address'] as String? ?? '', p['status'] as String? ?? ''),
        ]);
      case 'link':
        final formed = m['formed'] == true;
        final next = DirectState(
          myName: s.myName,
          peers: s.peers,
          formed: formed,
          owner: m['owner'] == true,
          ownerAddress: m['ownerAddress'] as String? ?? '',
          name: m['name'] as String? ?? '',
          password: m['password'] as String? ?? '',
          localIp: m['localIp'] as String? ?? '',
          clients: ((m['clients'] as List?) ?? const []).cast<String>(),
          clientIps: ((m['clientIps'] as List?) ?? const []).cast<String>(),
        );
        if (formed != s.formed || next.owner != s.owner || next.clients.length != s.clients.length || next.localIp != s.localIp) {
          _log?.call(formed
              ? 'Wi-Fi Direct group "${next.name}": this phone is ${next.owner ? 'the owner' : 'a member, owner at ${next.ownerAddress}'}, '
                  'address ${next.localIp.isEmpty ? 'not yet given' : next.localIp}'
                  '${next.owner ? ', ${next.clients.length} joined' : ''}'
              : 'no Wi-Fi Direct group');
        }
        state.value = next;
      case 'state':
        _log?.call('Wi-Fi Direct ${m['on'] == true ? 'is on' : 'is off'}');
      case 'log':
        _log?.call('${m['line']}');
    }
  }
}

/// Why Wi-Fi Direct could not start: `unsupported` or `denied`.
class DirectError implements Exception {
  final String code;
  DirectError(this.code);

  String get message => switch (code) {
        'unsupported' => 'This phone has no Wi-Fi Direct.',
        'denied' => 'Android allows Wi-Fi Direct only to apps with the Nearby devices permission. Allow it for Lumix in the phone settings.',
        _ => 'Wi-Fi Direct is not available ($code).',
      };
}
