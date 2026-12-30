/// Модели игровой логики: клетка, корабль, доска, результат выстрела.
///
/// Слой без Flutter-зависимостей: используется и в приложении, и в тестах.
library;

/// Размер поля (классика: 10×10).
const int boardSize = 10;

/// Флот каждого игрока: 1×4, 2×3, 3×2, 4×1 — всего 10 кораблей.
const List<int> fleet = [4, 3, 3, 2, 2, 2, 1, 1, 1, 1];

/// Мины у каждого игрока по умолчанию и допустимые пределы.
const int defaultMineCount = 1;
const int minMineCount = 1;
const int maxMineCount = 3;

/// Клетка поля: координаты 0..boardSize-1.
class Cell {
  final int x;
  final int y;

  const Cell(this.x, this.y);

  factory Cell.fromIndex(int index) =>
      Cell(index % boardSize, index ~/ boardSize);

  /// Порядковый номер клетки: удобно для сериализации по сети.
  int get index => y * boardSize + x;

  bool get inBounds => x >= 0 && y >= 0 && x < boardSize && y < boardSize;

  /// Соседние клетки включая диагонали (до 8 штук, только в пределах поля).
  List<Cell> neighbours() {
    final result = <Cell>[];
    for (var dx = -1; dx <= 1; dx++) {
      for (var dy = -1; dy <= 1; dy++) {
        if (dx == 0 && dy == 0) continue;
        final c = Cell(x + dx, y + dy);
        if (c.inBounds) result.add(c);
      }
    }
    return result;
  }

  /// Расстояние Чебышёва — им проверяется «корабли не касаются».
  int chebyshevTo(Cell other) {
    final dx = (x - other.x).abs();
    final dy = (y - other.y).abs();
    return dx > dy ? dx : dy;
  }

  @override
  bool operator ==(Object other) =>
      other is Cell && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'Cell($x, $y)';
}

/// Состояние клетки, видимое игроку.
enum CellMark {
  /// Нет информации (не стреляли).
  unknown,

  /// Промах (в том числе авто-обводка вокруг потопленного корабля).
  miss,

  /// Попадание: палуба подбита, корабль ещё жив.
  hit,

  /// Палуба уничтоженного корабля.
  sunk,

  /// Подорвавшаяся мина (после выстрела в неё).
  mine,
}

/// Корабль: набор палуб и отметки подбитых палуб.
class Ship {
  final int id;
  final List<Cell> cells;
  final Set<Cell> damaged = {};

  Ship(this.id, this.cells)
      : assert(cells.isNotEmpty, 'корабль без палуб недопустим');

  int get size => cells.length;
  bool get isSunk => damaged.length >= cells.length;
  bool get isIntact => damaged.isEmpty;
  bool contains(Cell c) => cells.contains(c);

  /// Палубы корабля, ещё не подбитые.
  List<Cell> get intactCells =>
      cells.where((c) => !damaged.contains(c)).toList();
}

/// Доска одного игрока: его корабли, мины и отметки от выстрелов соперника.
class Board {
  final List<Ship> ships = [];
  final Set<Cell> mines = {};

  /// Отметки, оставленные выстрелами соперника и авто-обводкой.
  final Map<Cell, CellMark> marks = {};

  Ship? shipAt(Cell c) {
    for (final s in ships) {
      if (s.contains(c)) return s;
    }
    return null;
  }

  bool get hasFloatingShips => ships.any((s) => !s.isSunk);

  /// Все корабли, которые ещё можно отдать при подрыве на мине:
  /// и целые, и уже подбитые, но не потопленные.
  List<Ship> get surrenderableShips =>
      ships.where((s) => !s.isSunk).toList(growable: false);

  /// Непотопленных кораблей осталось.
  int get floatingCount => ships.where((s) => !s.isSunk).length;
}

/// Итог выстрела.
enum ShotOutcome { miss, hit, sunk, mine }

/// Подробности одного выстрела — их sessionId раздаёт интерфейсу для анимаций.
class ShotResult {
  final ShotOutcome outcome;
  final Cell cell;

  /// Корабль, в который попали (для hit/sunk/mine-отдачи).
  final int? shipId;

  /// Палубы потопленного корабля (для sunk и для отданного корабля).
  final List<Cell> sunkShipCells;

  /// Клетки авто-обводки, помеченные промахом вокруг потопленного корабля.
  final List<Cell> ringCells;

  /// Партия закончилась этим выстрелом (или отдачей корабля).
  final bool wonGame;

  const ShotResult({
    required this.outcome,
    required this.cell,
    this.shipId,
    this.sunkShipCells = const [],
    this.ringCells = const [],
    this.wonGame = false,
  });
}