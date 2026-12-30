/// Экраны приложения: меню с подключением, расстановка, бой и настройки.
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../coordinator.dart';
import '../core/bot.dart';
import '../core/models.dart';
import '../core/rules.dart';
import '../core/session.dart';
import '../net/net_exports.dart';
import 'board_widget.dart';

/// Кнопка настроек: одинаковая на всех экранах.
class SoundSettingsButton extends StatelessWidget {
  const SoundSettingsButton({super.key, required this.coordinator});

  final GameCoordinator coordinator;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Настройки',
      icon: const Icon(Icons.settings),
      onPressed: () {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => SettingsScreen(coordinator: coordinator),
          ),
        );
      },
    );
  }
}

// ---------- Плитка выбора сложности ----------

class _DifficultyTile extends StatelessWidget {
  const _DifficultyTile({
    required this.difficulty,
    required this.selected,
    required this.onTap,
  });

  final BotDifficulty difficulty;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final (title, subtitle, icon) = switch (difficulty) {
      BotDifficulty.junior => (
          'Юнга',
          'Ещё учится',
          Icons.child_care,
        ),
      BotDifficulty.senior => (
          'Старпом',
          'Многое умеет',
          Icons.explore,
        ),
      BotDifficulty.seaWolf => (
          'Морской волк',
          'Настоящий охотник',
          Icons.directions_boat,
        ),
      BotDifficulty.admiral => (
          'Адмирал',
          'Почти не проигрывает',
          Icons.military_tech,
        ),
    };

    return SizedBox(
      height: 64,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            padding: EdgeInsets.symmetric(
              horizontal: selected ? 16 : 12,
              vertical: 8,
            ),
            decoration: BoxDecoration(
              color: selected
                  ? scheme.primaryContainer
                  : scheme.surfaceContainerHighest.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected ? scheme.primary : scheme.outlineVariant,
                width: selected ? 2 : 1,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: selected ? 28 : 22,
                  color: selected
                      ? scheme.onPrimaryContainer
                      : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: selected ? 17 : 14,
                          fontWeight:
                              selected ? FontWeight.bold : FontWeight.w500,
                          color: selected
                              ? scheme.onPrimaryContainer
                              : scheme.onSurface,
                        ),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: selected
                              ? scheme.onPrimaryContainer
                                  .withValues(alpha: 0.8)
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (selected)
                  Icon(
                    Icons.check_circle,
                    color: scheme.primary,
                    size: 22,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------- Корневой экран ----------

class GameHost extends StatefulWidget {
  const GameHost({super.key, this.coordinator});

  final GameCoordinator? coordinator;

  @override
  State<GameHost> createState() => _GameHostState();
}

class _GameHostState extends State<GameHost> {
  late final GameCoordinator coordinator =
      widget.coordinator ?? GameCoordinator();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: coordinator,
      builder: (context, _) {
        switch (coordinator.stage) {
          case AppStage.menu:
            return MenuScreen(coordinator: coordinator);
          case AppStage.botSetup:
            return DifficultyScreen(coordinator: coordinator);
          case AppStage.connecting:
            return ConnectingScreen(coordinator: coordinator);
          case AppStage.placement:
            return PlacementScreen(coordinator: coordinator);
          case AppStage.battle:
            return BattleScreen(coordinator: coordinator);
        }
      },
    );
  }

  @override
  void dispose() {
    if (widget.coordinator == null) {
      coordinator.dispose();
    }
    super.dispose();
  }
}

// ---------- Меню ----------

class MenuScreen extends StatefulWidget {
  const MenuScreen({super.key, required this.coordinator});

  final GameCoordinator coordinator;

