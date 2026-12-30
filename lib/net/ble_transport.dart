/// Транспорт по Bluetooth LE.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';

import 'transport.dart';

/// Сервис и характеристики игры (собственные UUID).
const String kGameServiceUuid = '1f6a0b2d-4c8e-4f3a-9b7d-2e5c8a1d4f60';
const String kRxCharUuid = '1f6a0b2d-4c8e-4f3a-9b7d-2e5c8a1d4f61';
const String kTxCharUuid = '1f6a0b2d-4c8e-4f3a-9b7d-2e5c8a1d4f62';

/// Префикс имени вещающего хоста.
const String kHostPrefix = 'Морской бой';

/// Выполняет BLE-операцию с подробным замером времени.
///
/// Предупреждения не отменяют Future и не прерывают нативную операцию.
Future<T> _traceBleOperation<T>(
  String role,
  String operation,
  Future<T> Function() action,
) async {
  final stopwatch = Stopwatch()..start();

  print('[BLE][$role] $operation BEGIN');

  final warnings = <Timer>[];

  for (final seconds in [1, 5, 10]) {
    warnings.add(
      Timer(Duration(seconds: seconds), () {
        print(
          '[BLE][$role] $operation STILL RUNNING '
          'after ${stopwatch.elapsedMilliseconds} ms',
        );
      }),
    );
  }

  try {
    final result = await action();

    stopwatch.stop();

    print(
      '[BLE][$role] $operation END '
      '(${stopwatch.elapsedMilliseconds} ms)',
    );

    return result;
  } on Object catch (error) {
    stopwatch.stop();

    print(
      '[BLE][$role] $operation ERROR '
      '(${stopwatch.elapsedMilliseconds} ms): $error',
    );

    rethrow;
  } finally {
    for (final timer in warnings) {
      timer.cancel();
    }
  }
}

/// Найденный по Bluetooth хост игры.
class BleGameHost {
  final Peripheral peripheral;
  final String? name;
  final int rssi;

  BleGameHost(this.peripheral, this.name, this.rssi);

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
  Future<void>? _starting;
  Future<void>? _closing;

  bool _started = false;
  bool _closed = false;

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  /// Публикует сервис игры и начинает вещание под [name].
  Future<void> start(String name) {
    if (_closed) {
      return Future<void>.error(
        StateError('Bluetooth host уже закрыт'),
      );
    }

    if (_started) return Future<void>.value();

    final pending = _starting;
    if (pending != null) return pending;

    final operation = _startImpl(name);
    _starting = operation;

    return operation.whenComplete(() {
      if (identical(_starting, operation)) {
        _starting = null;
      }
    });
  }

  Future<void> _startImpl(String name) async {
    try {
      await _traceBleOperation(
        'HOST',
        'authorize',
        _manager.authorize,
      );

      if (_closed) return;

      final serviceUuid = UUID.fromString(kGameServiceUuid);
      final rxUuid = UUID.fromString(kRxCharUuid);
      final txUuid = UUID.fromString(kTxCharUuid);

      _rx = GATTCharacteristic.mutable(
        uuid: rxUuid,
        properties: [
          GATTCharacteristicProperty.write,
          GATTCharacteristicProperty.writeWithoutResponse,
        ],
        permissions: [GATTCharacteristicPermission.write],
        descriptors: [],
      );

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

      _writeSub =
          _manager.characteristicWriteRequested.listen((eventArgs) async {
        if (_closed || eventArgs.characteristic.uuid != rxUuid) return;

        final central = eventArgs.central;

        if (!_centrals.contains(central)) {
          _centrals.add(central);
        }

        if (!_incoming.isClosed) {
          _incoming.add(eventArgs.request.value);
        }

        try {
          await _manager.respondWriteRequest(eventArgs.request);
        } on Object {
          // Соединение, скорее всего, уже разорвано.
        }
      });

      _connSub = _manager.connectionStateChanged.listen((eventArgs) {
        if (_closed) return;

        if (eventArgs.state == ConnectionState.connected) {
          if (!_centrals.contains(eventArgs.central)) {
            _centrals.add(eventArgs.central);
          }
        } else {
          _centrals.remove(eventArgs.central);
        }
      });

      if (_closed) return;

      await _traceBleOperation(
        'HOST',
        'addService',
        () => _manager.addService(_service!),
      );

      if (_closed) return;

      await _traceBleOperation(
        'HOST',
        'startAdvertising',
        () => _manager.startAdvertising(
          Advertisement(
            name: name,
            serviceUUIDs: [serviceUuid],
          ),
        ),
      );

      if (!_closed) {
        _started = true;
      }
    } on Object {
      await _cleanup();
      rethrow;
    }
  }

  @override
  Future<void> send(Uint8List bytes) {
    if (_closed) {
      return Future<void>.error(
        StateError('Bluetooth host закрыт'),
      );
    }

    _sendQueue = _sendQueue.then((_) => _sendChunked(bytes));
    return _sendQueue;
  }

