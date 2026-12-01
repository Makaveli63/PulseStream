// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';
import 'dart:typed_data';

Uint8List hexToBytes(String hex) {
  final clean = hex.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
  final out = Uint8List(clean.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

String bytesToHex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// Parses a PSN account ID given either as Base64 (as shown by chiaki /
/// PXPlay helpers, e.g. "aBcDeFgHiJk=") or as the decimal user id.
/// Returns 8 bytes (little endian) or null when invalid.
Uint8List? parsePsnAccountId(String input) {
  final s = input.trim();
  if (s.isEmpty) return null;
  if (RegExp(r'^\d+$').hasMatch(s)) {
    final value = BigInt.tryParse(s);
    if (value == null || value.bitLength > 64) return null;
    final out = Uint8List(8);
    var v = value;
    for (var i = 0; i < 8; i++) {
      out[i] = (v & BigInt.from(0xff)).toInt();
      v = v >> 8;
    }
    return out;
  }
  try {
    final bytes = base64.decode(base64.normalize(s));
    return bytes.length == 8 ? Uint8List.fromList(bytes) : null;
  } catch (_) {
    return null;
  }
}

String psnAccountIdToBase64(Uint8List bytes) => base64.encode(bytes);
