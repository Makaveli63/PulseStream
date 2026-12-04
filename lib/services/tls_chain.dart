import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Reads the certificate chain a server sends, as DER blobs (leaf first).
///
/// Dart's SecureSocket only exposes the leaf certificate. Some Sony servers
/// send their intermediate certificate and others behind the same name don't,
/// and their certificates carry no "CA issuers" address to download it from.
/// So the chain is read from a plain TLS 1.2 handshake, where the Certificate
/// message travels unencrypted, then the connection is dropped.
Future<List<Uint8List>> fetchTlsChain(String host, {int port = 443, Duration timeout = const Duration(seconds: 6)}) async {
  final sock = await Socket.connect(host, port, timeout: timeout);
  try {
    sock.add(_clientHello(host));
    await sock.flush();
    final buf = BytesBuilder(copy: false);
    var hs = Uint8List(0); // handshake bytes collected so far
    var recs = Uint8List(0);
    await for (final chunk in sock.timeout(timeout)) {
      buf.add(chunk);
      recs = Uint8List.fromList([...recs, ...buf.takeBytes()]);
      // complete TLS records
      var off = 0;
      while (recs.length - off >= 5) {
        final type = recs[off], len = (recs[off + 3] << 8) | recs[off + 4];
        if (recs.length - off - 5 < len) break;
        if (type == 21) throw const SocketException('TLS alert');
        if (type == 22) hs = Uint8List.fromList([...hs, ...recs.sublist(off + 5, off + 5 + len)]);
        off += 5 + len;
      }
      recs = recs.sublist(off);
      // handshake messages
      var p = 0;
      while (hs.length - p >= 4) {
        final t = hs[p], l = (hs[p + 1] << 16) | (hs[p + 2] << 8) | hs[p + 3];
        if (hs.length - p - 4 < l) break;
        if (t == 11) return _certs(hs.sublist(p + 4, p + 4 + l));
        if (t == 14) return const []; // ServerHelloDone without certificate
        p += 4 + l;
      }
    }
    return const [];
  } finally {
    sock.destroy();
  }
}

List<Uint8List> _certs(Uint8List m) {
  final out = <Uint8List>[];
  final total = (m[0] << 16) | (m[1] << 8) | m[2];
  var p = 3;
  while (p + 3 <= math.min(m.length, 3 + total)) {
    final l = (m[p] << 16) | (m[p + 1] << 8) | m[p + 2];
    p += 3;
    if (p + l > m.length) break;
    out.add(m.sublist(p, p + l));
    p += l;
  }
  return out;
}

Uint8List _clientHello(String host) {
  final rnd = math.Random.secure();
  List<int> u16(int v) => [(v >> 8) & 0xff, v & 0xff];
  List<int> vec16(List<int> b) => [...u16(b.length), ...b];
  final name = host.codeUnits;
  final ext = <int>[
    // server_name
    ...u16(0), ...vec16(vec16([0, ...vec16(name)])),
    // supported_groups: x25519, secp256r1, secp384r1
    ...u16(10), ...vec16(vec16([0x00, 0x1d, 0x00, 0x17, 0x00, 0x18])),
    // ec_point_formats: uncompressed
    ...u16(11), ...vec16([1, 0]),
    // signature_algorithms
    ...u16(13), ...vec16(vec16([0x04, 0x03, 0x08, 0x04, 0x04, 0x01, 0x05, 0x03, 0x08, 0x05, 0x05, 0x01, 0x08, 0x06, 0x06, 0x01, 0x02, 0x01])),
    // renegotiation_info (empty)
    ...u16(0xff01), ...vec16([0]),
  ];
  const suites = [0xc02b, 0xc02f, 0xc02c, 0xc030, 0xcca9, 0xcca8, 0xc013, 0xc014, 0x009c, 0x009d, 0x002f, 0x0035];
  final body = <int>[
    0x03, 0x03, // TLS 1.2
    ...List.generate(32, (_) => rnd.nextInt(256)),
    0, // no session id
    ...vec16([for (final s in suites) ...u16(s)]),
    1, 0, // no compression
    ...vec16(ext),
  ];
  final hello = [1, (body.length >> 16) & 0xff, (body.length >> 8) & 0xff, body.length & 0xff, ...body];
  return Uint8List.fromList([22, 0x03, 0x01, ...u16(hello.length), ...hello]);
}
