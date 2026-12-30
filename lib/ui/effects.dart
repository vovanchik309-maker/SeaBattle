/// Анимации на поле: торпеда, взрыв, тонущий корабль, подрыв на мине.
///
/// Всё рисуется векторно на холсте.
library;

import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/models.dart';

abstract class BoardEffect {
  BoardEffect({
    required this.duration,
    this.startDelay = Duration.zero,
  });

  final Duration duration;
  Duration startDelay;

  DateTime? _startedAt;

  void shift(Duration d) => startDelay = d;

  DateTime _ensureStarted(DateTime now) {
    return _startedAt ??= now;
  }

  double progress(DateTime now) {
    final started = _ensureStarted(now);
    final elapsed = now.difference(started) - startDelay;

    if (elapsed <= Duration.zero) return 0.0;

    final t = elapsed.inMicroseconds / duration.inMicroseconds;
    return t.clamp(0.0, 1.0);
  }

  bool isDone(DateTime now) {
    final started = _ensureStarted(now);
    return now.difference(started) >= duration + startDelay;
  }

  void paint(Canvas canvas, double cell, DateTime now);
}

Offset _cellCenter(Cell c, double cell) =>
    Offset((c.x + 0.5) * cell, (c.y + 0.5) * cell);

/// Торпеда летит к цели и останавливается в центре клетки.
class TorpedoEffect extends BoardEffect {
  TorpedoEffect({
    required this.target,
    required this.cell,
    required this.explode,
    Random? rng,
  })  : _rng = rng ?? Random(),
        super(
          duration: explode
              ? const Duration(milliseconds: 550)
              : const Duration(milliseconds: 700),
        ) {
    fromTop = target.y < boardSize / 2;

    _start = Offset(
      target.x + (_rng.nextDouble() - 0.5) * 0.5,
      fromTop ? -1.2 : boardSize + 1.2,
    );

    _trailJitter = List.generate(
      5,
      (_) => Offset(
        (_rng.nextDouble() - 0.5) * 0.15,
        (_rng.nextDouble() - 0.5) * 0.15,
      ),
    );
  }

  final Cell target;
  final double cell;
  final bool explode;
  final Random _rng;

  late final bool fromTop;
  late final Offset _start;
  late final List<Offset> _trailJitter;

  @override
  void paint(Canvas canvas, double cellSize, DateTime now) {
    final t = progress(now);

    final destination = Offset(
      target.x + 0.5,
      target.y + 0.5,
    );

    final pos = _lerp(_start, destination, t);
    final posPx = Offset(
      pos.dx * cellSize,
      pos.dy * cellSize,
    );

    const dt = 0.02;

    final prev = _lerp(
      _start,
      destination,
      (t - dt).clamp(0.0, 1.0),
    );

    final dir = posPx -
        Offset(
          prev.dx * cellSize,
          prev.dy * cellSize,
        );

    final angle = dir.direction;

    for (var i = 1; i <= 5; i++) {
      final back = posPx -
          Offset.fromDirection(
            angle,
            i * cellSize * 0.35,
          );

      canvas.drawCircle(
        back + _trailJitter[i - 1] * cellSize,
        1.5 + i * 0.6,
        Paint()
          ..color = Colors.white.withValues(
            alpha: 0.30 - i * 0.05,
          ),
      );
    }

    final body = Paint()
      ..color = const Color(0xFF37474F)
      ..style = PaintingStyle.fill;

    canvas.save();
    canvas.translate(posPx.dx, posPx.dy);
    canvas.rotate(angle);

    final r = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset.zero,
        width: cellSize * 0.55,
        height: cellSize * 0.22,
      ),
      Radius.circular(cellSize * 0.11),
    );

    canvas.drawRRect(r, body);

    canvas.drawCircle(
      Offset(cellSize * 0.28, 0),
      cellSize * 0.10,
      Paint()..color = const Color(0xFF263238),
    );

    canvas.drawCircle(
      Offset(-cellSize * 0.26, 0),
      cellSize * 0.05,
      Paint()..color = Colors.white.withValues(alpha: 0.7),
    );

    canvas.restore();
  }

  static Offset _lerp(Offset a, Offset b, double t) {
    return Offset(
      a.dx + (b.dx - a.dx) * t,
      a.dy + (b.dy - a.dy) * t,
    );
  }
}