  Future<void> _sendChunked(Uint8List bytes) async {
    if (_closed) return;

    for (final central in List<Central>.of(_centrals)) {
      if (_closed) return;

      var maxLen = 0;

      try {
        maxLen = await _traceBleOperation(
          'HOST',
          'getMaximumNotifyLength',
          () => _manager.getMaximumNotifyLength(central),
        );
      } on Object {
        _centrals.remove(central);
        continue;
      }

      if (_closed) return;
      if (maxLen <= 0) maxLen = 180;

      try {
        for (var offset = 0; offset < bytes.length; offset += maxLen) {
          if (_closed) return;

          final end =
              offset + maxLen > bytes.length ? bytes.length : offset + maxLen;

          await _traceBleOperation(
            'HOST',
            'notifyCharacteristic',
            () => _manager.notifyCharacteristic(
              central,
              _tx!,
              value: Uint8List.sublistView(bytes, offset, end),
            ),
          );
        }
      } on Object {
        _centrals.remove(central);
      }
    }
  }

  Future<void> _cleanup() async {
    await _writeSub?.cancel();
    _writeSub = null;

    await _connSub?.cancel();
    _connSub = null;

    try {
      await _traceBleOperation(
        'HOST',
        'stopAdvertising',
        _manager.stopAdvertising,
      );
    } on Object {
      // Bluetooth мог уже выключиться.
    }

    try {
      await _traceBleOperation(
        'HOST',
        'removeAllServices',
        _manager.removeAllServices,
      );
    } on Object {
      // Сервисов уже нет.
    }

    _centrals.clear();
    _service = null;
    _tx = null;
    _rx = null;
    _started = false;
  }

  @override
  Future<void> close() {
    _closed = true;

    final existing = _closing;
    if (existing != null) return existing;

    final operation = _closeImpl();
    _closing = operation;

    return operation;
  }

