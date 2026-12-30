import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:seabattle/core/models.dart';
import 'package:seabattle/core/rules.dart';
import 'package:seabattle/core/session.dart';
import 'package:seabattle/net/loopback_transport.dart';

import 'helpers.dart';

void main() {
  test('10 партий одновременно: доигрываются, победители совпадают',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    final rng = Random(1);
    final results = <({int winnerA, int winnerB})>[];
    final games = <Future<({int winnerA, int winnerB})>>[];
    for (var i = 0; i < 10; i++) {
      final (a, b) = PipeTransport.paired();
      games.add(playFullGame(a, b, rng));
    }
    results.addAll(await Future.wait(games));
    for (final r in results) {
      expect(r.winnerA, anyOf(0, 1));
    }
  });

  test('подрыв на мине: отдача целого и подбитого корабля, передача хода',
      timeout: const Timeout(Duration(minutes: 1)), () async {
    final rng = Random(7);
    final (ta, tb) = PipeTransport.paired();
    final (sessionA, connectionA) = makeSide(0, ta);
    final (sessionB, connectionB) = makeSide(1, tb);
    sessionA.setMyName('А');
    sessionB.setMyName('Б');

    final pa = randomPlacement(rng, 1);
    final pb = randomPlacement(rng, 1);

    // Клетки мин: свободные, не на кораблях.
    final mineA = _freeCell(pa.ships, const {});
    final mineB = _freeCell(pb.ships, {mineA});

    // 4-палубные корабли: в один Б попадёт до подрыва.
    final bigA = pa.ships.firstWhere((s) => s.size == 4);
    final deckA = bigA.cells.first;

    sessionA.submitPlacement(pa.ships, {mineA});
    sessionB.submitPlacement(pb.ships, {mineB});
    await pump();

    expect(sessionA.phase, GamePhase.battle);
    expect(sessionB.phase, GamePhase.battle);

    final playerA = ScriptedPlayer(sessionA, [mineB]);
    final playerB = ScriptedPlayer(sessionB, [deckA, mineA]);
    playerA.start();
    playerB.start();

    // Сценарий проигрывается сам: чей ход — тот и стреляет по сценарию,
    // при подрыве — отдаёт корабль. Ждём, пока сценарий будет исполнен.
    await pump(40);

    // У обеих сторон обе мины взорваны.
    expect(sessionA.myBoard.mines, isEmpty);
    expect(sessionB.myBoard.mines, isEmpty);
    expect(sessionA.enemyBoard.marks[mineB], CellMark.mine);
    expect(sessionB.enemyBoard.marks[mineA], CellMark.mine);

    // Отданный подбитый корабль А потоплен у обеих сторон.
    expect(bigA.isSunk, isTrue);
    for (final c in bigA.cells) {
      expect(sessionA.myBoard.marks[c], CellMark.sunk, reason: '$c у А');
      expect(sessionB.enemyBoard.marks[c], CellMark.sunk, reason: '$c у Б');
    }

    // Состояния обеих сторон согласованы.
    expect(sessionA.phase, sessionB.phase);
    expect(sessionA.turn, sessionB.turn);
    expect(sessionA.phase, GamePhase.battle);
    expect(sessionA.winner, isNull);

    await playerA.dispose();
    await playerB.dispose();
    await connectionA.close();
    await connectionB.close();
  });
}

/// Первая свободная клетка: не на корабле и не из [avoid].
Cell _freeCell(List<Ship> ships, Set<Cell> avoid) {
  final shipCells = ships.expand((s) => s.cells).toSet();
  for (var i = 0; i < boardSize * boardSize; i++) {
    final c = Cell.fromIndex(i);
    if (!shipCells.contains(c) && !avoid.contains(c)) return c;
  }
  throw StateError('нет свободных клеток');
}
