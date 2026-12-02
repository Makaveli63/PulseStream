// SPDX-License-Identifier: AGPL-3.0-only
import 'package:flutter_test/flutter_test.dart';
import 'package:playbridge/widgets/stats_overlay.dart';

void main() {
  test('data usage formatting', () {
    expect(StatsOverlay.formatData(0), '0 Mo');
    expect(StatsOverlay.formatData(245e6), '245 Mo');
    expect(StatsOverlay.formatData(999e6), '999 Mo');
    expect(StatsOverlay.formatData(1234e6), '1,23 Go');
    // 8 Mb/s for one hour (+0.1 Mb/s audio) is about 3.6 GB
    expect(StatsOverlay.formatData((8 + 0.1) * 1e6 / 8 * 3600), '3,65 Go');
  });
}