  Future<void> _closeImpl() async {
    final pending = _starting;

    if (pending != null) {
      try {
        await pending;
      } on Object {
        // Запуск мог завершиться ошибкой.
      }
    }

    await _cleanup();

    try {
      await _sendQueue;
    } on Object {
      // Отправка могла завершиться ошибкой при отключении.
    }

    if (!_incoming.isClosed) {
      await _incoming.close();
    }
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
  Future<void>? _starting;
  Future<void>? _closing;

  bool _scanning = false;
  bool _closed = false;

  /// Найденные хосты игры.
  Stream<BleGameHost> get found => _found.stream;

  Future<void> _runOperation(Future<void> Function() action) {
    if (_closed) {
      return Future<void>.error(
        StateError('Bluetooth guest уже закрыт'),
      );
    }

    final previous = _starting;

    late final Future<void> operation;

    operation = () async {
      if (previous != null) {
        await previous;
      }

      if (_closed) {
        throw StateError('Bluetooth guest уже закрыт');
      }

      await action();
    }();

    _starting = operation;

    return operation.whenComplete(() {
      if (identical(_starting, operation)) {
        _starting = null;
      }
    });
  }

  /// Начинает сканирование.
  Future<void> startScan() {
    if (_closed) {
      return Future<void>.error(
        StateError('Bluetooth guest уже закрыт'),
      );
    }

    if (_scanning) return Future<void>.value();

    return _runOperation(_startScanImpl);
  }

  Future<void> _startScanImpl() async {
    await _traceBleOperation(
      'GUEST',
      'authorize',
      _manager.authorize,
    );

    if (_closed) return;

    await _discoverySub?.cancel();
    _discoverySub = null;

    final serviceUuid = UUID.fromString(kGameServiceUuid);

    _discoverySub = _manager.discovered.listen((eventArgs) {
      if (_closed) return;

      final adv = eventArgs.advertisement;
      final byService = adv.serviceUUIDs.contains(serviceUuid);
      final name = adv.name ?? '';
      final byName = name.startsWith(kHostPrefix);

      if (!byService && !byName) return;

      if (!_found.isClosed) {
        _found.add(
          BleGameHost(eventArgs.peripheral, name, eventArgs.rssi),
        );
      }
    });

    try {
      await _traceBleOperation(
        'GUEST',
        'startDiscovery',
        () => _manager.startDiscovery(
          serviceUUIDs: [serviceUuid],
        ),
      );

      if (_closed) {
        await _stopScanImpl();
        return;
      }

      _scanning = true;
    } on Object {
      await _discoverySub?.cancel();
      _discoverySub = null;
      _scanning = false;
      rethrow;
    }
  }

  Future<void> stopScan() async {
    await _stopScanImpl();
  }

  Future<void> _stopScanImpl() async {
    try {
      await _traceBleOperation(
        'GUEST',
        'stopDiscovery',
        _manager.stopDiscovery,
      );
    } on Object {
      // Сканирование могло уже остановиться.
    }

    await _discoverySub?.cancel();
    _discoverySub = null;
    _scanning = false;
  }

  /// Подключается к найденному хосту и готовит характеристики.
  Future<void> connect(BleGameHost game) {
    return _runOperation(() => _connectImpl(game));
  }

  Future<void> _connectImpl(BleGameHost game) async {
    await _stopScanImpl();

    if (_closed) return;

    final peripheral = game.peripheral;
    _peripheral = peripheral;

    try {
      await _traceBleOperation(
        'GUEST',
        'connect',
        () => _manager.connect(peripheral),
      );

      if (_closed) return;

      final services = await _traceBleOperation(
        'GUEST',
        'discoverGATT',
        () => _manager.discoverGATT(peripheral),
      );

      if (_closed) return;

      final txUuid = UUID.fromString(kTxCharUuid);
      final rxUuid = UUID.fromString(kRxCharUuid);

      _txChar = null;
      _rxChar = null;

      for (final service in services) {
        for (final characteristic in service.characteristics) {
          if (characteristic.uuid == txUuid) {
            _txChar = characteristic;
          }

          if (characteristic.uuid == rxUuid) {
            _rxChar = characteristic;
          }
        }
      }

      if (_txChar == null || _rxChar == null) {
        throw StateError('соперник не отвечает как хост игры');
      }

      _notifySub = _manager.characteristicNotified.listen((eventArgs) {
        if (_closed || eventArgs.characteristic.uuid != txUuid) return;

        if (!_incoming.isClosed) {
          _incoming.add(eventArgs.value);
        }
      });

      await _traceBleOperation(
        'GUEST',
        'setCharacteristicNotifyState(true)',
        () => _manager.setCharacteristicNotifyState(
          peripheral,
          _txChar!,
          state: true,
        ),
      );

      if (_closed) return;

      try {
        await _traceBleOperation(
          'GUEST',
          'requestMTU',
          () => _manager.requestMTU(peripheral, mtu: 247),
        );
      } on Object {
        // Не критично: работаем и с малым MTU.
      }

      if (_closed) return;

      try {
        _maxWriteLength = await _traceBleOperation(
          'GUEST',
          'getMaximumWriteLength',
          () => _manager.getMaximumWriteLength(
            peripheral,
            type: GATTCharacteristicWriteType.withoutResponse,
          ),
        );
      } on Object {
        _maxWriteLength = 180;
      }

      if (_maxWriteLength <= 0) {
        _maxWriteLength = 180;
      }
    } on Object {
      await _notifySub?.cancel();
      _notifySub = null;

      _txChar = null;
      _rxChar = null;
      _peripheral = null;

      try {
        await _traceBleOperation(
          'GUEST',
          'disconnect after connect error',
          () => _manager.disconnect(peripheral),
        );
      } on Object {
        // Соединение могло уже разорваться.
      }

      rethrow;
    }
  }

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> send(Uint8List bytes) {
    if (_closed) {
      return Future<void>.error(
        StateError('Bluetooth guest закрыт'),
      );
    }

    _sendQueue = _sendQueue.then((_) => _sendChunked(bytes));
    return _sendQueue;
  }

  Future<void> _sendChunked(Uint8List bytes) async {
    if (_closed) {
      throw StateError('Bluetooth guest закрыт');
    }

    final peripheral = _peripheral;
    final rx = _rxChar;

    if (peripheral == null || rx == null) {
      throw StateError('нет подключения по Bluetooth');
    }

    for (var offset = 0; offset < bytes.length; offset += _maxWriteLength) {
      if (_closed) {
        throw StateError('Bluetooth guest закрыт');
      }

      final end = offset + _maxWriteLength > bytes.length
          ? bytes.length
          : offset + _maxWriteLength;

      await _traceBleOperation(
        'GUEST',
        'writeCharacteristic',
        () => _manager.writeCharacteristic(
          peripheral,
          rx,
          value: Uint8List.sublistView(bytes, offset, end),
          type: GATTCharacteristicWriteType.withoutResponse,
        ),
      );
    }
  }

  @override
  Future<void> close() {
    _closed = true;

    final existing = _closing;
    if (existing != null) return existing;

    final operation = _closeImpl();
    _closing = operation;

    return operation;
  }

  Future<void> _closeImpl() async {
    final pending = _starting;

    if (pending != null) {
      try {
        await pending;
      } on Object {
        // Операция могла завершиться ошибкой или отменой.
      }
    }

    await _notifySub?.cancel();
    _notifySub = null;

    await _stopScanImpl();

    final peripheral = _peripheral;
    final txChar = _txChar;

    _peripheral = null;
    _txChar = null;
    _rxChar = null;

    if (peripheral != null) {
      if (txChar != null) {
        try {
          await _traceBleOperation(
            'GUEST',
            'setCharacteristicNotifyState(false)',
            () => _manager.setCharacteristicNotifyState(
              peripheral,
              txChar,
              state: false,
            ),
          );
        } on Object {
          // Характеристика могла уже отключиться.
        }
      }

      try {
        await _traceBleOperation(
          'GUEST',
          'disconnect',
          () => _manager.disconnect(peripheral),
        );
      } on Object {
        // Уже отключён.
      }
    }

    try {
      await _sendQueue;
    } on Object {
      // Отправка могла завершиться ошибкой при отключении.
    }

    if (!_incoming.isClosed) {
      await _incoming.close();
    }

    if (!_found.isClosed) {
      await _found.close();
    }
  }
}