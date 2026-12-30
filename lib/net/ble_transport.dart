/// Транспорт по Bluetooth LE.
///
/// Хост (периферийная роль) публикует сервис игры и отвечает на записи,
/// гость (центральная роль) находит хоста по сервису/имени, подключается
/// и пишет. Обе роли и обе платформы (Android, iOS) даёт один пакет —
/// bluetooth_low_energy.
///
/// Куски: длинные сообщения режутся на записи/уведомления по MTU,
/// сборка на приёмнике — обычным MessageAssembler (префикс длины).
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';

import 'transport.dart';

/// Сервис и характеристики игры (собственные UUID).
const String kGameServiceUuid = '1f6a0b2d-4c8e-4f3a-9b7d-2e5c8a1d4f60';
const String kRxCharUuid = '1f6a0b2d-4c8e-4f3a-9b7d-2e5c8a1d4f61';
const String kTxCharUuid = '1f6a0b2d-4c8e-4f3a-9b7d-2e5c8a1d4f62';

/// Префикс имени вещающего хоста — по нему тоже опознаём соперника.
const String kHostPrefix = 'Морской бой';

/// Найденный по Bluetooth хост игры.
class BleGameHost {
  final Peripheral peripheral;
  final String? name;
  final int rssi;

  BleGameHost(this.peripheral, this.name, this.rssi);

  /// Имя для списка: убираем префикс игры, оставляем имя игрока.
  String get displayName {
    final n = name ?? '';
    if (n.startsWith('$kHostPrefix · ')) {
      return n.substring(kHostPrefix.length + 3);
    }
    return n.isEmpty ? 'Без имени' : n;
  }
}

/// Хост: публикует сервис, принимает записи соперника, шлёт уведомления.
class BleHostTransport implements Transport {
  final PeripheralManager _manager = PeripheralManager();
  final StreamController<Uint8List> _incoming =
      StreamController<Uint8List>.broadcast();
  final List<Central> _centrals = <Central>[];
  GATTService? _service;
  GATTCharacteristic? _tx;
  GATTCharacteristic? _rx;
  StreamSubscription<void>? _writeSub;
  StreamSubscription<void>? _connSub;
  Future<void> _sendQueue = Future<void>.value();
  bool _started = false;

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  /// Публикует сервис игры и начинает вещание под [name].
  Future<void> start(String name) async {
    if (_started) return;
    _started = true;
    await _manager.authorize();

    final serviceUuid = UUID.fromString(kGameServiceUuid);
    final rxUuid = UUID.fromString(kRxCharUuid);
    final txUuid = UUID.fromString(kTxCharUuid);

    // Соперник пишет сюда.
    _rx = GATTCharacteristic.mutable(
      uuid: rxUuid,
      properties: [
        GATTCharacteristicProperty.write,
        GATTCharacteristicProperty.writeWithoutResponse,
      ],
      permissions: [GATTCharacteristicPermission.write],
      descriptors: [],
    );
    // Сюда хост шлёт уведомления.
    _tx = GATTCharacteristic.mutable(
      uuid: txUuid,
      properties: [
        GATTCharacteristicProperty.notify,
        GATTCharacteristicProperty.indicate,
      ],
      permissions: [GATTCharacteristicPermission.read],
      descriptors: [],
    );
    _service = GATTService(
      uuid: serviceUuid,
      isPrimary: true,
      includedServices: [],
      characteristics: [_rx!, _tx!],
    );

    _writeSub = _manager.characteristicWriteRequested.listen((eventArgs) async {
      if (eventArgs.characteristic.uuid != rxUuid) return;
      final central = eventArgs.central;
      if (!_centrals.contains(central)) _centrals.add(central);
      _incoming.add(eventArgs.request.value);
      try {
        await _manager.respondWriteRequest(eventArgs.request);
      } on Object {
        // Соединение, скорее всего, уже разорвано.
      }
    });
    _connSub = _manager.connectionStateChanged.listen((eventArgs) {
      if (eventArgs.state == ConnectionState.connected) {
        if (!_centrals.contains(eventArgs.central)) {
          _centrals.add(eventArgs.central);
        }
      } else {
        _centrals.remove(eventArgs.central);
      }
    });

    await _manager.addService(_service!);
    await _manager.startAdvertising(
      Advertisement(name: name, serviceUUIDs: [serviceUuid]),
    );
  }

  @override
  Future<void> send(Uint8List bytes) {
    // Сериализуем отправки: куски разных сообщений не должны чередоваться.
    _sendQueue = _sendQueue.then((_) => _sendChunked(bytes));
    return _sendQueue;
  }

  Future<void> _sendChunked(Uint8List bytes) async {
    for (final central in List.of(_centrals)) {
      var maxLen = 0;
      try {
        maxLen = await _manager.getMaximumNotifyLength(central);
      } on Object {
        _centrals.remove(central);
        continue;
      }
      if (maxLen <= 0) maxLen = 180;
      try {
        for (var offset = 0; offset < bytes.length; offset += maxLen) {
          final end =
              offset + maxLen > bytes.length ? bytes.length : offset + maxLen;
          await _manager.notifyCharacteristic(
            central,
            _tx!,
            value: Uint8List.sublistView(bytes, offset, end),
          );
        }
      } on Object {
        _centrals.remove(central);
      }
    }
  }