  @override
  State<MenuScreen> createState() => _MenuScreenState();
}

class _MenuScreenState extends State<MenuScreen> {
  late final TextEditingController _name;
  int mineCount = defaultMineCount;
  int? panel;
  final TextEditingController _address = TextEditingController();
  List<DiscoveredHost> foundHosts = const [];
  bool searchingWifi = false;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.coordinator.myName);
  }

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    super.dispose();
  }

  void _apply() {
    widget.coordinator.myName =
        _name.text.trim().isEmpty ? 'Капитан' : _name.text.trim();
    widget.coordinator.mineCount = mineCount;
  }

  Future<void> _discoverWifi() async {
    setState(() => searchingWifi = true);
    _apply();

    final hosts = await widget.coordinator.discoverWifiHosts();

    if (!mounted) return;
    setState(() {
      foundHosts = hosts;
      searchingWifi = false;
    });
  }

  Future<void> _confirmExit() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Выйти из игры?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          SoundSettingsButton(coordinator: widget.coordinator),
          IconButton(
            tooltip: 'Выход из игры',
            icon: const Icon(Icons.exit_to_app),
            onPressed: _confirmExit,
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    '⚓ Морской бой',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'торпеды · взрывы · мины',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                  ),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _name,
                    decoration: const InputDecoration(
                      labelText: 'Ваше имя',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    icon: const Icon(Icons.computer),
                    label: const Text('Сыграть с компьютером'),
                    onPressed: () {
                      _apply();
                      widget.coordinator.openBotSetup();
                    },
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    icon: const Icon(Icons.wifi),
                    label: const Text('Игра по Wi-Fi'),
                    onPressed: () => setState(() {
                      panel = panel == 1 ? null : 1;
                    }),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    icon: const Icon(Icons.bluetooth),
                    label: const Text('Игра по Bluetooth'),
                    onPressed: () => setState(() => panel = 2),
                  ),
                  if (panel != null) ...[
                    const SizedBox(height: 20),
                    _panel(),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _panel() {
    final c = widget.coordinator;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _mineCountSelector(),
            const SizedBox(height: 12),
            if (panel == 1) ..._wifiPanel(c) else ..._blePanel(c),
          ],
        ),
      ),
    );
  }

  Widget _mineCountSelector() {
    return Row(
      children: [
        const Text('Мин у каждого:'),
        Expanded(
          child: Slider(
            value: mineCount.toDouble(),
            min: minMineCount.toDouble(),
            max: maxMineCount.toDouble(),
            divisions: maxMineCount - minMineCount,
            label: '$mineCount',
            onChanged: (v) => setState(() => mineCount = v.round()),
          ),
        ),
      ],
    );
  }

  List<Widget> _wifiPanel(GameCoordinator c) => [
        FilledButton.icon(
          icon: const Icon(Icons.plagiarism),
          label: const Text('Создать игру (хост)'),
          onPressed: () {
            _apply();
            c.startWifiHost();
          },
        ),
        const Text('или подключиться:'),
        TextField(
          controller: _address,
          decoration: const InputDecoration(
            labelText: 'Адрес хоста:порт, например 192.168.1.5:45678',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: FilledButton.tonal(
                onPressed: () {
                  final parts = _address.text.split(':');
                  final addr = parts.first.trim();
                  final port =
                      int.tryParse(parts.elementAt(1)) ?? defaultTcpPort;
                  _apply();
                  c.connectWifi(addr, port);
                },
                child: const Text('Подключиться'),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Найти хоста автоматически',
              onPressed: searchingWifi ? null : _discoverWifi,
              icon: searchingWifi
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.radar),
            ),
          ],
        ),
        for (final h in foundHosts)
          ListTile(
            leading: const Icon(Icons.router),
            title: Text('$h'),
            onTap: () {
              _apply();
              c.connectWifi(h.address, h.port);
            },
          ),
      ];

  List<Widget> _blePanel(GameCoordinator c) => [
        if (c.mode != GameMode.bleGuest || !c.searching) ...[
          FilledButton(
            onPressed: () {
              _apply();
              c.startBleHost();
            },
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.plagiarism),
                SizedBox(width: 8),
                Text('Создать игру (вещать)'),
              ],
            ),
          ),
          const Text('Или найти соперника:'),
          FilledButton(
            onPressed: () {
              _apply();
              c.startBleScan();
            },
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.bluetooth_searching),
                SizedBox(width: 8),
                Text('Искать соперников'),
              ],
            ),
          ),
        ],
        for (final h in c.bleFound)
          ListTile(
            leading: const Icon(Icons.bluetooth),
            title: Text(h.displayName),
            subtitle: Text('Сигнал: ${h.rssi} дБм'),
            onTap: () {
              _apply();
              c.connectBle(h);
            },
          ),
        if (c.searching) ...[
          const Padding(
            padding: EdgeInsets.all(8),
            child: Center(child: CircularProgressIndicator()),
          ),
          FilledButton.tonal(
            onPressed: c.stopBleScan,
            child: const Text('Отменить поиск'),
          ),
        ],
      ];
}

