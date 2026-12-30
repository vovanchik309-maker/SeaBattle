/// Накопленная статистика партий: хранится локально на устройстве.
library;

import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'session.dart';
import 'models.dart';

/// Числа статистики.
class GameStats {
  int games = 0; // сыграно партий
  int wins = 0;
  int losses = 0;
  int shots = 0; // моих выстрелов
  int hits = 0; // моих попаданий (hit и sunk)
  int sunkByMe = 0; // потоплено кораблей соперника мной
  int minesHit = 0; // подрывов на минах
  int shipsGiven = 0; // кораблей отдано за мины

  double get accuracy => shots == 0 ? 0 : hits / shots;

  Map<String, dynamic> toJson() => {
        'games': games,
        'wins': wins,
        'losses': losses,
        'shots': shots,
        'hits': hits,
        'sunkByMe': sunkByMe,
        'minesHit': minesHit,
        'shipsGiven': shipsGiven,
      };

  static GameStats fromJson(Map<String, dynamic> json) => GameStats()
    ..games = json['games'] as int? ?? 0
    ..wins = json['wins'] as int? ?? 0
    ..losses = json['losses'] as int? ?? 0
    ..shots = json['shots'] as int? ?? 0
    ..hits = json['hits'] as int? ?? 0
    ..sunkByMe = json['sunkByMe'] as int? ?? 0
    ..minesHit = json['minesHit'] as int? ?? 0
    ..shipsGiven = json['shipsGiven'] as int? ?? 0;

  void reset() {
    games = 0;
    wins = 0;
    losses = 0;
    shots = 0;
    hits = 0;
    sunkByMe = 0;
    minesHit = 0;
    shipsGiven = 0;
  }
}

/// Слежение за сессией и сохранение статистики.
class StatsTracker {
  static const String _prefsKey = 'seabattle_stats_v1';

  var stats = GameStats();
  StreamSubscription<SessionEvent>? _sub;
  GameSession? _session;

  /// Загружает сохранённую статистику (вызывается один раз при старте).
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null) {
        stats = GameStats.fromJson(
          (jsonDecode(raw) as Map).cast<String, dynamic>(),
        );
      }
    } on Object {
      // Нет сохранения или оно повреждено — начинаем с нуля.
    }
  }

  /// Начинает наблюдение за новой сессией (после подключения).
  void observeSession(GameSession session) {
    _session = session;
    _sub?.cancel();
    _sub = session.events.listen(_onEvent);
  }

  void _onEvent(SessionEvent event) {
    if (event is ShotEvent && event.byIndex == _session?.myIndex) {
      stats.shots++;
      switch (event.result.outcome) {
        case ShotOutcome.hit:
          stats.hits++;
        case ShotOutcome.sunk:
          stats.hits++;
          stats.sunkByMe++;
        case ShotOutcome.mine:
          stats.minesHit++;
        case ShotOutcome.miss:
          break;
      }
    } else if (event is ShipSurrenderEvent &&
        event.byIndex == _session?.myIndex) {
      stats.shipsGiven++;
    } else if (event is GameOverEvent) {
      stats.games++;
      if (event.winnerIndex == _session?.myIndex) {
        stats.wins++;
      } else {
        stats.losses++;
      }
      _save();
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(stats.toJson()));
    } on Object {
      // Сохранить не удалось — статистика останется в памяти.
    }
  }

  /// Обнуляет статистику.
  Future<void> reset() async {
    stats.reset();
    await _save();
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
  }
}
