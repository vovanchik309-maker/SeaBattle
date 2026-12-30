     ///rules
	 /// Правила «Морского боя»: расстановка, выстрелы, мины, отдача корабля.
library;

import 'dart:math';

import 'models.dart';

/// Проверка расстановки одного игрока: состав флота, границы, форма,
/// отсутствие касаний (даже по диагонали) и корректность мин.
///
/// Возвращает null, если всё в порядке, иначе текст ошибки.
String? validatePlacement(List<Ship> ships, Set<Cell> mines) =>
    validateComposition(ships) ?? validateGeometry(ships, mines);

/// Проверка состава флота: 1×4, 2×3, 3×2, 4×1.
String? validateComposition(List<Ship> ships) {
  final sizes = ships.map((s) => s.size).toList()..sort();
  final expected = [...fleet]..sort();
  if (sizes.length != expected.length) {
    return 'кораблей ${sizes.length}, а должно быть ${expected.length}';
  }
  for (var i = 0; i < sizes.length; i++) {
    if (sizes[i] != expected[i]) return 'неверный состав флота';
  }
  return null;
}

/// Проверка геометрии: границы, форма кораблей, касания и мины.
String? validateGeometry(List<Ship> ships, Set<Cell> mines) {
  final occupied = <Cell>{};
  for (final ship in ships) {
    // Форма: все палубы на одной линии без пропусков.
    final xs = ship.cells.map((c) => c.x).toSet();
    final ys = ship.cells.map((c) => c.y).toSet();
    if (xs.length > 1 && ys.length > 1) return 'корабль изогнут';
    if (xs.length > 1) {
      final sorted = ship.cells.map((c) => c.x).toList()..sort();
      for (var i = 1; i < sorted.length; i++) {
        if (sorted[i] != sorted[i - 1] + 1) return 'пропуск в корабле';
      }
    } else if (ys.length > 1) {
      final sorted = ship.cells.map((c) => c.y).toList()..sort();
      for (var i = 1; i < sorted.length; i++) {
        if (sorted[i] != sorted[i - 1] + 1) return 'пропуск в корабле';
      }
    }
    for (final c in ship.cells) {
      if (!c.inBounds) return 'палуба за границей поля';
      if (occupied.contains(c)) return 'корабли пересекаются';
      occupied.add(c);
    }
  }
  // Касания: каждая пара клеток разных кораблей не ближе 2 по Чебышёву.
  for (var a = 0; a < ships.length; a++) {
    for (var b = a + 1; b < ships.length; b++) {
      for (final ca in ships[a].cells) {
        for (final cb in ships[b].cells) {
          if (ca.chebyshevTo(cb) < 2) return 'корабли касаются';
        }
      }
    }
  }
  for (final m in mines) {
    if (!m.inBounds) return 'мина за границей поля';
    if (occupied.contains(m)) return 'мина стоит на корабле';
    if (mines.length > maxMineCount) return 'слишком много мин';
  }
  return null;
}

/// Случайная корректная расстановка: корабли + мины на пустых клетках.
///
/// Мины тоже не касаются кораблей? Нет: по правилам мина ставится на любую
/// пустую клетку, в том числе рядом с кораблём. Здесь она просто не на корабле.
class Placement {
  final List<Ship> ships;
  final Set<Cell> mines;
  const Placement(this.ships, this.mines);
}