// ---------- Выбор сложности бота ----------

class DifficultyScreen extends StatefulWidget {
  const DifficultyScreen({super.key, required this.coordinator});

  final GameCoordinator coordinator;

  @override
  State<DifficultyScreen> createState() => _DifficultyScreenState();
}

class _DifficultyScreenState extends State<DifficultyScreen> {
  @override
  Widget build(BuildContext context) {
    final current = widget.coordinator.botDifficulty;
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(
          onPressed: () => widget.coordinator.backToMenu(),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Выберите противника',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 16),
                  for (final d in BotDifficulty.values)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _DifficultyTile(
                        difficulty: d,
                        selected: d == current,
                        onTap: () => setState(
                          () => widget.coordinator.botDifficulty = d,
                        ),
                      ),
                    ),
                  const Spacer(),
                  FilledButton.icon(
                    icon: const Icon(Icons.anchor),
                    label: const Text('Отдать швартовы'),
                    onPressed: () => widget.coordinator.startBotGame(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------- Настройки ----------

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.coordinator,
  });

  final GameCoordinator coordinator;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late double _musicVolume;
  late double _effectsVolume;

  bool _loaded = false;

  @override
  void initState() {
    super.initState();

    _musicVolume = 0.7;
    _effectsVolume = 1.0;

    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final manager = widget.coordinator.soundManager;

    await manager.initialize();

    if (!mounted) return;

    setState(() {
      _musicVolume = manager.musicVolume;
      _effectsVolume = manager.effectsVolume;
      _loaded = true;
    });
  }

  void _changeMusic(double value) {
    setState(() => _musicVolume = value);

    unawaited(
      widget.coordinator.soundManager.setMusicVolume(value),
    );
  }

  void _changeEffects(double value) {
    setState(() => _effectsVolume = value);

    unawaited(
      widget.coordinator.soundManager.setEffectsVolume(value),
    );
  }

  Future<void> _confirmExit() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Выйти из игры?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      SystemNavigator.pop();
    }
  }

  Future<void> _confirmBackToMenu() async {
    final c = widget.coordinator;
    final String warning;
    switch (c.stage) {
      case AppStage.battle:
        warning = 'Партия будет прервана.';
      case AppStage.placement:
        warning = 'Расстановка будет потеряна.';
      case AppStage.connecting:
        warning = 'Соединение будет прервано.';
      case AppStage.botSetup:
      case AppStage.menu:
        warning = '';
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Выйти в меню?'),
        content: warning.isEmpty ? null : Text(warning),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      c.backToMenu();
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Настройки'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: !_loaded
                  ? const Center(
                      child: CircularProgressIndicator(),
                    )
                  : SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _volumeControl(
                            title: 'Музыка',
                            icon: _musicVolume == 0
                                ? Icons.music_off
                                : Icons.music_note,
                            value: _musicVolume,
                            onChanged: _changeMusic,
                          ),
                          const SizedBox(height: 16),
                          _volumeControl(
                            title: 'Звуковые эффекты',
                            icon: _effectsVolume == 0
                                ? Icons.volume_off
                                : Icons.volume_up,
                            value: _effectsVolume,
                            onChanged: _changeEffects,
                          ),
                          const SizedBox(height: 24),
                          const Divider(),
                          if (widget.coordinator.stage == AppStage.battle ||
                              widget.coordinator.stage ==
                                  AppStage.placement)
                            ListTile(
                              leading: const Icon(Icons.home_outlined),
                              title: const Text('В меню'),
                              onTap: _confirmBackToMenu,
                            ),
                          ListTile(
                            leading: const Icon(Icons.exit_to_app),
                            title: const Text('Выход из игры'),
                            onTap: _confirmExit,
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _volumeControl({
    required String title,
    required IconData icon,
    required double value,
    required ValueChanged<double> onChanged,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Icon(icon, size: 28),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Text(
                  '${(value * 100).round()}%',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
            Slider(
              value: value,
              min: 0,
              max: 1,
              divisions: 100,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }
}

// ---------- Подключение ----------

class ConnectingScreen extends StatelessWidget {
  const ConnectingScreen({super.key, required this.coordinator});

  final GameCoordinator coordinator;

  @override
  Widget build(BuildContext context) {
    final c = coordinator;

    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 20),
                    Text(c.statusText, textAlign: TextAlign.center),
                    if (c.mode == GameMode.wifiHost) ...[
                      const SizedBox(height: 16),
                      Text(
                        'Ваш адрес (для ручного подключения):',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.outline,
                        ),
                      ),
                      for (final a in c.hostAddresses)
                        SelectableText('$a:${c.hostPort}'),
                    ],
                    if (c.errorText != null) ...[
                      const SizedBox(height: 16),
                      Text(
                        c.errorText!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    OutlinedButton(
                      onPressed: c.backToMenu,
                      child: const Text('Отмена'),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: SoundSettingsButton(coordinator: coordinator),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------- Расстановка ----------

const _sizeNames = {
  1: 'однопалубный',
  2: 'двухпалубный',
  3: 'трёхпалубный',
  4: 'четырёхпалубный',
};

class PlacementScreen extends StatefulWidget {
  const PlacementScreen({super.key, required this.coordinator});

  final GameCoordinator coordinator;

  @override
  State<PlacementScreen> createState() => _PlacementScreenState();
}

class _PlacementScreenState extends State<PlacementScreen> {
  final List<Ship> _ships = <Ship>[];
  final Set<Cell> _mines = <Cell>{};
  final Random _rng = Random();

  int _nextId = 0;
  int _selectedSize = 4;
  bool _horizontal = true;
  int? _selectedShipId;

  GameSession get _session => widget.coordinator.session!;

  Board get _board {
    final b = Board();
    b.ships.addAll(_ships);
    b.mines.addAll(_mines);
    return b;
  }

  int _remaining(int size) =>
      fleet.where((s) => s == size).length -
      _ships.where((s) => s.size == size).length;

  bool get _shipsDone => fleet.every((size) => _remaining(size) == 0);

  bool _isHorizontal(Ship s) =>
      s.cells.map((c) => c.y).toSet().length == 1;

  void _placeAt(Cell tapped) {
    if (_selectedShipId != null) {
      final ship = _ships.firstWhere((s) => s.id == _selectedShipId);
      if (ship.contains(tapped)) {
        setState(() => _selectedShipId = null);
        return;
      }
      _tryMoveShip(_selectedShipId!, tapped);
      return;
    }

    final hit = _ships.where((s) => s.contains(tapped)).toList();
    if (hit.isNotEmpty) {
      setState(() {
        _selectedShipId = hit.first.id;
        _horizontal = _isHorizontal(hit.first);
      });
      return;
    }

    if (!_shipsDone) {
      var x0 = tapped.x;
      var y0 = tapped.y;

      if (_horizontal) {
        x0 = min(x0, boardSize - _selectedSize);
      } else {
        y0 = min(y0, boardSize - _selectedSize);
      }

      final cells = List.generate(
        _selectedSize,
        (i) => _horizontal ? Cell(x0 + i, y0) : Cell(x0, y0 + i),
      );

      if (!_canPlace(cells)) {
        _snack('Слишком близко к другому кораблю');
        return;
      }

      setState(() {
        _ships.add(Ship(_nextId++, cells));

        for (final size in fleet) {
          if (_remaining(size) > 0) {
            _selectedSize = size;
            break;
          }
        }
      });
      return;
    }

    setState(() {
      if (_mines.remove(tapped)) return;

      if (_mines.length >= _session.mineCount) {
        _snack('Мин уже достаточно: ${_session.mineCount}');
        return;
      }

      if (_ships.any((s) => s.contains(tapped))) {
        _snack('Мина не может стоять на корабле');
        return;
      }

      _mines.add(tapped);
    });
  }

  void _tryMoveShip(int shipId, Cell anchor) {
    final idx = _ships.indexWhere((s) => s.id == shipId);
    if (idx == -1) return;

    final ship = _ships[idx];
    final size = ship.size;

    var x0 = anchor.x;
    var y0 = anchor.y;
    if (_horizontal) {
      x0 = min(x0, boardSize - size);
    } else {
      y0 = min(y0, boardSize - size);
    }

    final cells = List.generate(
      size,
      (i) => _horizontal ? Cell(x0 + i, y0) : Cell(x0, y0 + i),
    );

    if (!_canPlaceExcluding(cells, shipId)) {
      _snack('Слишком близко к другому кораблю');
      return;
    }

    setState(() {
      _ships[idx] = Ship(ship.id, cells);
      _selectedShipId = null;
    });
  }

  bool _canPlace(List<Cell> cells) => _canPlaceExcluding(cells, null);

  bool _canPlaceExcluding(List<Cell> cells, int? excludeShipId) {
    for (final ship in _ships) {
      if (excludeShipId != null && ship.id == excludeShipId) continue;
      for (final a in ship.cells) {
        for (final b in cells) {
          if (a.chebyshevTo(b) < 2) return false;
        }
      }
    }
    return true;
  }

  void _rotate() {
    if (_selectedShipId != null) {
      final idx = _ships.indexWhere((s) => s.id == _selectedShipId);
      if (idx != -1) {
        final ship = _ships[idx];
        final newHorizontal = !_isHorizontal(ship);
        final size = ship.size;
        final anchor = ship.cells.first;

        var x0 = anchor.x;
        var y0 = anchor.y;
        if (newHorizontal) {
          x0 = min(x0, boardSize - size);
        } else {
          y0 = min(y0, boardSize - size);
        }

        final cells = List.generate(
          size,
          (i) => newHorizontal ? Cell(x0 + i, y0) : Cell(x0, y0 + i),
        );

        if (!_canPlaceExcluding(cells, ship.id)) {
          _snack('Корабль не поворачивается — не хватает места');
          return;
        }

        setState(() {
          _ships[idx] = Ship(ship.id, cells);
          _horizontal = newHorizontal;
        });
        return;
      }
    }

    setState(() => _horizontal = !_horizontal);
  }

  void _auto() {
    setState(() {
      final p = randomPlacement(_rng, _session.mineCount);

      _ships
        ..clear()
        ..addAll(p.ships);

      _mines
        ..clear()
        ..addAll(p.mines);

      _nextId = _ships.length;
      _selectedShipId = null;
    });
  }

  void _clear() {
    setState(() {
      _ships.clear();
      _mines.clear();
      _nextId = 0;
      _selectedSize = 4;
      _selectedShipId = null;
    });
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  Future<void> _confirmExit() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Выйти в меню?'),
        content: const Text('Расстановка будет потеряна.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      widget.coordinator.backToMenu();
    }
  }

  @override
  Widget build(BuildContext context) {
    final waitingOpponent = !_session.placed[1 - _session.myIndex];
    final selectedShip = _selectedShipId == null
        ? null
        : _ships.firstWhere((s) => s.id == _selectedShipId);

    return Scaffold(
      appBar: AppBar(
        leading: BackButton(
          onPressed: _confirmExit,
        ),
        title: const Text('Расстановка флота'),
        actions: [
          IconButton(
            tooltip: _horizontal ? 'Горизонтально' : 'Вертикально',
            onPressed: _rotate,
            icon: Icon(_horizontal ? Icons.swap_horiz : Icons.swap_vert),
          ),
          IconButton(
            tooltip: 'Расставить случайно',
            onPressed: _auto,
            icon: const Icon(Icons.casino),
          ),
          IconButton(
            tooltip: 'Очистить',
            onPressed: _clear,
            icon: const Icon(Icons.delete_outline),
          ),
          SoundSettingsButton(coordinator: widget.coordinator),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final boardWidth = min(
              constraints.maxWidth - 8,
              constraints.maxHeight - 220,
            );

            return SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Wrap(
                      spacing: 6,
                      children: [
                        for (final size in [4, 3, 2, 1])
                          ChoiceChip(
                            label: Text(
                              '$size — осталось: ${_remaining(size)}',
                            ),
                            selected: _selectedSize == size &&
                                !_shipsDone &&
                                _selectedShipId == null,
                            onSelected: _selectedShipId != null
                                ? null
                                : (_) {
                                    setState(() => _selectedSize = size);
                                  },
                          ),
                      ],
                    ),
                  ),
                  Center(
                    child: BoardWidget(
                      board: _board,
                      role: BoardRole.mine,
                      width: boardWidth.clamp(120, 480),
                      onCellTap: _placeAt,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Column(
                      children: [
                        // Контекстная подсказка — что делать прямо сейчас.
                        Text(
                          selectedShip != null
                              ? '${_sizeNames[selectedShip.size]} выбран: '
                                  'тапните клетку — передвинуть, '
                                  'или корабль — снять выделение.'
                              : _shipsDone
                                  ? 'Корабли готовы. Ставьте мины '
                                      '(${_mines.length}/${_session.mineCount}).'
                                  : 'Ставим ${_sizeNames[_selectedSize]}. '
                                      'Клетка — начало корабля.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 4),
                        // Постоянная строка правил-подсказок по жестам.
                        Text(
                          'Тап по кораблю — двигать · '
                          'стрелки — повернуть · '
                          'кубик — случайно · '
                          'корзина — очистить',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton(
                    onPressed:
                        _shipsDone && _mines.length == _session.mineCount
                            ? () {
                                widget.coordinator.submitPlacement(
                                  _ships,
                                  _mines,
                                );
                              }
                            : null,
                    child: const Text('Готово — в бой!'),
                  ),
                  if (waitingOpponent)
                    const Padding(
                      padding: EdgeInsets.all(6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          SizedBox(width: 8),
                          Text('Соперник ещё расставляется...'),
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

// ---------- Бой ----------

class BattleScreen extends StatefulWidget {
  const BattleScreen({super.key, required this.coordinator});

  final GameCoordinator coordinator;

  @override
  State<BattleScreen> createState() => _BattleScreenState();
}

class _BattleScreenState extends State<BattleScreen> {
  final GlobalKey<BoardWidgetState> _enemyKey =
      GlobalKey<BoardWidgetState>();

  final GlobalKey<BoardWidgetState> _myKey =
      GlobalKey<BoardWidgetState>();

  StreamSubscription<SessionEvent>? _sub;

  static const Duration _shotLockDuration = Duration(milliseconds: 2000);

  bool _shotLocked = false;
  Timer? _shotLockTimer;

  bool _sheetOpen = false;
  bool _surrenderPromptShown = false;
  bool _selectingSurrenderShip = false;
  bool _dialogShown = false;

  @override
  void initState() {
    super.initState();
    _sub = widget.coordinator.session!.events.listen(_onEvent);
  }

  @override
  void dispose() {
    _shotLockTimer?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  void _lockShooting() {
    _shotLockTimer?.cancel();
    if (mounted) setState(() => _shotLocked = true);
    _shotLockTimer = Timer(_shotLockDuration, () {
      if (!mounted) return;
      setState(() => _shotLocked = false);
    });
  }

  void _onEvent(SessionEvent event) {
    final session = widget.coordinator.session;
    if (session == null || !mounted) return;

    debugPrint('ANIMATION EVENT: ${event.runtimeType}');

    if (event is ShotEvent) {
      _lockShooting();

      final target =
          event.byIndex == session.myIndex ? _enemyKey : _myKey;

      debugPrint(
        'SHOT: ${event.result.outcome}, '
        'board mounted: ${target.currentState != null}',
      );

      target.currentState?.playShot(event.result);
    } else if (event is ShipSurrenderEvent) {
      _lockShooting();
      final target =
          event.byIndex == session.myIndex ? _myKey : _enemyKey;
      target.currentState?.playSurrender(event.result);
    } else if (event is GameOverEvent) {
      _lockShooting();
      _showResult(event);
    }
  }

  Future<void> _showFriendlyFireWarning() async {
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 64),
        titlePadding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
        actionsPadding: const EdgeInsets.only(right: 8, bottom: 4),
        title: const Text(
          'Огонь по своим не допустим!',
          style: TextStyle(fontSize: 16),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Понятно'),
          ),
        ],
      ),
    );
  }

  Future<void> _showResult(GameOverEvent event) async {
    if (_dialogShown) return;

    _dialogShown = true;

    await Future<void>.delayed(const Duration(milliseconds: 3000));

    if (!mounted) return;

    final session = widget.coordinator.session!;
    final iWon = event.winnerIndex == session.myIndex;

    unawaited(
      widget.coordinator.soundManager.playMusic(
        iWon ? 'victory.mp3' : 'defeat.mp3',
        loop: false,
      ),
    );

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(iWon ? '🏆 Победа!' : '☠️ Поражение'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(event.reason),
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 8),
              _buildStatistics(session),
            ],
          ),
        ),
        actions: [
          if (widget.coordinator.mode == GameMode.bot)
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                _dialogShown = false;
                widget.coordinator.startBotGame();
              },
              child: const Text('Ещё партия'),
            ),
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              widget.coordinator.backToMenu();
            },
            child: const Text('В меню'),
          ),
        ],
      ),
    );
  }

  Widget _buildStatistics(GameSession session) {
    final me = session.myIndex;
    final opp = 1 - me;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Ваша статистика',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        _statRow('Выстрелов', '${session.shotsOf(me)}'),
        _statRow('Попаданий', '${session.hitsOf(me)}'),
        _statRow('Промахов', '${session.missesOf(me)}'),
        _statRow('Подрывов на минах', '${session.mineBlastsOf(me)}'),
        _statRow(
          'Точность',
          '${(session.hitRateOf(me) * 100).toStringAsFixed(1)}%',
        ),
        const SizedBox(height: 12),
        Text(
          'Статистика ${session.enemyName}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        _statRow('Выстрелов', '${session.shotsOf(opp)}'),
        _statRow('Попаданий', '${session.hitsOf(opp)}'),
        _statRow('Промахов', '${session.missesOf(opp)}'),
        _statRow('Подрывов на минах', '${session.mineBlastsOf(opp)}'),
        _statRow(
          'Точность',
          '${(session.hitRateOf(opp) * 100).toStringAsFixed(1)}%',
        ),
      ],
    );
  }

  Widget _statRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }

  Future<void> _openSurrenderSheet() async {
    if (_sheetOpen || _surrenderPromptShown) return;

    _sheetOpen = true;
    _surrenderPromptShown = true;

    await showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '⚓ Вы подорвались на мине!',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Нажмите «Выбрать», затем коснитесь подсвеченного корабля '
                'на своём поле.',
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () {
                  setState(() => _selectingSurrenderShip = true);
                  Navigator.of(context).pop();
                },
                child: const Text('Выбрать корабль'),
              ),
            ],
          ),
        ),
      ),
    );

    _sheetOpen = false;
    if (mounted) setState(() {});
  }

  Future<void> _onMyCellTap(Cell cell) async {
    final session = widget.coordinator.session;
    if (session == null) return;

    if (!session.mustChooseShip || !_selectingSurrenderShip) {
      await _showFriendlyFireWarning();
      return;
    }

    final availableShips = session.myBoard.surrenderableShips;
    Ship? selectedShip;

    for (final ship in availableShips) {
      if (ship.cells.contains(cell)) {
        selectedShip = ship;
        break;
      }
    }

    if (selectedShip == null) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          const SnackBar(content: Text('Выберите подсвеченный корабль')),
        );
      return;
    }

    final ship = selectedShip;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Отдать этот корабль?'),
        content: Text(
          '${ship.size}-палубный корабль будет уничтожен. '
          '${ship.damaged.isEmpty ? 'Он целый.' : 'Подбито палуб: ${ship.damaged.length}.'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Отдать'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      setState(() => _selectingSurrenderShip = false);
      widget.coordinator.surrenderShip(ship.id);
    }
  }

  String _statusText(GameSession session) {
    if (session.phase == GamePhase.finished) {
      return session.winner == session.myIndex
          ? 'Вы победили!'
          : 'Вы проиграли';
    }

    if (session.mustChooseShip) {
      return 'Вы на мине — отдайте корабль';
    }

    if (session.enemyChoosingShip) {
      return 'Соперник на мине — выбирает корабль...';
    }

    if (session.isMyTurn) return 'Ваш ход — стреляйте!';

    return 'Ход соперника...';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.coordinator;
    final initialSession = c.session!;

    if (initialSession.mustChooseShip && !_sheetOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openSurrenderSheet();
      });
    }

    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final session = c.session!;

        if (!session.mustChooseShip) {
          _surrenderPromptShown = false;
          _selectingSurrenderShip = false;
        }

        return Scaffold(
          body: SafeArea(
            child: Stack(
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final boardSize = min(
                      constraints.maxWidth - 12,
                      (constraints.maxHeight - 160) / 2,
                    );

                    return Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(6),
                          child: Text(
                            _statusText(session),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: session.isMyTurn
                                  ? Theme.of(context).colorScheme.primary
                                  : null,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                'Ваши: ${session.myBoard.floatingCount}',
                                style: const TextStyle(fontSize: 12),
                              ),
                              const SizedBox(width: 16),
                              Text(
                                'Врага: ${session.enemyBoard.floatingCount}',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        if (c.errorText != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              c.errorText!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                        Center(
                          child: BoardWidget(
                            key: _enemyKey,
                            board: session.enemyBoard,
                            role: BoardRole.enemy,
                            width: boardSize.clamp(120, 480),
                            canShoot: session.isMyTurn && !_shotLocked,
                            onCellTap: (cell) {
                              if (!session.isMyTurn || _shotLocked) return;

                              _lockShooting();

                              try {
                                c.shoot(cell);
                              } catch (_) {
                                if (mounted) {
                                  _shotLockTimer?.cancel();
                                  setState(() => _shotLocked = false);
                                }
                                rethrow;
                              }
                            },
                          ),
                        ),
                        const Spacer(),
                        Center(
                          child: BoardWidget(
                            key: _myKey,
                            board: session.myBoard,
                            role: BoardRole.mine,
                            width: boardSize.clamp(120, 480),
                            surrenderShipIds: session.mustChooseShip
                                ? session.myBoard.surrenderableShips
                                    .map((s) => s.id)
                                    .toSet()
                                : const <int>{},
                            onCellTap: _onMyCellTap,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${c.myName} · мин осталось: '
                          '${session.myBoard.mines.length}',
                        ),
                        const SizedBox(height: 4),
                      ],
                    );
                  },
                ),
                Positioned(
                  top: 4,
                  right: 4,
                  child: SoundSettingsButton(coordinator: c),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}