  @override
  Future<void> close() async {
    await _writeSub?.cancel();
    _writeSub = null;
    await _connSub?.cancel();
    _connSub = null;
    try {
      await _manager.stopAdvertising();
    } on Object {
      // Bluetooth мог уже выключиться.
    }
    try {
      await _manager.removeAllServices();
    } on Object {
      // Сервисов уже нет.
    }
    _centrals.clear();
    _service = null;
    _tx = null;
    _rx = null;
    _started = false;
    if (!_incoming.isClosed) await _incoming.close();
  }
}

/// Гость: ищет хостов игры, подключается, пишет куски и читает уведомления.
class BleGuestTransport implements Transport {
  final CentralManager _manager = CentralManager();
  final StreamController<Uint8List> _incoming =
      StreamController<Uint8List>.broadcast();
  final StreamController<BleGameHost> _found =
      StreamController<BleGameHost>.broadcast();
  StreamSubscription<void>? _discoverySub;
  StreamSubscription<void>? _notifySub;
  Peripheral? _peripheral;
  GATTCharacteristic? _txChar;
  GATTCharacteristic? _rxChar;
  int _maxWriteLength = 180;
  Future<void> _sendQueue = Future<void>.value();

  /// Найденные хосты игры (появляются во время сканирования).
  Stream<BleGameHost> get found => _found.stream;

  /// Начинает сканирование.
  Future<void> startScan() async {
    await _manager.authorize();
    await _discoverySub?.cancel();
    final serviceUuid = UUID.fromString(kGameServiceUuid);
    _discoverySub = _manager.discovered.listen((eventArgs) {
      final adv = eventArgs.advertisement;
      final byService = adv.serviceUUIDs.contains(serviceUuid);
      final name = adv.name ?? '';
      final byName = name.startsWith(kHostPrefix);
      if (!byService && !byName) return;
      _found.add(BleGameHost(eventArgs.peripheral, name, eventArgs.rssi));
    });
    await _manager.startDiscovery(serviceUUIDs: [serviceUuid]);
  }

  Future<void> stopScan() async {
    try {
      await _manager.stopDiscovery();
    } on Object {
      // Сканирование могло уже остановиться.
    }
    await _discoverySub?.cancel();
    _discoverySub = null;
  }

  /// Подключается к найденному хосту и готовит характеристики.
  Future<void> connect(BleGameHost game) async {
    await stopScan();
    final peripheral = game.peripheral;
    _peripheral = peripheral;
    await _manager.connect(peripheral);
    final services = await _manager.discoverGATT(peripheral);
    final txUuid = UUID.fromString(kTxCharUuid);
    final rxUuid = UUID.fromString(kRxCharUuid);
    for (final service in services) {
      for (final c in service.characteristics) {
        if (c.uuid == txUuid) _txChar = c;
        if (c.uuid == rxUuid) _rxChar = c;
      }
    }
    if (_txChar == null || _rxChar == null) {
      throw StateError('соперник не отвечает как хост игры');
    }
    _notifySub = _manager.characteristicNotified.listen((eventArgs) {
      if (eventArgs.characteristic.uuid != txUuid) return;
      _incoming.add(eventArgs.value);
    });
    await _manager.setCharacteristicNotifyState(
      peripheral,
      _txChar!,
      state: true,
    );
    // Больший MTU — меньше кусков (Android); на iOS согласуется само.
    try {
      await _manager.requestMTU(peripheral, mtu: 247);
    } on Object {
      // Не критично: работаем и с малым MTU.
    }
    try {
      _maxWriteLength = await _manager.getMaximumWriteLength(
        peripheral,
        type: GATTCharacteristicWriteType.withoutResponse,
      );
    } on Object {
      _maxWriteLength = 180;
    }
    if (_maxWriteLength <= 0) _maxWriteLength = 180;
  }

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> send(Uint8List bytes) {
    _sendQueue = _sendQueue.then((_) => _sendChunked(bytes));
    return _sendQueue;
  }

  Future<void> _sendChunked(Uint8List bytes) async {
    final peripheral = _peripheral;
    final rx = _rxChar;
    if (peripheral == null || rx == null) {
      throw StateError('нет подключения по Bluetooth');
    }
    for (var offset = 0; offset < bytes.length; offset += _maxWriteLength) {
      final end = offset + _maxWriteLength > bytes.length
          ? bytes.length
          : offset + _maxWriteLength;
      await _manager.writeCharacteristic(
        peripheral,
        rx,
        value: Uint8List.sublistView(bytes, offset, end),
        type: GATTCharacteristicWriteType.withoutResponse,
      );
    }
  }

  @override
  Future<void> close() async {
    await _notifySub?.cancel();
    _notifySub = null;
    // ВАЖНО: stopScan() вызывает stopDiscovery() на платформе. Без него
    // адаптер остаётся занят сканированием, и повторный startScan()
    // молча не работает.
    await stopScan();
    final peripheral = _peripheral;
    _peripheral = null;
    _txChar = null;
    _rxChar = null;
    if (peripheral != null) {
      try {
        await _manager.disconnect(peripheral);
      } on Object {
        // Уже отключён.
      }
    }
    if (!_incoming.isClosed) await _incoming.close();
    if (!_found.isClosed) await _found.close();
  }
}