Placement randomPlacement(Random rng, int mineCount) {
  if (mineCount < minMineCount || mineCount > maxMineCount) {
    throw ArgumentError.value(mineCount, 'mineCount');
  }

  for (var attempt = 0; attempt < 1000; attempt++) {
    final ships = <Ship>[];
    final occupied = <Cell>{};

    var failed = false;

    for (final size in fleet) {
      var placed = false;

      for (var try_ = 0; try_ < 1000 && !placed; try_++) {
        final horizontal = rng.nextBool();

        final x = rng.nextInt(
          horizontal ? boardSize - size + 1 : boardSize,
        );
        final y = rng.nextInt(
          horizontal ? boardSize : boardSize - size + 1,
        );

        final cells = <Cell>[];

        for (var i = 0; i < size; i++) {
          cells.add(
            Cell(
              horizontal ? x + i : x,
              horizontal ? y : y + i,
            ),
          );
        }

        final withRing = <Cell>{};

        for (final c in cells) {
          withRing.add(c);
          withRing.addAll(c.neighbours());
        }

        if (withRing.any(occupied.contains)) continue;

        ships.add(Ship(ships.length, cells));
        occupied.addAll(withRing);
        placed = true;
      }

      if (!placed) {
        failed = true;
        break;
      }
    }

    if (failed) continue;

    final freeCells = <Cell>[];

    for (var i = 0; i < boardSize * boardSize; i++) {
      final c = Cell.fromIndex(i);
      if (!occupied.contains(c)) freeCells.add(c);
    }

    if (freeCells.length < mineCount) continue;

    freeCells.shuffle(rng);
    final mines = freeCells.take(mineCount).toSet();

    return Placement(ships, mines);
  }

  throw StateError(
    'Не удалось создать расстановку за 1000 попыток',
  );
}


/// Обводка вокруг потопленного корабля: пустые клетки без отметок и без мин
/// (мины остаются скрытыми) помечаются промахом.
List<Cell> markRingAsMiss(Board board, Iterable<Cell> shipCells) {
  final ring = <Cell>[];
  final seen = <Cell>{};
  for (final c in shipCells) {
    for (final n in c.neighbours()) {
      if (!seen.add(n)) continue;
      if (board.marks.containsKey(n)) continue;
      if (board.mines.contains(n)) continue;
      if (board.shipAt(n) != null) continue; // на всякий случай
      board.marks[n] = CellMark.miss;
      ring.add(n);
    }
  }
  return ring;
}

/// Применяет выстрел attacker'а по доске defender'а и возвращает подробности.
///
/// Изменяет [board] (отметки, повреждения корабля, взорванные мины).
ShotResult applyShot(Board board, Cell cell) {
  assert(cell.inBounds);
  // 1. Мина: взрывается, отдача корабля — на стороне стрелявшего.
  if (board.mines.remove(cell)) {
    board.marks[cell] = CellMark.mine;
    return ShotResult(outcome: ShotOutcome.mine, cell: cell);
  }
  // 2. Корабль.
  final ship = board.shipAt(cell);
  if (ship != null) {
    if (ship.damaged.contains(cell)) {
      // Повторный выстрел в подбитую палубу — считается промахом,
      // ход переходит сопернику.
      return ShotResult(outcome: ShotOutcome.miss, cell: cell);
    }
    ship.damaged.add(cell);
    if (ship.isSunk) {
      for (final c in ship.cells) {
        board.marks[c] = CellMark.sunk;
      }
      final ring = markRingAsMiss(board, ship.cells);
      return ShotResult(
        outcome: ShotOutcome.sunk,
        cell: cell,
        shipId: ship.id,
        sunkShipCells: List.of(ship.cells),
        ringCells: ring,
        wonGame: !board.hasFloatingShips,
      );
    }
    board.marks[cell] = CellMark.hit;
    return ShotResult(outcome: ShotOutcome.hit, cell: cell, shipId: ship.id);
  }
  // 3. Пустая клетка — промах.
  board.marks[cell] = CellMark.miss;
  return ShotResult(outcome: ShotOutcome.miss, cell: cell);
}

/// Игрок отдаёт корабль после подрыва на мине: корабль целиком взрывается.
///
/// Тот же эффект, что и добивание: все палубы помечаются потопленными,
/// вокруг — авто-обводка. Отдать можно и целый, и подбитый корабль.
ShotResult applySurrenderShip(Board board, Ship ship) {
  assert(!ship.isSunk, 'потопленный корабль нельзя отдать');
  for (final c in ship.cells) {
    ship.damaged.add(c);
    board.marks[c] = CellMark.sunk;
  }
  final ring = markRingAsMiss(board, ship.cells);
  return ShotResult(
    outcome: ShotOutcome.sunk,
    cell: ship.cells.first,
    shipId: ship.id,
    sunkShipCells: List.of(ship.cells),
    ringCells: ring,
    wonGame: !board.hasFloatingShips,
  );
}
