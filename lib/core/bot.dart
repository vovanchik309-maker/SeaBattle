/// Противник-компьютер. Четыре уровня сложности:
///   junior  — случайные выстрелы;
///   senior  — простой hunt/kill по ортогональным соседям;
///   seaWolf — кластеры хитов, заполнение пробелов, чётность;
///   admiral — heatmap по всем размерам, size-aware kill, приоритизация.
library;

import 'dart:async';
import 'dart:math';

import 'models.dart';
import 'session.dart';

enum BotDifficulty { junior, senior, seaWolf, admiral }

class Bot {
  Bot(this.session, {this.difficulty = BotDifficulty.senior}) {
    _sub = session.events.listen((_) => _act());
    _act();
  }

  static const Duration _shotDelay = Duration(milliseconds: 3000);

  final GameSession session;
  final BotDifficulty difficulty;
  final Random _rng = Random();

  StreamSubscription<SessionEvent>? _sub;
  bool _busy = false;
  bool _waiting = false;
  bool _disposed = false;

  void dispose() {
    _disposed = true;
    _sub?.cancel();
    _sub = null;
  }

  void _act() {
    if (_busy || _waiting || _disposed) return;

    if (session.phase == GamePhase.awaitingGiveShip &&
        session.mustChooseShip) {
      final ships = session.myBoard.surrenderableShips;
      if (ships.isNotEmpty) {
        _busy = true;
        try {
          session.surrenderShip(
            ships[_rng.nextInt(ships.length)].id,
          );
        } finally {
          _busy = false;
        }
      }
      return;
    }

    if (!session.isMyTurn) return;

    _waiting = true;
    unawaited(Future<void>.delayed(_shotDelay, () {
      _waiting = false;
      if (_disposed || !session.isMyTurn || _busy) return;

      _busy = true;
      try {
        final target = _chooseShot();
        if (target != null) session.shoot(target);
      } finally {
        _busy = false;
      }
    }));
  }

  Cell? _chooseShot() {
    switch (difficulty) {
      case BotDifficulty.junior:
        return _randomShot();
      case BotDifficulty.senior:
        return _huntKillBasic();
      case BotDifficulty.seaWolf:
        return _huntKillAdvanced();
      case BotDifficulty.admiral:
        return _huntKillAdmiral();
    }
  }

  // ---------- Junior: чистый рандом ----------

  Cell? _randomShot() {
    final enemy = session.enemyBoard;
    final unknown = <Cell>[];
    for (var i = 0; i < boardSize * boardSize; i++) {
      final c = Cell.fromIndex(i);
      final m = enemy.marks[c];
      if (m == null || m == CellMark.unknown) unknown.add(c);
    }
    if (unknown.isEmpty) return null;
    return unknown[_rng.nextInt(unknown.length)];
  }

  // ---------- Senior: hunt/kill по ортогональным соседям ----------

  Cell? _huntKillBasic() {
    final enemy = session.enemyBoard;

    final hits = <Cell>[
      for (final e in enemy.marks.entries)
        if (e.value == CellMark.hit) e.key,
    ];

    if (hits.isNotEmpty) {
      final candidates = <Cell>[];
      for (final hit in hits) {
        for (final (dx, dy) in const [(-1, 0), (1, 0), (0, -1), (0, 1)]) {
          final n = Cell(hit.x + dx, hit.y + dy);
          if (!n.inBounds) continue;
          if (_isUnknown(enemy, n)) candidates.add(n);
        }
      }
      if (candidates.isNotEmpty) {
        return candidates[_rng.nextInt(candidates.length)];
      }
    }

    return _randomShot();
  }

  // ---------- SeaWolf: кластеры + пробелы + чётность ----------

  Cell? _huntKillAdvanced() {
    final enemy = session.enemyBoard;

    final hits = <Cell>[
      for (final e in enemy.marks.entries)
        if (e.value == CellMark.hit) e.key,
    ];

    if (hits.isNotEmpty) {
      final clusters = _clusters(hits);
      clusters.sort((a, b) => b.length.compareTo(a.length));

      for (final cluster in clusters) {
        final target = _killCluster(cluster, enemy);
        if (target != null) return target;
      }
    }

    if (_onlySinglesRemain(enemy)) {
      return _randomShot();
    }

    final parity = _parityCandidates(enemy);
    if (parity.isNotEmpty) {
      return parity[_rng.nextInt(parity.length)];
    }

    return _randomShot();
  }

  List<Cell> _parityCandidates(Board enemy) {
    final result = <Cell>[];
    for (var y = 0; y < boardSize; y++) {
      for (var x = 0; x < boardSize; x++) {
        if ((x + y) % 2 != 0) continue;
        final c = Cell(x, y);
        if (_isUnknown(enemy, c)) result.add(c);
      }
    }
    return result;
  }

  // ---------- Admiral: heatmap + kill + размеры + приоритизация ----------