/// Всплеск на клетке при промахе.
class SplashEffect extends BoardEffect {
  SplashEffect({required this.target, Random? rng})
      : _rng = rng ?? Random(),
        super(duration: const Duration(milliseconds: 650)) {
    for (var i = 0; i < 6; i++) {
      _bubbles.add(
        _Bubble(
          dx: (_rng.nextDouble() - 0.5) * 0.6,
          dy: -0.15 - _rng.nextDouble() * 0.5,
          r: 1.2 + _rng.nextDouble() * 1.8,
          delay: _rng.nextDouble() * 0.25,
        ),
      );
    }
  }

  final Cell target;
  final Random _rng;
  final List<_Bubble> _bubbles = [];

  @override
  void paint(Canvas canvas, double cell, DateTime now) {
    final t = progress(now);
    final center = _cellCenter(target, cell);

    for (final b in _bubbles) {
      final bt = ((t - b.delay) / (1 - b.delay)).clamp(0.0, 1.0);
      if (bt <= 0) continue;

      final p = center + Offset(b.dx, b.dy * bt) * cell;

      canvas.drawCircle(
        p,
        b.r * (1 - bt * 0.5),
        Paint()
          ..color = Colors.white.withValues(
            alpha: 0.55 * (1 - bt),
          ),
      );
    }
  }
}

class _Bubble {
  const _Bubble({
    required this.dx,
    required this.dy,
    required this.r,
    required this.delay,
  });

  final double dx;
  final double dy;
  final double r;
  final double delay;
}

/// Взрыв.
class ExplosionEffect extends BoardEffect {
  ExplosionEffect({
    required this.target,
    this.scale = 1.0,
    Random? rng,
  })  : _rng = rng ?? Random(),
        super(duration: const Duration(milliseconds: 550)) {
    for (var i = 0; i < 12; i++) {
      final angle = _rng.nextDouble() * 2 * pi;
      final speed = 0.8 + _rng.nextDouble() * 1.4;

      _particles.add((
        dir: Offset(cos(angle), sin(angle)),
        speed: speed,
        size: 1.5 + _rng.nextDouble() * 2.5,
      ));
    }
  }

  final Cell target;
  final double scale;
  final Random _rng;

  final List<({Offset dir, double speed, double size})> _particles = [];

  @override
  void paint(Canvas canvas, double cell, DateTime now) {
    final t = progress(now);
    final center = _cellCenter(target, cell);

    if (t < 0.25) {
      final flash = 1 - t / 0.25;

      canvas.drawCircle(
        center,
        cell * 0.55 * scale * (0.6 + flash),
        Paint()
          ..color = Colors.orange.withValues(
            alpha: 0.85 * flash,
          )
          ..maskFilter = ui.MaskFilter.blur(
            ui.BlurStyle.normal,
            4,
          ),
      );
    }

    final ballT = (t / 0.55).clamp(0.0, 1.0);

    if (t < 0.55) {
      canvas.drawCircle(
        center,
        cell * 0.45 * scale * (0.4 + ballT * 0.8),
        Paint()
          ..color = Color.lerp(
            const Color(0xFFFFB300),
            const Color(0xFFBF360C),
            ballT,
          )!
          ..maskFilter = ui.MaskFilter.blur(
            ui.BlurStyle.normal,
            3,
          ),
      );
    }

    final ringT = (t / 0.85).clamp(0.0, 1.0);

    if (ringT < 1 && ringT > 0.05) {
      canvas.drawCircle(
        center,
        cell * (0.4 + ringT * 1.5) * scale,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = cell * 0.10 * (1 - ringT)
          ..color = Colors.white.withValues(
            alpha: 0.6 * (1 - ringT),
          ),
      );
    }

    for (final p in _particles) {
      final pt = (t / 0.7).clamp(0.0, 1.0);
      final pos = center + p.dir * p.speed * pt * cell * scale;

      canvas.drawCircle(
        pos,
        p.size * (1 - pt * 0.7),
        Paint()
          ..color = const Color(0xFFFF6E40).withValues(
            alpha: 0.9 * (1 - pt),
          ),
      );
    }
  }
}

