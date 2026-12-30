/// Координатор партии: меню → соединение → расстановка → бой → результат.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../audio/sound_manager.dart';
import 'core/bot.dart';
import 'core/models.dart';
import 'core/protocol.dart';
import 'core/rules.dart';
import 'core/session.dart';
import 'net/ble_transport.dart';
import 'net/connection.dart';
import 'net/loopback_transport.dart';
import 'net/tcp_transport.dart';
import 'net/transport.dart';

enum GameMode { none, bot, wifiHost, wifiGuest, bleHost, bleGuest }

enum AppStage { menu, botSetup, connecting, placement, battle }

class GameCoordinator extends ChangeNotifier with WidgetsBindingObserver {
  final Random _rng = Random();
  final SoundManager soundManager = SoundManager();

  GameCoordinator() {
    WidgetsBinding.instance.addObserver(this);
    unawaited(soundManager.playMusic('menu.mp3'));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        unawaited(soundManager.pauseForBackground());
      case AppLifecycleState.resumed:
        unawaited(soundManager.resumeForBackground());
      case AppLifecycleState.detached:
        break;
    }
  }

  GameMode mode = GameMode.none;
  AppStage stage = AppStage.menu;

  GameSession? session;
  GameConnection? connection;
  String myName = 'Капитан';
  int mineCount = defaultMineCount;

  /// Сложность бота (выбирается на экране выбора сложности).
  BotDifficulty botDifficulty = BotDifficulty.senior;

  String statusText = '';
  String? errorText;

  List<String> hostAddresses = const [];
  int hostPort = defaultTcpPort;

  List<BleGameHost> bleFound = const [];
  bool searching = false;

  Bot? _bot;
  GameSession? _botSession;
  RawDatagramSocket? _udpResponder;
  TcpHostTransport? _tcpHost;
  TcpGuestTransport? _tcpGuest;
  BleHostTransport? _bleHost;
  BleGuestTransport? _bleGuest;

  StreamSubscription<Msg>? _msgSub;
  StreamSubscription<SessionEvent>? _eventSub;
  StreamSubscription<BleGameHost>? _bleFoundSub;

  bool _disposed = false;

  /// Поколение попытки. Увеличивается при отмене или смене режима,
  /// чтобы завершившиеся async-операции не меняли состояние новой попытки.
  int _attempt = 0;

  /// Очередь закрытия BLE-транспорта.
  ///
  /// Новая BLE-операция начинается только после фактического завершения
  /// предыдущего закрытия. Future.timeout здесь не используется:
  /// он не отменяет платформенную операцию и допускает конфликт адаптера.
  Future<void> _bleCloseTail = Future<void>.value();

  /// Добавляет закрытие BLE-ресурса в общую последовательную очередь.
  Future<void> _queueBleClose(Future<void> Function() action) {
    final next = _bleCloseTail.then((_) async {
      try {
        await action();
      } on Object {
        // Ошибка закрытия не должна ломать очередь следующих закрытий.
      }
    });

    _bleCloseTail = next;
    return next;
  }

  // ---------- Музыка и эффекты ----------

  void _playMusic(String file, {bool loop = true}) {
    if (_disposed) return;
    unawaited(soundManager.playMusic(file, loop: loop));
  }

  void _playEffect(String file) {
    if (_disposed) return;
    unawaited(soundManager.playEffect(file));
  }

  void _playEffectAfter(String file, Duration delay) {
    unawaited(Future<void>.delayed(delay, () {
      if (_disposed) return;
      _playEffect(file);
    }));
  }

  void _playShotSounds(ShotEvent event, int myIndex) {
    _playEffect('torpedo.mp3');

    switch (event.result.outcome) {
      case ShotOutcome.hit:
        _playEffectAfter('hit.mp3', const Duration(milliseconds: 650));

      case ShotOutcome.miss:
        _playEffectAfter('splash.mp3', const Duration(milliseconds: 700));

      case ShotOutcome.mine:
        // Я подорвался на мине соперника → тревога.
        // Соперник подорвался на моей мине → «поймал» (моя мина сработала).
        final iShot = event.byIndex == myIndex;
        _playEffectAfter(
          iShot ? 'alarm.mp3' : 'catched.mp3',
          const Duration(milliseconds: 650),
        );

      case ShotOutcome.sunk:
        _playEffectAfter('hit.mp3', const Duration(milliseconds: 650));
        _playEffectAfter('sinking.mp3', const Duration(milliseconds: 1200));
    }
  }

  void _playSurrenderSounds() {
    // Сценарий подрыва на мине:
    //   1. Выстрел в мину → alarm.mp3 / catched.mp3 (в _playShotSounds).
    //   2. Отдача корабля → mine.mp3, затем sinking.mp3.
    _playEffect('mine.mp3');
    _playEffectAfter('sinking.mp3', const Duration(milliseconds: 800));
  }

  // ---------- Меню ----------

  void backToMenu() {
    _teardown();
    mode = GameMode.none;
    stage = AppStage.menu;
    statusText = '';
    errorText = null;
    bleFound = const [];
    searching = false;

    _playMusic('menu.mp3');
    notifyListeners();
  }

  /// Переход к экрану выбора сложности бота.
  void openBotSetup() {
    stage = AppStage.botSetup;
    notifyListeners();
  }

  // ---------- Игра с компьютером ----------

  void startBotGame() {
    _teardown();
    mode = GameMode.bot;
    stage = AppStage.placement;
    errorText = null;

    _playMusic('placement.mp3');

    final (transportMine, transportBot) = PipeTransport.paired();
    final connectionMine = GameConnection(transportMine);
    session = GameSession(myIndex: 0, send: connectionMine.send);
    connectionMine.messages.listen(session!.handle);

    final connectionBot = GameConnection(transportBot);
    _botSession = GameSession(myIndex: 1, send: connectionBot.send);
    connectionBot.messages.listen(_botSession!.handle);

    session!.mineCount = mineCount;
    _botSession!.mineCount = mineCount;
    session!.setMyName(myName);
    _botSession!.setMyName('Компьютер');

    final botPlacement = randomPlacement(_rng, mineCount);
    _botSession!.submitPlacement(botPlacement.ships, botPlacement.mines);

    _bot = Bot(_botSession!, difficulty: botDifficulty);

    _wireSessionEvents();
    notifyListeners();
  }

  // ---------- Wi-Fi ----------

  Future<void> startWifiHost() async {
    _teardown();
    final myAttempt = _attempt;

    mode = GameMode.wifiHost;
    stage = AppStage.connecting;
    statusText = 'Открываем порт...';
    errorText = null;
    notifyListeners();

    try {
      _tcpHost = TcpHostTransport();
      hostPort = _tcpHost!.port;
      await _tcpHost!.start();
      if (myAttempt != _attempt) return;

      hostAddresses = await TcpHostTransport.localAddresses();
      if (myAttempt != _attempt) return;

      _udpResponder = await startUdpResponder(hostPort);
      if (myAttempt != _attempt) return;

      statusText = 'Ждём соперника...';
      notifyListeners();

      await _tcpHost!.waitForClient().timeout(const Duration(minutes: 5));
      if (myAttempt != _attempt) return;

      _connectTo(_tcpHost!, isHost: true);
      statusText = 'Соперник подключился!';
      stage = AppStage.placement;
      _playMusic('placement.mp3');
      notifyListeners();
    } on Object catch (e) {
      if (myAttempt != _attempt) return;
      errorText = 'Не удалось открыть игру: $e';
      stage = AppStage.menu;
      _playMusic('menu.mp3');
      notifyListeners();
    }
  }

  Future<List<DiscoveredHost>> discoverWifiHosts() =>
      discoverHosts(timeout: const Duration(seconds: 4));

  Future<void> connectWifi(String address, int port) async {
    _teardown();
    final myAttempt = _attempt;

    mode = GameMode.wifiGuest;
    stage = AppStage.connecting;
    statusText = 'Подключаемся к $address:$port...';
    errorText = null;
    notifyListeners();

    try {
      _tcpGuest = TcpGuestTransport(address, port: port);
      await _tcpGuest!.connect();
      if (myAttempt != _attempt) return;

      _connectTo(_tcpGuest!, isHost: false);
      statusText = 'Подключено!';
      stage = AppStage.placement;
      _playMusic('placement.mp3');
      notifyListeners();
    } on Object catch (e) {
      if (myAttempt != _attempt) return;
      errorText = 'Не удалось подключиться: $e';
      stage = AppStage.menu;
      _playMusic('menu.mp3');
      notifyListeners();
    }
  }

  // ---------- Bluetooth ----------

  Future<void> startBleHost() async {
    _teardown();
    final myAttempt = _attempt;

    mode = GameMode.bleHost;
    stage = AppStage.connecting;
    statusText = 'Включаем вещание...';
    errorText = null;
    notifyListeners();

    // Ждём полного освобождения адаптера предыдущей попыткой.
    await _bleCloseTail;
    if (myAttempt != _attempt || _disposed) return;

    final host = BleHostTransport();
    _bleHost = host;

    try {
      await host.start('$kHostPrefix · $myName');

      if (myAttempt != _attempt || _disposed) return;

      connection = GameConnection(host);
      _attachSession(isHost: true);

      statusText = 'Вещаем. Соперник найдёт вас в списке.';
      stage = AppStage.placement;
      _playMusic('placement.mp3');
      notifyListeners();
    } on Object catch (e) {
      if (myAttempt != _attempt) return;

      if (identical(_bleHost, host)) {
        _bleHost = null;
      }

      unawaited(_queueBleClose(host.close));

      errorText = 'Bluetooth недоступен: $e';
      stage = AppStage.menu;
      _playMusic('menu.mp3');
      notifyListeners();
    }
  }

  Future<void> startBleScan() async {
    _teardown();
    final myAttempt = _attempt;

    mode = GameMode.bleGuest;
    searching = true;
    bleFound = const [];
    errorText = null;
    statusText = 'Ищем соперников...';
    notifyListeners();

    // Ждём полного освобождения адаптера предыдущей попыткой.
    await _bleCloseTail;
    if (myAttempt != _attempt || _disposed) return;

    final guest = BleGuestTransport();
    _bleGuest = guest;

    try {
      _bleFoundSub = guest.found.listen((host) {
        if (myAttempt != _attempt || _disposed) return;

        final known = bleFound.any((h) => h.peripheral == host.peripheral);
        if (known) return;

        bleFound = [...bleFound, host];
        notifyListeners();
      });

      await guest.startScan();

      if (myAttempt != _attempt || _disposed) return;
    } on Object catch (e) {
      if (myAttempt != _attempt) return;

      final subscription = _bleFoundSub;
      _bleFoundSub = null;

      if (identical(_bleGuest, guest)) {
        _bleGuest = null;
      }

      searching = false;
      errorText = 'Bluetooth недоступен: $e';

      unawaited(_queueBleClose(() async {
        await subscription?.cancel();
        await guest.close();
      }));

      notifyListeners();
    }
  }

  /// Остановить сканирование BLE (кнопка «Отменить поиск»).
  Future<void> stopBleScan() async {
    if (!searching && _bleGuest == null) return;

    // Аннулируем текущую попытку сразу, до любого await.
    _attempt++;

    searching = false;
    bleFound = const [];

    final subscription = _bleFoundSub;
    final guest = _bleGuest;

    _bleFoundSub = null;
    _bleGuest = null;

    // Сначала отменяем подписку, затем закрываем транспорт.
    final closing = _queueBleClose(() async {
      await subscription?.cancel();
      await guest?.close();
    });

    if (!_disposed) notifyListeners();

    await closing;
  }

  Future<void> connectBle(BleGameHost host) async {
    final myAttempt = _attempt;
    final guest = _bleGuest;

    if (guest == null || myAttempt != _attempt) return;

    statusText = 'Подключаемся к ${host.displayName}...';
    errorText = null;
    notifyListeners();

    try {
      await guest.connect(host);

      if (myAttempt != _attempt || _disposed) return;
      if (!identical(_bleGuest, guest)) return;

      _connectTo(guest, isHost: false);

      searching = false;
      statusText = 'Подключено!';
      stage = AppStage.placement;
      _playMusic('placement.mp3');
      notifyListeners();
    } on Object catch (e) {
      if (myAttempt != _attempt || _disposed) return;

      final subscription = _bleFoundSub;
      _bleFoundSub = null;

      if (identical(_bleGuest, guest)) {
        _bleGuest = null;
      }

      searching = false;
      errorText = 'Не удалось подключиться: $e';

      unawaited(_queueBleClose(() async {
        await subscription?.cancel();
        await guest.close();
      }));

      notifyListeners();
    }
  }

  // ---------- Общая часть ----------

  void _connectTo(Transport transport, {required bool isHost}) {
    connection = GameConnection(transport);
    _attachSession(isHost: isHost);
  }

  void _attachSession({required bool isHost}) {
    session = GameSession(myIndex: isHost ? 0 : 1, send: connection!.send);

    _msgSub = connection!.messages.listen(
      session!.handle,
      onDone: _onDisconnected,
      onError: (Object e) => _onDisconnected(),
    );

    session!.setMyName(myName);

    if (isHost) {
      connection!.send(msgConfig(mineCount));
    }

    _wireSessionEvents();
  }

  void _wireSessionEvents() {
    _eventSub?.cancel();

    _eventSub = session!.events.listen((event) {
      if (event is PhaseEvent) {
        switch (event.phase) {
          case GamePhase.battle:
            stage = AppStage.battle;
            _playMusic('battle.mp3');

          case GamePhase.finished:
            stage = AppStage.battle;

          case GamePhase.waitingPlacement:
          case GamePhase.awaitingGiveShip:
            break;
        }
      }

      if (event is ShotEvent) {
        _playShotSounds(event, session!.myIndex);
      }

      if (event is ShipSurrenderEvent) {
        _playSurrenderSounds();
      }

      // Звук победы/поражения запускает BattleScreen._showResult
      // одновременно с показом диалога.

      notifyListeners();
    });
  }

  void _onDisconnected() {
    if (mode == GameMode.bot) return;

    errorText = 'Связь с соперником потеряна';
    notifyListeners();
  }

  void submitPlacement(List<Ship> ships, Set<Cell> mines) {
    session!.submitPlacement(ships, mines);
    notifyListeners();
  }

  void shoot(Cell cell) {
    session?.shoot(cell);
    notifyListeners();
  }

  void surrenderShip(int shipId) {
    session?.surrenderShip(shipId);
    notifyListeners();
  }

  void _teardown() {
    _attempt++;

    _msgSub?.cancel();
    _msgSub = null;

    _eventSub?.cancel();
    _eventSub = null;

    final foundSubscription = _bleFoundSub;
    _bleFoundSub = null;

    _bot?.dispose();
    _bot = null;
    _botSession = null;

    _udpResponder?.close();
    _udpResponder = null;

    _tcpHost?.close();
    _tcpHost = null;

    _tcpGuest?.close();
    _tcpGuest = null;

    // Синхронно отсоединяем старые транспорты от координатора.
    final previousBleHost = _bleHost;
    final previousBleGuest = _bleGuest;

    _bleHost = null;
    _bleGuest = null;

    // Закрытие выполняется строго по очереди.
    unawaited(_queueBleClose(() async {
      await foundSubscription?.cancel();
      await previousBleHost?.close();
      await previousBleGuest?.close();
    }));

    connection = null;
    session = null;
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _teardown();
    unawaited(soundManager.dispose());
    super.dispose();
  }
}