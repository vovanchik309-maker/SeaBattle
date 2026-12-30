
/// Общие помощники для тестов: связка транспорт→сессия и игроки-автоматы.
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:seabattle/core/models.dart';
import 'package:seabattle/core/rules.dart';
import 'package:seabattle/core/session.dart';
import 'package:seabattle/net/connection.dart';
import 'package:seabattle/net/transport.dart';

/// Небольшая пауза: события сессии доставляются асинхронно.
Future<void> pump([int times = 3]) async {
  for (var i = 0; i < times; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// Сторона связи: транспорт → соединение → сессия.
(GameSession, GameConnection) makeSide(int index, Transport transport) {
  final connection = GameConnection(transport);
  final session = GameSession(myIndex: index, send: connection.send);
  connection.messages.listen(session.handle);
  return (session, connection);
}

/// Игрок по сценарию: стреляет по списку клеток, корабль для отдачи
/// выбирает подбитый (если есть), иначе первый уцелевший.
class ScriptedPlayer {
  ScriptedPlayer(this.session, this.script);

  final GameSession session;
  final List<Cell> script;
  int _i = 0;
  bool _stepping = false;
  StreamSubscription<SessionEvent>? _sub;

  void start() {
    _sub = session.events.listen((_) => _step());
    _step();
  }

  void _step() {
    if (_stepping) return;
    _stepping = true;

    try {
      final s = session;
      if (s.phase == GamePhase.finished) return;

      if (s.mustChooseShip) {
        final ships = s.myBoard.surrenderableShips;
        if (ships.isEmpty) return;

        final damaged = ships.where((x) => x.damaged.isNotEmpty).toList();
        s.surrenderShip((damaged.isNotEmpty ? damaged : ships).first.id);
        return;
      }

      if (!s.isMyTurn) return;

      while (_i < script.length) {
        final cell = script[_i++];
        final mark = s.enemyBoard.marks[cell];

        if (mark != null && mark != CellMark.unknown) {
          continue;
        }

        s.shoot(cell);
        return;
      }
    } finally {
      _stepping = false;
    }
  }

  Future<void> dispose() => _sub?.cancel() ?? Future<void>.value();
}

/// Игрок-автомат: стреляет по случайным неизвестным клеткам,
/// при подрыве на мине отдаёт случайный уцелевший корабль.
class AutoPlayer {
  AutoPlayer(this.session) {
    _sub = session.events.listen((_) => _step());
  }

  final GameSession session;
  final Random _rng = Random();
  StreamSubscription<SessionEvent>? _sub;

  void start() => _step();

  void _step() {
    final s = session;
    if (s.phase == GamePhase.finished) return;

    if (s.mustChooseShip) {
      final ships = s.myBoard.surrenderableShips;
      if (ships.isNotEmpty) {
        s.surrenderShip(ships[_rng.nextInt(ships.length)].id);
      }
      return;
    }

    if (s.isMyTurn) {
      final enemy = s.enemyBoard;
      final unknown = <Cell>[];

      for (var i = 0; i < boardSize * boardSize; i++) {
        final c = Cell.fromIndex(i);
        final mark = enemy.marks[c];
        if (mark == null || mark == CellMark.unknown) {
          unknown.add(c);
        }
      }

      if (unknown.isNotEmpty) {
        s.shoot(unknown[_rng.nextInt(unknown.length)]);
      }
    }
  }

  Future<void> dispose() => _sub?.cancel() ?? Future<void>.value();
}

/// Полная партия двух сессий поверх заданных транспортов.
/// Возвращает номера победителей с обеих сторон.
Future<({int winnerA, int winnerB})> playFullGame(
  Transport transportA,
  Transport transportB,
  Random rng,
) async {
  final (sessionA, connectionA) = makeSide(0, transportA);
  final (sessionB, connectionB) = makeSide(1, transportB);

  sessionA.setMyName('Игрок А');
  sessionB.setMyName('Игрок Б');

  final pa = randomPlacement(rng, 1);
  final pb = randomPlacement(rng, 1);

  sessionA.submitPlacement(pa.ships, pa.mines);
  sessionB.submitPlacement(pb.ships, pb.mines);

  final players = [AutoPlayer(sessionA), AutoPlayer(sessionB)];

  final gameOver = sessionA.events.firstWhere(
    (event) => event is GameOverEvent,
  );

  players[0].start();
  players[1].start();

  try {
    await gameOver.timeout(const Duration(seconds: 60));
    await pump();

    final result = (
      winnerA: sessionA.winner!,
      winnerB: sessionB.winner!,
    );

    expect(
      result.winnerB,
      result.winnerA,
      reason: 'стороны сошлись в победителе',
    );
    expect(result.winnerA, anyOf(0, 1));

    return result;
  } finally {
    await players[0].dispose();
    await players[1].dispose();
    await connectionA.close();
    await connectionB.close();
  }
}
