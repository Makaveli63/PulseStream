import 'package:flutter_test/flutter_test.dart';
import 'package:playbridge/services/game_art.dart';

void main() {
  test('PSN play duration', () {
    expect(GameArt.parseDurationMinutes('PT61H23M10S'), 61 * 60 + 23);
    expect(GameArt.parseDurationMinutes('PT45M'), 45);
    expect(GameArt.parseDurationMinutes('P2DT3H'), 2 * 1440 + 180);
    expect(GameArt.parseDurationMinutes('PT12.5S'), 0);
    expect(GameArt.parseDurationMinutes(null), null);
    expect(const GameInfo(titleId: 'x', name: 'y', playMinutes: 3683).playTimeLabel, '61 h de jeu');
  });
}
