/// Заглушки сетевых транспортов для браузерной сборки.
///
/// В браузере dart:io и плагин bluetooth_low_energy недоступны; игра
/// с компьютером работает, сетевые режимы сообщают, что нельзя.
library;

import 'dart:async';
import 'dart:typed_data';

import 'transport.dart';

const int defaultTcpPort = 45678;
const String kHostPrefix = 'Морской бой';

class DiscoveredHost {
  final String address;
  final int port;
  DiscoveredHost(this.address, this.port);

  @override
  String toString() => '$address:$port';
}

class TcpHostTransport implements Transport {
  TcpHostTransport({int port = defaultTcpPort});
  Future<void> start() => _unsupported();
  Future<void> waitForClient() => _unsupported();
  static Future<List<String>> localAddresses() async => const <String>[];

  @override
  Stream<Uint8List> get incoming => _unsupportedStream();
  @override
  Future<void> send(Uint8List bytes) => _unsupported();
  @override
  Future<void> close() async {}
}

class TcpGuestTransport implements Transport {
  TcpGuestTransport(String host, {int port = defaultTcpPort});
  Future<void> connect() => _unsupported();

  @override
  Stream<Uint8List> get incoming => _unsupportedStream();
  @override
  Future<void> send(Uint8List bytes) => _unsupported();
  @override
  Future<void> close() async {}
}

Future<List<DiscoveredHost>> discoverHosts({
  Duration timeout = const Duration(seconds: 3),
}) =>
    _unsupportedList();

class BleGameHost {
  final Object peripheral;
  final String? name;
  final int rssi;
  BleGameHost(this.peripheral, this.name, this.rssi);
  String get displayName => name ?? '';
}

class BleHostTransport implements Transport {
  Future<void> start(String name) => _unsupported();
  @override
  Stream<Uint8List> get incoming => _unsupportedStream();
  @override
  Future<void> send(Uint8List bytes) => _unsupported();
  @override
  Future<void> close() async {}
}

class BleGuestTransport implements Transport {
  Stream<BleGameHost> get found => _unsupportedHosts();
  Future<void> startScan() => _unsupported();
  Future<void> stopScan() async {}
  Future<void> connect(BleGameHost game) => _unsupported();

  @override
  Stream<Uint8List> get incoming => _unsupportedStream();
  @override
  Future<void> send(Uint8List bytes) => _unsupported();
  @override
  Future<void> close() async {}
}

class OnlineTransport implements Transport {
  OnlineTransport(String serverUrl);
  String roomCode = '';
  Future<String> hostRoom() => _unsupportedStr();
  Future<void> joinRoom(String code) => _unsupported();

  @override
  Stream<Uint8List> get incoming => _unsupportedStream();
  @override
  Future<void> send(Uint8List bytes) => _unsupported();
  @override
  Future<void> close() async {}
}

Never _unsupported() => throw UnsupportedError(
      'Сетевые режимы недоступны в браузерной версии. '
      'Играйте с компьютером или соберите приложение под Android/iOS.',
    );

Future<List<DiscoveredHost>> _unsupportedList() async => _unsupported();
Future<String> _unsupportedStr() async => _unsupported();
Stream<BleGameHost> _unsupportedHosts() =>
    throw UnsupportedError('Bluetooth недоступен в браузерной версии');
Stream<Uint8List> _unsupportedStream() =>
    throw UnsupportedError('Сеть недоступна в браузерной версии');