  Cell? _huntKillAdmiral() {
    final enemy = session.enemyBoard;

    final hits = <Cell>[
      for (final e in enemy.marks.entries)
        if (e.value == CellMark.hit) e.key,
    ];

    if (hits.isNotEmpty) {
      final clusters = _clusters(hits);
      final scores = <List<Cell>, int>{};
      for (final c in clusters) {
        scores[c] = _clusterScore(c, enemy);
      }
      clusters.sort((a, b) => (scores[b] ?? 0).compareTo(scores[a] ?? 0));

      for (final cluster in clusters) {
        final target = _killClusterAdmiral(cluster, enemy);
        if (target != null) return target;
      }
    }

    final remaining = _remainingShipSizes(enemy);
    if (remaining.isEmpty) return _randomShot();

    final nonSingleSizes = remaining.where((s) => s > 1).toList();
    if (nonSingleSizes.isEmpty) return _randomShot();

    final heat = _combinedHeatmap(enemy, nonSingleSizes);
    if (heat.isEmpty) return _randomShot();

    var maxHeat = 0;
    final best = <Cell>[];
    heat.forEach((c, h) {
      if (h > maxHeat) {
        maxHeat = h;
        best
          ..clear()
          ..add(c);
      } else if (h == maxHeat) {
        best.add(c);
      }
    });
    return best[_rng.nextInt(best.length)];
  }

  /// Размеры кораблей, которые ещё не потоплены.
  List<int> _remainingShipSizes(Board enemy) {
    final sunk = <Cell>[
      for (final e in enemy.marks.entries)
        if (e.value == CellMark.sunk) e.key,
    ];
    final remaining = List<int>.from(fleet);
    for (final cluster in _clusters(sunk)) {
      final idx = remaining.indexOf(cluster.length);
      if (idx >= 0) {
        remaining.removeAt(idx);
      } else {
        // Не смогли сопоставить — что-то пошло не так; не ломаем эвристику.
        return const [];
      }
    }
    return remaining;
  }

  /// Суммарный heatmap с весами size² — крупные корабли важнее.
  Map<Cell, int> _combinedHeatmap(Board enemy, List<int> sizes) {
    final total = <Cell, int>{};
    for (final size in sizes) {
      final heat = _placementHeatmap(enemy, size);
      final weight = size * size;
      heat.forEach((c, h) {
        total[c] = (total[c] ?? 0) + h * weight;
      });
    }
    return total;
  }

  /// Для каждого размещения корабля `size`, целиком лежащего на unknown,
  /// инкрементим heat клеток, входящих в это размещение.
  Map<Cell, int> _placementHeatmap(Board enemy, int size) {
    final heat = <Cell, int>{};

    void addIfValid(List<Cell> cells) {
      for (final c in cells) {
        if (!_isUnknown(enemy, c)) return;
      }
      for (final c in cells) {
        heat[c] = (heat[c] ?? 0) + 1;
      }
    }

    for (var y = 0; y < boardSize; y++) {
      for (var x = 0; x <= boardSize - size; x++) {
        addIfValid([for (var i = 0; i < size; i++) Cell(x + i, y)]);
      }
    }
    for (var x = 0; x < boardSize; x++) {
      for (var y = 0; y <= boardSize - size; y++) {
        addIfValid([for (var i = 0; i < size; i++) Cell(x, y + i)]);
      }
    }
    return heat;
  }

  /// Оценка «перспективности» кластера: чем больше хитов + линия + свободные
  /// соседи, тем перспективнее добивать первым.
  int _clusterScore(List<Cell> cluster, Board enemy) {
    var score = cluster.length * 10;
    final xs = cluster.map((c) => c.x).toSet();
    final ys = cluster.map((c) => c.y).toSet();
    if (xs.length == 1 || ys.length == 1) score += 5;
    for (final c in cluster) {
      for (final n in _orthogonal(c)) {
        if (_isUnknown(enemy, n)) score += 1;
      }
    }
    return score;
  }

  Cell? _killClusterAdmiral(List<Cell> hits, Board enemy) {
    if (hits.length >= 2) {
      final ys = hits.map((c) => c.y).toSet();
      final xs = hits.map((c) => c.x).toSet();
      final remaining = _remainingShipSizes(enemy);
      final maxSize = remaining.isEmpty
          ? boardSize
          : remaining.reduce((a, b) => a > b ? a : b);

      if (ys.length == 1) {
        final y = hits.first.y;
        final minX = hits.map((c) => c.x).reduce((a, b) => a < b ? a : b);
        final maxX = hits.map((c) => c.x).reduce((a, b) => a > b ? a : b);

        for (var x = minX; x <= maxX; x++) {
          final c = Cell(x, y);
          if (_isUnknown(enemy, c)) return c;
        }

        final expand = (maxSize - hits.length).clamp(1, 2);
        for (var i = 1; i <= expand; i++) {
          final left = Cell(minX - i, y);
          final right = Cell(maxX + i, y);
          final candidates = <Cell>[];
          if (left.inBounds && _isUnknown(enemy, left)) candidates.add(left);
          if (right.inBounds && _isUnknown(enemy, right)) candidates.add(right);
          if (candidates.isNotEmpty) {
            return candidates[_rng.nextInt(candidates.length)];
          }
        }
      } else if (xs.length == 1) {
        final x = hits.first.x;
        final minY = hits.map((c) => c.y).reduce((a, b) => a < b ? a : b);
        final maxY = hits.map((c) => c.y).reduce((a, b) => a > b ? a : b);

        for (var y = minY; y <= maxY; y++) {
          final c = Cell(x, y);
          if (_isUnknown(enemy, c)) return c;
        }

        final expand = (maxSize - hits.length).clamp(1, 2);
        for (var i = 1; i <= expand; i++) {
          final top = Cell(x, minY - i);
          final bottom = Cell(x, maxY + i);
          final candidates = <Cell>[];
          if (top.inBounds && _isUnknown(enemy, top)) candidates.add(top);
          if (bottom.inBounds && _isUnknown(enemy, bottom)) {
            candidates.add(bottom);
          }
          if (candidates.isNotEmpty) {
            return candidates[_rng.nextInt(candidates.length)];
          }
        }
      }
    }

    return _killByHeatmap(hits, enemy);
  }

