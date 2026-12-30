import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:seabattle/core/rules.dart';

void main() {
  test('Проверка создания одной расстановки', () {
    final rng = Random(1);

    final placement = randomPlacement(rng, 1);

    expect(placement.ships.length, 10);
    expect(placement.mines.length, 1);
  });
}