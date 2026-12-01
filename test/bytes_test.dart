import 'package:flutter_test/flutter_test.dart';
import 'package:playbridge/util/bytes.dart';

void main() {
  test('hex round trip', () {
    final b = hexToBytes('00ff10ab');
    expect(b, [0, 255, 16, 171]);
    expect(bytesToHex(b), '00ff10ab');
  });

  test('PSN account id: decimal -> 8 bytes little endian', () {
    final b = parsePsnAccountId('1234567890123456789')!;
    expect(b.length, 8);
    var v = BigInt.zero;
    for (var i = 7; i >= 0; i--) {
      v = (v << 8) | BigInt.from(b[i]);
    }
    expect(v, BigInt.parse('1234567890123456789'));
  });

  test('PSN account id: base64', () {
    final b = parsePsnAccountId('AQIDBAUGBwg=')!;
    expect(b, [1, 2, 3, 4, 5, 6, 7, 8]);
    expect(psnAccountIdToBase64(b), 'AQIDBAUGBwg=');
  });

  test('PSN account id: invalid', () {
    expect(parsePsnAccountId(''), isNull);
    expect(parsePsnAccountId('abc'), isNull);
    expect(parsePsnAccountId('99999999999999999999999'), isNull);
  });
}
