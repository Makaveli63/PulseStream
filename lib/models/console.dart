// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:typed_data';

import '../services/game_art.dart';
import '../util/bytes.dart';

/// A console paired with this device (result of the registration).
class RegisteredConsole {
  RegisteredConsole({
    required this.mac,
    required this.nickname,
    required this.host,
    required this.ps5,
    required this.target,
    required this.registKeyHex,
    required this.morningHex,
    this.manualHost = false,
    this.duidHex,
    this.lastGame,
    DateTime? registeredAt,
  }) : registeredAt = registeredAt ?? DateTime.now();

  factory RegisteredConsole.fromJson(Map<String, dynamic> j) => RegisteredConsole(
    mac: j['mac'] as String,
    nickname: j['nickname'] as String? ?? 'PlayStation',
    host: j['host'] as String? ?? '',
    ps5: j['ps5'] as bool? ?? true,
    target: j['target'] as int? ?? 0,
    registKeyHex: j['regist_key'] as String,
    morningHex: j['morning'] as String,
    manualHost: j['manual_host'] as bool? ?? false,
    registeredAt: DateTime.tryParse(j['registered_at'] as String? ?? ''),
    duidHex: j['duid'] as String?,
    lastGame: j['last_game'] is Map ? GameInfo.fromJson((j['last_game'] as Map).cast<String, dynamic>()) : null,
  );

  /// Console MAC address in hex, matches the discovery "host-id".
  final String mac;
  String nickname;

  /// Last known address (IP or hostname).
  String host;
  final bool ps5;
  final int target;
  final String registKeyHex;
  final String morningHex;

  /// When true the host is a user-provided address (other network / internet)
  /// that is probed by unicast discovery.
  bool manualHost;

  /// PSN device id: lets the console be reached over the Internet.
  String? duidHex;

  /// Game running / last launched on this console (for the background art).
  GameInfo? lastGame;
  final DateTime registeredAt;

  Uint8List get registKey => hexToBytes(registKeyHex);
  Uint8List get morning => hexToBytes(morningHex);

  Map<String, dynamic> toJson() => {
    'mac': mac,
    'nickname': nickname,
    'host': host,
    'ps5': ps5,
    'target': target,
    'regist_key': registKeyHex,
    'morning': morningHex,
    'manual_host': manualHost,
    'registered_at': registeredAt.toIso8601String(),
    if (duidHex != null) 'duid': duidHex,
    if (lastGame != null) 'last_game': lastGame!.toJson(),
  };
}
