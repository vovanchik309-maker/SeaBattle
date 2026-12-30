/// Отрисовка игрового поля: вода, корабли, отметки выстрелов, мины
/// и слой анимаций (эффекты запускаются извне: playShot, playSurrender).
library;

import 'dart:math' show pi;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../core/models.dart';
import 'effects.dart';

/// Чья это доска на экране.
enum BoardRole { mine, enemy }

class BoardWidget extends StatefulWidget {
  const BoardWidget({
    super.key,
    required this.board,
    required this.role,
    required this.width,
    this.onCellTap,
    this.canShoot = false,
    this.surrenderShipIds = const <int>{},
  });

  final Board board;
  final BoardRole role;
  final double width;

  /// Выстрел по клетке (только для доски соперника).
  final void Function(Cell cell)? onCellTap;
  final bool canShoot;

  /// Корабли, которые можно отдать (подсветка на своей доске).
  final Set<int> surrenderShipIds;

  @override
  State<BoardWidget> createState() => BoardWidgetState();
}

class BoardWidgetState extends State<BoardWidget>
    with TickerProviderStateMixin {
  final List<BoardEffect> _effects = <BoardEffect>[];

  /// Отложенные метки: только для промаха — точка появляется, когда
  /// торпеда пролетает мимо (700 мс — длительность TorpedoEffect при miss).
  final Map<Cell, DateTime> _delayedMarks = {};

  Ticker? _ticker;
  DateTime _now = DateTime.now();

  late double _cell;
  late double _gutter;

  @override
  void initState() {
    super.initState();
    _updateGeometry();
  }

  @override
  void didUpdateWidget(covariant BoardWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.width != widget.width) {
      _updateGeometry();
    }
  }

  void _updateGeometry() {
    _gutter = widget.width * 0.06;
    final usable = widget.width - _gutter;
    _cell = usable > 0 ? usable / boardSize : 0;
  }

  /// Размер всего виджета по высоте (клетки + подписи).
  double get height => widget.width;

  // --- Управление эффектами ---

  /// Добавляет сразу всю группу эффектов одного игрового события.
  void _addAll(List<BoardEffect> effects) {
    if (!mounted || effects.isEmpty) return;

    setState(() {
      _effects.addAll(effects);
    });

    _ticker ??= createTicker(_onTick);

    if (!_ticker!.isActive) {
      _ticker!.start();
    }
  }

  /// Обновляет анимацию на каждом кадре.
  void _onTick(Duration elapsed) {
    if (!mounted) return;

    final now = DateTime.now();
    _now = now;

    _effects.removeWhere((effect) => effect.isDone(now));
    _delayedMarks.removeWhere((_, at) => !now.isBefore(at));

    if (_effects.isEmpty && _delayedMarks.isEmpty) {
      _ticker?.stop();
    }

    setState(() {});
  }

  /// Анимация выстрела соперника или моего по этой доске.
  void playShot(ShotResult result) {
    // Точка промаха появляется с задержкой: торпеда летит 700 мс.
    // Для hit/sunk/mine mark рисуется сразу — на фоне взрыва незаметно.
    if (result.outcome == ShotOutcome.miss) {
      _delayedMarks[result.cell] =
          DateTime.now().add(const Duration(milliseconds: 700));
    }

    final effects = <BoardEffect>[];

    switch (result.outcome) {
      case ShotOutcome.miss:
        effects.add(
          TorpedoEffect(
            target: result.cell,
            cell: _cell,
            explode: false,
          ),
        );
        effects.add(
          SplashEffect(target: result.cell)
            ..shift(const Duration(milliseconds: 700)),
        );

      case ShotOutcome.hit:
        effects.add(
          TorpedoEffect(
            target: result.cell,
            cell: _cell,
            explode: true,
          ),
        );
        effects.add(
          ExplosionEffect(target: result.cell)
            ..shift(const Duration(milliseconds: 650)),
        );

      case ShotOutcome.sunk:
        effects.add(
          TorpedoEffect(
            target: result.cell,
            cell: _cell,
            explode: true,
          ),
        );
        effects.add(
          ExplosionEffect(target: result.cell)
            ..shift(const Duration(milliseconds: 650)),
        );
        effects.add(
          SinkingEffect(cells: result.sunkShipCells)
            ..shift(const Duration(milliseconds: 1200)),
        );

      case ShotOutcome.mine:
        effects.add(
          TorpedoEffect(
            target: result.cell,
            cell: _cell,
            explode: true,
          ),
        );
        effects.add(
          MineBlastEffect(target: result.cell)
            ..shift(const Duration(milliseconds: 650)),
        );
    }

    _addAll(effects);
  }

  /// Корабль отдан (мной или соперником) — он тонет на этой доске.
  void playSurrender(ShotResult result) {
    _addAll([
      MineBlastEffect(target: result.cell),
      SinkingEffect(cells: result.sunkShipCells)
        ..shift(const Duration(milliseconds: 800)),
    ]);
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _ticker = null;
    _effects.clear();
    _delayedMarks.clear();
    super.dispose();
  }

  // --- Отрисовка ---

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.width,
      height: height,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: _onTapUp,
        child: CustomPaint(
          isComplex: true,
          willChange: _effects.isNotEmpty || _delayedMarks.isNotEmpty,
          painter: _BoardPainter(
            board: widget.board,
            role: widget.role,
            cell: _cell,
            gutter: _gutter,
            canShoot: widget.canShoot,
            surrenderShipIds: widget.surrenderShipIds,
            effects: List<BoardEffect>.unmodifiable(_effects),
            delayedMarks: Map<Cell, DateTime>.unmodifiable(_delayedMarks),
            now: _now,
          ),
        ),
      ),
    );
  }

  void _onTapUp(TapUpDetails details) {
    if (widget.onCellTap == null) return;
    if (widget.role == BoardRole.enemy && !widget.canShoot) return;

    final pos = details.localPosition - Offset(_gutter, _gutter);

    final x = (pos.dx / _cell).floor();
    final y = (pos.dy / _cell).floor();

    if (x < 0 || y < 0 || x >= boardSize || y >= boardSize) return;

    widget.onCellTap?.call(Cell(x, y));
  }
}

