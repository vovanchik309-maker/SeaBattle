/// Транспорт по Wi-Fi: TCP-сокет и автопоиск хоста по UDP.
///
/// Хост слушает TCP-порт и отвечает на UDP-запросы поиска, гость
/// подключается по адресу (или находит хоста широковещанием в своей сети).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'transport.dart';

/// Порт TCP для игры.
const int defaultTcpPort = 45678;

/// Хост: принимает одного соперника.
class TcpHostTransport implements Transport {
  TcpHostTransport({this.port = defaultTcpPort});

  final int port;
  ServerSocket? _server;
  Socket? _socket;
  String _clientAddress = '';
  final _incoming = StreamController<Uint8List>.broadcast();
  final Completer<void> _connected = Completer<void>();

  /// Адрес подключившегося соперника (заполняется после подключения).
  String get clientAddress => _clientAddress;

  bool get hasClient => _socket != null;

  /// Открывает порт и ждёт соперника.
  Future<void> start() async {
    if (_server != null) return;
    _server = await ServerSocket.bind(InternetAddress.anyIPv4, port);
    _server!.listen((client) {
      if (_socket != null) {
        // Соперник уже есть: остальных отклоняем.
        client.destroy();
        return;
      }
      _socket = client;
      _clientAddress = client.remoteAddress.address;
      client.listen(
        _incoming.add,
        onDone: () => _incoming.close(),
        onError: _incoming.addError,
      );
      if (!_connected.isCompleted) _connected.complete();
    });
  }

  /// Ждёт, пока соперник подключится.
  Future<void> waitForClient() => _connected.future;

  /// Локальные адреса машины — их показываем на экране хоста.
  static Future<List<String>> localAddresses() async {
    final list = <NetworkInterface>[];
    try {
      list.addAll(await NetworkInterface.list());
    } on SocketException {
      // Сеть недоступна — вернём пустой список.
    }
    return [
      for (final iface in list)
        for (final addr in iface.addresses)
          if (!addr.isLoopback && addr.type == InternetAddressType.IPv4)
            addr.address,
    ];
  }

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> send(Uint8List bytes) async {
    _socket?.add(bytes);
  }

  @override
  Future<void> close() async {
    _socket?.destroy();
    _socket = null;
    await _server?.close();
    _server = null;
    if (!_incoming.isClosed) await _incoming.close();
  }
}

/// Гость: подключается к хосту по адресу и порту.
class TcpGuestTransport implements Transport {
  TcpGuestTransport(this.host, {this.port = defaultTcpPort});

  final String host;
  final int port;
  Socket? _socket;
  final _incoming = StreamController<Uint8List>.broadcast();

  Future<void> connect() async {
    _socket = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 8),
    );
    _socket!.listen(
      _incoming.add,
      onDone: () => _incoming.close(),
      onError: _incoming.addError,
    );
  }

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> send(Uint8List bytes) async {
    _socket?.add(bytes);
  }

  @override
  Future<void> close() async {
    _socket?.destroy();
    _socket = null;
    if (!_incoming.isClosed) await _incoming.close();
  }
}

// --- Автопоиск хоста в локальной сети (UDP-широковещание) ---

const String _findQuery = 'SEABATTLE_FIND';
const String _herePrefix = 'SEABATTLE_HERE:';
const int udpDiscoveryPort = 45679;

/// Найденный хост игры.
class DiscoveredHost {
  final String address;
  final int port;
  DiscoveredHost(this.address, this.port);

  @override
  String toString() => '$address:$port';
}

/// На стороне хоста: слушает запросы поиска и отвечает своим TCP-портом.
Future<RawDatagramSocket> startUdpResponder(int tcpPort) async {
  final socket = await RawDatagramSocket.bind(
  InternetAddress.anyIPv4,
  udpDiscoveryPort,
  reuseAddress: true,
);
socket.broadcastEnabled = true;
  socket.listen((event) {
    if (event != RawSocketEvent.read) return;
    final datagram = socket.receive();
    if (datagram == null) return;
    final text = utf8.decode(datagram.data, allowMalformed: true);
    if (text == _findQuery) {
      socket.send(utf8.encode('$_herePrefix$tcpPort'), datagram.address,
          datagram.port);
    }
  });
  return socket;
}

/// На стороне гостя: рассылает запрос и собирает ответы [timeout].
Future<List<DiscoveredHost>> discoverHosts({
  Duration timeout = const Duration(seconds: 3),
}) async {
final socket = await RawDatagramSocket.bind(
  InternetAddress.anyIPv4,
  0,
);
socket.broadcastEnabled = true;
  socket.send(
    utf8.encode(_findQuery),
    InternetAddress('255.255.255.255'),
    udpDiscoveryPort,
  );
  final found = <String, DiscoveredHost>{};
  final completer = Completer<List<DiscoveredHost>>();
  final sub = socket.listen((event) {
    if (event != RawSocketEvent.read) return;
    final datagram = socket.receive();
    if (datagram == null) return;
    final text = utf8.decode(datagram.data, allowMalformed: true);
    if (!text.startsWith(_herePrefix)) return;
    final port = int.tryParse(text.substring(_herePrefix.length));
    if (port == null) return;
    found[datagram.address.address] =
        DiscoveredHost(datagram.address.address, port);
  });
  Timer(timeout, () async {
    await sub.cancel();
    socket.close();
    if (!completer.isCompleted) completer.complete(found.values.toList());
  });
  return completer.future;
}
