/// Ход партии: одинаковое состояние у обоих игроков, входы приходят по сети.
///
/// Игрок 0 — создатель игры, игрок 1 — гость. Экран читает [boards],
/// [phase], [turn] и слушает поток [events] для анимаций.
library;

import 'dart:async';

import 'models.dart';
import 'protocol.dart';
import 'rules.dart';

enum GamePhase {
  waitingPlacement,
  battle,
  awaitingGiveShip,
  finished,
}

/// События для интерфейса и бота.
sealed class SessionEvent {}

class ShotEvent extends SessionEvent {
  final int byIndex;
  final ShotResult result;

  ShotEvent(this.byIndex, this.result);
}

class ShipSurrenderEvent extends SessionEvent {
  final int byIndex;
  final ShotResult result;

  ShipSurrenderEvent(this.byIndex, this.result);
}

class PhaseEvent extends SessionEvent {
  final GamePhase phase;

  PhaseEvent(this.phase);
}

class GameOverEvent extends SessionEvent {
  final int winnerIndex;
  final String reason;

  GameOverEvent(this.winnerIndex, this.reason);
}

/// Партия целиком: две доски, очередь хода, мины, отдача кораблей.
class GameSession {
  GameSession({
    required this.myIndex,
    required void Function(Msg msg) send,
  }) : _send = send {
    if (myIndex != 0 && myIndex != 1) {
      throw ArgumentError.value(myIndex, 'myIndex');
    }
  }

  /// 0 — создатель игры, 1 — гость.
  final int myIndex;
  final void Function(Msg msg) _send;

  final List<Board> boards = [Board(), Board()];
  final List<String> names = ['Игрок 1', 'Игрок 2'];
  final List<bool> placed = [false, false];

  int mineCount = defaultMineCount;
  GamePhase phase = GamePhase.waitingPlacement;
  int turn = 0;

  int? _pendingShooter;
  int? winner;
  String? winReason;

  // --- Статистика по игрокам: [0] — создатель, [1] — гость. ---
  // Считаем фактические выстрелы (shoot / _onRemoteShot), а не разметку
  // доски. Авто-обводка вокруг потопленного корабля и отдача корабля
  // после мины в статистику не попадают.
  final List<int> _shots = [0, 0];
  final List<int> _hits = [0, 0];
  final List<int> _misses = [0, 0];
  final List<int> _mineBlasts = [0, 0];

  final StreamController<SessionEvent> _events =
      StreamController<SessionEvent>.broadcast();

  Stream<SessionEvent> get events => _events.stream;

  Board get myBoard => boards[myIndex];

  Board get enemyBoard => boards[myIndex == 0 ? 1 : 0];

  String get enemyName => names[myIndex == 0 ? 1 : 0];

  bool get isMyTurn =>
      phase == GamePhase.battle && turn == myIndex;

  bool get mustChooseShip =>
      phase == GamePhase.awaitingGiveShip &&
      _pendingShooter == myIndex;

  bool get enemyChoosingShip =>
      phase == GamePhase.awaitingGiveShip &&
      _pendingShooter != myIndex;

  // --- Геттеры статистики (для экрана результата). ---

  /// Всего выстрелов игрока [player] (включая мины).
  int shotsOf(int player) => _shots[player];

  /// Попаданий по кораблям (hit или sunk).
  int hitsOf(int player) => _hits[player];

  /// Реальных промахов (без авто-обводки).
  int missesOf(int player) => _misses[player];

  /// Подрывов на минах.
  int mineBlastsOf(int player) => _mineBlasts[player];

  /// Доля попаданий от всех выстрелов (0..1).
  double hitRateOf(int player) {
    final s = _shots[player];
    return s == 0 ? 0.0 : _hits[player] / s;
  }

  void _recordShot(int player, ShotResult result) {
    _shots[player]++;
    switch (result.outcome) {
      case ShotOutcome.hit:
      case ShotOutcome.sunk:
        _hits[player]++;
      case ShotOutcome.miss:
        _misses[player]++;
      case ShotOutcome.mine:
        _mineBlasts[player]++;
    }
  }

  void setMyName(String name) {
    names[myIndex] = name;
    _send(msgHello(name));
  }

  /// Обработка входящих сообщений.
  void handle(Msg msg) {
    switch (msg.type) {
      case 'hello':
        final name = msg['name'];
        if (name is String && name.isNotEmpty) {
          names[myIndex == 0 ? 1 : 0] = name;
        }

      case 'config':
        final mc = msg['mineCount'];
        if (mc is int && mc >= minMineCount && mc <= maxMineCount) {
          mineCount = mc;
        }

      case 'placement':
        _applyRemotePlacement(msg);

      case 'start':
        final first = msg['first'];
        if (first is int &&
            (first == 0 || first == 1) &&
            placed[0] &&
            placed[1] &&
            phase == GamePhase.waitingPlacement) {
          turn = first;
          phase = GamePhase.battle;
          _events.add(PhaseEvent(phase));
        }

      case 'shot':
        final cellIdx = msg['cell'];
        if (cellIdx is int && cellIdx >= 0 && cellIdx < boardSize * boardSize) {
          _onRemoteShot(Cell.fromIndex(cellIdx));
        }

      case 'giveShip':
        final shipId = msg['ship'];
        if (shipId is int) {
          _onRemoteGiveShip(shipId);
        }
    }
  }