class _BoardPainter extends CustomPainter {
  _BoardPainter({
    required this.board,
    required this.role,
    required this.cell,
    required this.gutter,
    required this.canShoot,
    required this.surrenderShipIds,
    required this.effects,
    required this.delayedMarks,
    required this.now,
  });

  final Board board;
  final BoardRole role;
  final double cell;
  final double gutter;
  final bool canShoot;
  final Set<int> surrenderShipIds;
  final List<BoardEffect> effects;
  final Map<Cell, DateTime> delayedMarks;
  final DateTime now;

  static const _water1 = Color(0xFF15526D);
  static const _line = Color(0xFF2B7AA5);

  @override
  void paint(Canvas canvas, Size size) {
    if (cell <= 0) return;

    canvas.save();
    canvas.translate(gutter, gutter);

    _paintWater(canvas);
    _paintShips(canvas);
    _paintMarks(canvas);
    _paintMines(canvas);
    _paintSurrenderOutline(canvas);
    _paintShootHints(canvas);
    _paintEffects(canvas);
    _paintLabels(canvas);

    canvas.restore();
  }

  void _paintWater(Canvas canvas) {
    final w = cell * boardSize;

    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, w),
      Paint()..color = _water1,
    );

    final grid = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = _line;

    for (var i = 0; i <= boardSize; i++) {
      canvas.drawLine(
        Offset(i * cell, 0),
        Offset(i * cell, w),
        grid,
      );
      canvas.drawLine(
        Offset(0, i * cell),
        Offset(w, i * cell),
        grid,
      );
    }
  }

  void _paintShips(Canvas canvas) {
    final isMine = role == BoardRole.mine;

    for (final ship in board.ships) {
      final visible = isMine || ship.isSunk;
      if (!visible) continue;

      final xs = ship.cells.map((c) => c.x).toList();
      final ys = ship.cells.map((c) => c.y).toList();

      final minX = xs.reduce((a, b) => a < b ? a : b);
      final maxX = xs.reduce((a, b) => a > b ? a : b);
      final minY = ys.reduce((a, b) => a < b ? a : b);
      final maxY = ys.reduce((a, b) => a > b ? a : b);

      final hull = RRect.fromRectAndRadius(
        Rect.fromLTRB(
          minX * cell + 1.5,
          minY * cell + 1.5,
          (maxX + 1) * cell - 1.5,
          (maxY + 1) * cell - 1.5,
        ),
        Radius.circular(cell * 0.3),
      );

      final hullColor = ship.isSunk
          ? const Color(0xFF42525B)
          : const Color(0xFF7D8B99);

      canvas.drawRRect(
        hull,
        Paint()..color = hullColor,
      );

      canvas.drawRRect(
        hull.deflate(cell * 0.18),
        Paint()
          ..color = ship.isSunk
              ? const Color(0xFF5C6B73).withValues(alpha: 0.6)
              : const Color(0xFF9AA7B2),
      );

      for (final c in ship.damaged) {
        final p = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = cell * 0.12
          ..strokeCap = StrokeCap.round
          ..color = ship.isSunk
              ? const Color(0xFF1C252B)
              : const Color(0xFFE64A19);

        final tl = Offset(
          c.x * cell + cell * 0.25,
          c.y * cell + cell * 0.25,
        );

        final br = Offset(
          (c.x + 1) * cell - cell * 0.25,
          (c.y + 1) * cell - cell * 0.25,
        );

        final tr = Offset(br.dx, tl.dy);
        final bl = Offset(tl.dx, br.dy);

        canvas.drawLine(tl, br, p);
        canvas.drawLine(tr, bl, p);
      }
    }
  }

  void _paintMarks(Canvas canvas) {
    for (final entry in board.marks.entries) {
      final c = entry.key;
      final mark = entry.value;

      // Отложенная метка (только для промаха): пока не пришло время —
      // не рисуем точку.
      final visibleAt = delayedMarks[c];
      if (visibleAt != null && now.isBefore(visibleAt)) continue;

      final center = Offset(
        (c.x + 0.5) * cell,
        (c.y + 0.5) * cell,
      );

      switch (mark) {
        case CellMark.miss:
          canvas.drawCircle(
            center,
            cell * 0.09,
            Paint()..color = Colors.white.withValues(alpha: 0.75),
          );

        case CellMark.hit:
          _paintCross(canvas, c, const Color(0xFFE64A19));

        case CellMark.sunk:
          canvas.drawCircle(
            center,
            cell * 0.42,
            Paint()..color = const Color(0xFF313F47),
          );
          _paintCross(canvas, c, const Color(0xFF152027));

        case CellMark.mine:
          canvas.drawCircle(
            center,
            cell * 0.36,
            Paint()..color = const Color(0xFF2B2118),
          );
          canvas.drawCircle(
            center,
            cell * 0.36,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = cell * 0.07
              ..color = const Color(0xFFFF8F00),
          );

        case CellMark.unknown:
          break;
      }
    }
  }

  void _paintCross(Canvas canvas, Cell c, Color color) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = cell * 0.11
      ..strokeCap = StrokeCap.round
      ..color = color;

    final tl = Offset(
      c.x * cell + cell * 0.22,
      c.y * cell + cell * 0.22,
    );

    final br = Offset(
      (c.x + 1) * cell - cell * 0.22,
      (c.y + 1) * cell - cell * 0.22,
    );

    final tr = Offset(br.dx, tl.dy);
    final bl = Offset(tl.dx, br.dy);

    canvas.drawLine(tl, br, p);
    canvas.drawLine(tr, bl, p);
  }

  void _paintMines(Canvas canvas) {
    if (role != BoardRole.mine) return;

    for (final m in board.mines) {
      final center = Offset(
        (m.x + 0.5) * cell,
        (m.y + 0.5) * cell,
      );

      final paint = Paint()
        ..color = const Color(0xFF101820).withValues(alpha: 0.85);

      canvas.drawCircle(center, cell * 0.26, paint);

      final spike = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = cell * 0.06
        ..color = const Color(0xFF101820).withValues(alpha: 0.85);

      for (var a = 0; a < 8; a++) {
        final angle = a * pi / 4;

        canvas.drawLine(
          center + Offset.fromDirection(angle, cell * 0.26),
          center + Offset.fromDirection(angle, cell * 0.36),
          spike,
        );
      }
    }
  }

  void _paintSurrenderOutline(Canvas canvas) {
    if (surrenderShipIds.isEmpty || role != BoardRole.mine) return;

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = cell * 0.10
      ..color = const Color(0xFFFFC107);

    for (final ship in board.ships) {
      if (!surrenderShipIds.contains(ship.id) || ship.isSunk) continue;

      final xs = ship.cells.map((c) => c.x).toList();
      final ys = ship.cells.map((c) => c.y).toList();

      final hull = RRect.fromRectAndRadius(
        Rect.fromLTRB(
          xs.reduce((a, b) => a < b ? a : b) * cell + 1,
          ys.reduce((a, b) => a < b ? a : b) * cell + 1,
          (xs.reduce((a, b) => a > b ? a : b) + 1) * cell - 1,
          (ys.reduce((a, b) => a > b ? a : b) + 1) * cell - 1,
        ),
        Radius.circular(cell * 0.3),
      );

      canvas.drawRRect(hull, paint);
    }
  }

  void _paintShootHints(Canvas canvas) {
    if (!canShoot || role != BoardRole.enemy) return;

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.white.withValues(alpha: 0.16);

    for (var y = 0; y < boardSize; y++) {
      for (var x = 0; x < boardSize; x++) {
        final c = Cell(x, y);
        final mark = board.marks[c];

        if (mark != null && mark != CellMark.unknown) continue;

        final center = Offset(
          (x + 0.5) * cell,
          (y + 0.5) * cell,
        );

        canvas.drawCircle(center, cell * 0.30, paint);

        canvas.drawLine(
          center + const Offset(-4, 0),
          center + const Offset(4, 0),
          paint,
        );

        canvas.drawLine(
          center + const Offset(0, -4),
          center + const Offset(0, 4),
          paint,
        );
      }
    }
  }

  void _paintEffects(Canvas canvas) {
    for (final effect in effects) {
      effect.paint(canvas, cell, now);
    }
  }

  void _paintLabels(Canvas canvas) {
    const letters = [
      'А', 'Б', 'В', 'Г', 'Д',
      'Е', 'Ж', 'З', 'И', 'К',
    ];

    final style = TextStyle(
      color: Colors.white.withValues(alpha: 0.55),
      fontSize: cell * 0.42,
    );

    for (var i = 0; i < boardSize; i++) {
      _drawText(
        canvas,
        letters[i],
        Offset((i + 0.5) * cell, -gutter * 0.55),
        style,
      );

      _drawText(
        canvas,
        '${i + 1}',
        Offset(-gutter * 0.55, (i + 0.5) * cell),
        style,
      );
    }
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset center,
    TextStyle style,
  ) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();

    tp.paint(
      canvas,
      center - Offset(tp.width / 2, tp.height / 2),
    );
  }

  @override
  bool shouldRepaint(covariant _BoardPainter oldDelegate) {
    return oldDelegate.board != board ||
        oldDelegate.role != role ||
        oldDelegate.cell != cell ||
        oldDelegate.gutter != gutter ||
        oldDelegate.canShoot != canShoot ||
        oldDelegate.surrenderShipIds != surrenderShipIds ||
        oldDelegate.effects != effects ||
        oldDelegate.delayedMarks != delayedMarks ||
        oldDelegate.now != now;
  }
}