  /// Одиночный хит (или не выстроенные в линию) — выбираем ортогонального
  /// соседа с максимальным суммарным heat от оставшихся размеров ≥ 2.
  Cell? _killByHeatmap(List<Cell> hits, Board enemy) {
    final remaining = _remainingShipSizes(enemy);
    final sizes = remaining.isEmpty
        ? const [2, 3, 4]
        : remaining.where((s) => s >= 2).toList();

    final candidates = <Cell>{};
    for (final hit in hits) {
      for (final n in _orthogonal(hit)) {
        if (_isUnknown(enemy, n)) candidates.add(n);
      }
    }
    if (candidates.isEmpty) return null;

    if (sizes.isEmpty) {
      return candidates.toList()[_rng.nextInt(candidates.length)];
    }

    final heat = _combinedHeatmap(enemy, sizes);

    var maxHeat = -1;
    final best = <Cell>[];
    for (final c in candidates) {
      final h = heat[c] ?? 0;
      if (h > maxHeat) {
        maxHeat = h;
        best
          ..clear()
          ..add(c);
      } else if (h == maxHeat) {
        best.add(c);
      }
    }
    return best[_rng.nextInt(best.length)];
  }

  // ---------- Общие утилиты ----------

  List<List<Cell>> _clusters(List<Cell> cells) {
    final remaining = cells.toSet();
    final result = <List<Cell>>[];

    while (remaining.isNotEmpty) {
      final seed = remaining.first;
      remaining.remove(seed);

      final cluster = <Cell>[seed];
      final queue = <Cell>[seed];

      while (queue.isNotEmpty) {
        final cur = queue.removeLast();
        for (final n in _orthogonal(cur)) {
          if (remaining.remove(n)) {
            cluster.add(n);
            queue.add(n);
          }
        }
      }

      result.add(cluster);
    }

    return result;
  }

  Iterable<Cell> _orthogonal(Cell c) sync* {
    for (final (dx, dy) in const [(-1, 0), (1, 0), (0, -1), (0, 1)]) {
      final n = Cell(c.x + dx, c.y + dy);
      if (n.inBounds) yield n;
    }
  }

  /// SeaWolf-версия добивания (без size-aware).
  Cell? _killCluster(List<Cell> hits, Board enemy) {
    if (hits.length >= 2) {
      final ys = hits.map((c) => c.y).toSet();
      final xs = hits.map((c) => c.x).toSet();

      if (ys.length == 1) {
        final y = hits.first.y;
        final minX = hits.map((c) => c.x).reduce((a, b) => a < b ? a : b);
        final maxX = hits.map((c) => c.x).reduce((a, b) => a > b ? a : b);

        for (var x = minX; x <= maxX; x++) {
          final c = Cell(x, y);
          if (_isUnknown(enemy, c)) return c;
        }
        for (final x in [minX - 1, maxX + 1]) {
          final c = Cell(x, y);
          if (c.inBounds && _isUnknown(enemy, c)) return c;
        }
      } else if (xs.length == 1) {
        final x = hits.first.x;
        final minY = hits.map((c) => c.y).reduce((a, b) => a < b ? a : b);
        final maxY = hits.map((c) => c.y).reduce((a, b) => a > b ? a : b);

        for (var y = minY; y <= maxY; y++) {
          final c = Cell(x, y);
          if (_isUnknown(enemy, c)) return c;
        }
        for (final y in [minY - 1, maxY + 1]) {
          final c = Cell(x, y);
          if (c.inBounds && _isUnknown(enemy, c)) return c;
        }
      }
    }

    final candidates = <Cell>[];
    for (final hit in hits) {
      for (final n in _orthogonal(hit)) {
        if (_isUnknown(enemy, n)) candidates.add(n);
      }
    }
    if (candidates.isNotEmpty) {
      return candidates[_rng.nextInt(candidates.length)];
    }

    return null;
  }

  bool _onlySinglesRemain(Board enemy) {
    final remaining = _remainingShipSizes(enemy);
    return remaining.isNotEmpty && remaining.every((s) => s == 1);
  }

  bool _isUnknown(Board enemy, Cell c) {
    final m = enemy.marks[c];
    return m == null || m == CellMark.unknown;
  }
}