/// Подрыв на мине: два взрыва с задержкой 250 мс.
class MineBlastEffect extends BoardEffect {
  MineBlastEffect({
    required this.target,
    Random? rng,
  })  : _rng = rng ?? Random(),
        super(duration: const Duration(milliseconds: 800)) {
    _first = ExplosionEffect(
      target: target,
      scale: 1.0,
      rng: _rng,
    );

    final secondTarget = Cell(
      (target.x + (_rng.nextDouble() > 0.5 ? 1 : -1))
          .clamp(0, boardSize - 1),
      (target.y + (_rng.nextDouble() > 0.5 ? 1 : -1))
          .clamp(0, boardSize - 1),
    );

    _second = ExplosionEffect(
      target: secondTarget,
      scale: 0.8,
      rng: _rng,
    );

    _second.shift(const Duration(milliseconds: 250));
  }

  final Cell target;
  final Random _rng;

  late final ExplosionEffect _first;
  late final ExplosionEffect _second;

  @override
  void paint(Canvas canvas, double cell, DateTime now) {
    _first.progress(now);
    _second.progress(now);

    _first.paint(canvas, cell, now);
    _second.paint(canvas, cell, now);
  }

  @override
  bool isDone(DateTime now) {
    return super.isDone(now);
  }
}

/// Тонущий корабль.
class SinkingEffect extends BoardEffect {
  SinkingEffect({
    required this.cells,
    Random? rng,
  })  : _rng = rng ?? Random(),
        super(duration: const Duration(milliseconds: 1500)) {
    if (cells.isEmpty) {
      horizontal = true;
      minX = 0;
      maxX = 0;
      minY = 0;
      maxY = 0;
      return;
    }

    final xs = cells.map((c) => c.x).toList();
    final ys = cells.map((c) => c.y).toList();

    horizontal = xs.toSet().length != 1;

    minX = xs.reduce(min);
    maxX = xs.reduce(max);
    minY = ys.reduce(min);
    maxY = ys.reduce(max);

    for (var i = 0; i < 8; i++) {
      _bubbles.add((
        dx: minX + _rng.nextDouble() * (maxX - minX + 1),
        dy: minY + _rng.nextDouble() * (maxY - minY + 1),
        r: 1.5 + _rng.nextDouble() * 2.5,
        delay: _rng.nextDouble() * 0.5,
      ));
    }
  }

  final List<Cell> cells;
  final Random _rng;

  late final bool horizontal;
  late final int minX;
  late final int maxX;
  late final int minY;
  late final int maxY;

  final List<({double dx, double dy, double r, double delay})> _bubbles = [];

  @override
  void paint(Canvas canvas, double cell, DateTime now) {
    if (cells.isEmpty) return;

    final t = progress(now);

    final sink = t * 1.2;
    final alpha = (1 - t * 0.85).clamp(0.0, 1.0);

    final hull = RRect.fromRectAndRadius(
      Rect.fromLTRB(
        minX * cell,
        minY * cell + sink * cell,
        (maxX + 1) * cell,
        (maxY + 1) * cell + sink * cell,
      ),
      Radius.circular(cell * 0.35),
    );

    canvas.drawRRect(
      hull,
      Paint()
        ..color = Color.lerp(
          const Color(0xFF546E7A),
          const Color(0xFF1B262C),
          t,
        )!
            .withValues(alpha: alpha),
    );

    canvas.drawRRect(
      hull.deflate(cell * 0.10),
      Paint()
        ..color = Color.lerp(
          const Color(0xFF90A4AE),
          const Color(0xFF263238),
          t,
        )!
            .withValues(alpha: alpha * 0.8),
    );

    for (final b in _bubbles) {
      final bt = ((t - b.delay) / (1 - b.delay)).clamp(0.0, 1.0);
      if (bt <= 0) continue;

      canvas.drawCircle(
        Offset(
          b.dx * cell,
          b.dy * cell - bt * cell * 1.6,
        ),
        b.r * (1 - bt * 0.4),
        Paint()
          ..color = Colors.white.withValues(
            alpha: 0.5 * (1 - bt),
          ),
      );
    }
  }
}