  void _applyRemotePlacement(Msg msg) {
    if (phase != GamePhase.waitingPlacement) return;

    final rawShips = msg['ships'];
    final rawMines = msg['mines'];

    if (rawShips is! List || rawMines is! List) return;

    final other = myIndex == 0 ? 1 : 0;
    if (placed[other]) return;

    final ships = parseShips(rawShips);
    final mines = parseMines(rawMines);

    if (mines.length != mineCount) return;
    if (validatePlacement(ships, mines) != null) return;

    final board = boards[other];
    board.ships
      ..clear()
      ..addAll(ships);
    board.mines
      ..clear()
      ..addAll(mines);

    placed[other] = true;

    // Сообщаем интерфейсу, что соперник закончил расстановку.
    _events.add(PhaseEvent(phase));

    _tryStart();
  }

  /// Начать партию может только создатель.
  void _tryStart() {
    if (!placed[0] || !placed[1]) return;
    if (phase != GamePhase.waitingPlacement) return;

    if (myIndex != 0) return;

    turn = DateTime.now().millisecondsSinceEpoch % 2;
    phase = GamePhase.battle;

    _send(msgStart(turn));
    _events.add(PhaseEvent(phase));
  }

  /// Локальная расстановка.
  void submitPlacement(List<Ship> ships, Set<Cell> mines) {
    if (phase != GamePhase.waitingPlacement) {
      throw StateError('расстановка уже завершена');
    }

    if (placed[myIndex]) {
      throw StateError('расстановка уже отправлена');
    }

    final error = validatePlacement(ships, mines);
    if (error != null) throw StateError(error);

    myBoard.ships
      ..clear()
      ..addAll(ships);
    myBoard.mines
      ..clear()
      ..addAll(mines);

    placed[myIndex] = true;

    _send(msgPlacement(ships, mines));
    _tryStart();
  }

  /// Мой выстрел.
  void shoot(Cell cell) {
    if (!isMyTurn) {
      throw StateError('сейчас не мой ход');
    }

    if (!cell.inBounds) {
      throw StateError('клетка вне поля');
    }

    final mark = enemyBoard.marks[cell];
    if (mark != null && mark != CellMark.unknown) {
      throw StateError('в эту клетку уже стреляли');
    }

    final result = applyShot(enemyBoard, cell);
    _recordShot(myIndex, result);

    _send(msgShot(cell));

    _afterShot(result, shooterIndex: myIndex);
    _events.add(ShotEvent(myIndex, result));
  }

  /// Выбор корабля после подрыва на мине.
  void surrenderShip(int shipId) {
    if (!mustChooseShip) {
      throw StateError('сейчас не мой выбор корабля');
    }

    if (shipId < 0 || shipId >= myBoard.ships.length) {
      throw StateError('неверный номер корабля');
    }

    final ship = myBoard.ships[shipId];
    if (ship.isSunk) {
      throw StateError('этот корабль уже потоплен');
    }

    final result = applySurrenderShip(myBoard, ship);

    _send(msgGiveShip(shipId));
    _events.add(ShipSurrenderEvent(myIndex, result));

    if (result.wonGame) {
      _finish(myIndex == 0 ? 1 : 0, 'последний корабль отдан за мину');
      return;
    }

    _pendingShooter = null;
    turn = myIndex == 0 ? 1 : 0;
    phase = GamePhase.battle;

    _events.add(PhaseEvent(phase));
  }

  /// Обработка выстрела соперника.
  void _onRemoteShot(Cell cell) {
    final expectedTurn = myIndex == 0 ? 1 : 0;

    if (phase != GamePhase.battle || turn != expectedTurn) {
      throw StateError(
        'Отклонён входящий выстрел: '
        'myIndex=$myIndex, phase=$phase, '
        'turn=$turn, expectedTurn=$expectedTurn, cell=$cell',
      );
    }

    if (!cell.inBounds) return;

    final mark = myBoard.marks[cell];
    if (mark != null && mark != CellMark.unknown) return;

    final result = applyShot(myBoard, cell);
    _recordShot(expectedTurn, result);

    _afterShot(result, shooterIndex: expectedTurn);
    _events.add(ShotEvent(expectedTurn, result));
  }

  /// Обработка отдачи корабля соперником.
  void _onRemoteGiveShip(int shipId) {
    final other = myIndex == 0 ? 1 : 0;

    if (phase != GamePhase.awaitingGiveShip ||
        _pendingShooter != other) {
      return;
    }

    if (shipId < 0 || shipId >= boards[other].ships.length) return;

    final board = boards[other];
    final ship = board.ships[shipId];

    if (ship.isSunk) return;

    final result = applySurrenderShip(board, ship);

    _events.add(ShipSurrenderEvent(other, result));

    if (result.wonGame) {
      _finish(myIndex, 'последний корабль отдан за мину');
      return;
    }

    _pendingShooter = null;
    turn = myIndex;
    phase = GamePhase.battle;

    _events.add(PhaseEvent(phase));
  }

  /// Обновление состояния после выстрела.
  void _afterShot(
    ShotResult result, {
    required int shooterIndex,
  }) {
    if (result.outcome == ShotOutcome.mine) {
      phase = GamePhase.awaitingGiveShip;
      _pendingShooter = shooterIndex;
      _events.add(PhaseEvent(phase));
      return;
    }

    if (result.wonGame) {
      _finish(shooterIndex, 'все корабли потоплены');
      return;
    }

    _pendingShooter = null;

    // При попадании стрелявший ходит ещё раз.
    // При промахе очередь переходит сопернику.
    turn = result.outcome == ShotOutcome.miss
        ? (shooterIndex == 0 ? 1 : 0)
        : shooterIndex;
  }

  void _finish(int winnerIndex, String reason) {
    phase = GamePhase.finished;
    winner = winnerIndex;
    winReason = reason;

    _events.add(PhaseEvent(phase));
    _events.add(GameOverEvent(winnerIndex, reason));
  }

  Future<void> dispose() => _events.close();
}