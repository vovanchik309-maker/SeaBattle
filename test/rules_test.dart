import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:seabattle/core/models.dart';
import 'package:seabattle/core/rules.dart';

void main() {
  group('randomPlacement', () {
    test('100 случайных расстановок валидны', () {
      final rng = Random(42);
      for (var i = 0; i < 100; i++) {
        final mineCount = i % 3 + 1;
        final p = randomPlacement(rng, mineCount);
        final error = validatePlacement(p.ships, p.mines);
        expect(error, isNull, reason: 'расстановка #$i: $error');
        expect(p.mines.length, mineCount);
      }
    });
  });

  group('validateGeometry', () {
    test('корабли на расстоянии — нормально', () {
      final a = Ship(0, [const Cell(0, 0)]);
      final b = Ship(1, [const Cell(2, 0)]);
      expect(validateGeometry([a, b], {}), isNull);
    });

    test('касание по диагонали запрещено', () {
      final a = Ship(0, [const Cell(0, 0)]);
      final b = Ship(1, [const Cell(1, 1)]);
      expect(validateGeometry([a, b], {}), isNotNull);
    });

    test('касание вплотную запрещено', () {
      final a = Ship(0, [const Cell(0, 0)]);
      final b = Ship(1, [const Cell(1, 0)]);
      expect(validateGeometry([a, b], {}), isNotNull);
    });

    test('мина не может стоять на корабле', () {
      final a = Ship(0, [const Cell(3, 3)]);
      expect(validateGeometry([a], {const Cell(3, 3)}), isNotNull);
      expect(validateGeometry([a], {const Cell(0, 0)}), isNull);
    });
  });

  group('applyShot', () {
    test('выстрел в мину взрывает её, корабли не задеты', () {
      final board = Board();
      board.ships.add(Ship(0, [const Cell(9, 9)]));
      board.mines.add(const Cell(0, 0));
      final r = applyShot(board, const Cell(0, 0));
      expect(r.outcome, ShotOutcome.mine);
      expect(board.mines, isEmpty);
      expect(board.marks[const Cell(0, 0)], CellMark.mine);
      expect(board.ships.first.isSunk, isFalse);
    });

    test('попадание, потопление и авто-обводка', () {
      final board = Board();
      final ship = Ship(0, [const Cell(2, 2), const Cell(2, 3)]);
      board.ships.add(ship);
      final r1 = applyShot(board, const Cell(2, 2));
      expect(r1.outcome, ShotOutcome.hit);
      expect(board.marks[const Cell(2, 2)], CellMark.hit);
      expect(ship.isSunk, isFalse);

      final r2 = applyShot(board, const Cell(2, 3));
      expect(r2.outcome, ShotOutcome.sunk);
      expect(board.marks[const Cell(2, 3)], CellMark.sunk);
      // Обводка вокруг потопленного корабля помечена промахами.
      expect(board.marks[const Cell(1, 1)], CellMark.miss);
      expect(board.marks[const Cell(3, 4)], CellMark.miss);
      expect(r2.ringCells, contains(const Cell(1, 1)));
      expect(r2.wonGame, isTrue);
    });

    test('повторный выстрел в подбитую палубу — промах', () {
      final board = Board();
      board.ships.add(Ship(0, [const Cell(5, 5)]));
      applyShot(board, const Cell(5, 5));
      final r = applyShot(board, const Cell(5, 5));
      expect(r.outcome, ShotOutcome.miss);
    });

    test('повторный выстрел в пустую клетку — промах', () {
      final board = Board();
      applyShot(board, const Cell(1, 1));
      final r = applyShot(board, const Cell(1, 1));
      expect(r.outcome, ShotOutcome.miss);
    });

    test('авто-обводка не трогает мины', () {
      final board = Board();
      board.ships.add(Ship(0, [const Cell(2, 2)]));
      board.mines.add(const Cell(1, 1));
      applyShot(board, const Cell(2, 2));
      expect(board.marks.containsKey(const Cell(1, 1)), isFalse);
      expect(board.mines, contains(const Cell(1, 1)));
    });
  });

  group('applySurrenderShip', () {
    test('целый корабль отдан целиком', () {
      final board = Board();
      final ship = Ship(0, [const Cell(4, 4), const Cell(4, 5)]);
      board.ships.add(ship);
      final r = applySurrenderShip(board, ship);
      expect(ship.isSunk, isTrue);
      expect(board.marks[const Cell(4, 4)], CellMark.sunk);
      expect(board.marks[const Cell(4, 5)], CellMark.sunk);
      expect(board.marks[const Cell(3, 3)], CellMark.miss);
      expect(r.wonGame, isTrue);
    });

    test('подбитый корабль тоже можно отдать', () {
      final board = Board();
      final ship = Ship(0, [
        const Cell(0, 0),
        const Cell(0, 1),
        const Cell(0, 2),
      ]);
      board.ships.add(ship);
      board.ships.add(Ship(1, [const Cell(9, 9)]));
      ship.damaged.add(const Cell(0, 1));
      final r = applySurrenderShip(board, ship);
      expect(ship.isSunk, isTrue);
      expect(board.marks[const Cell(0, 0)], CellMark.sunk);
      expect(board.marks[const Cell(0, 2)], CellMark.sunk);
      expect(r.wonGame, isFalse); // второй корабль ещё жив
    });
  });
}
