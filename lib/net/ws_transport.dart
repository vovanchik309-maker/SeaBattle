/// Онлайн-транспорт: WebSocket к серверу-ретранслятору, комната по коду.
///
/// Сообщения партии идут бинарными кадрами (тот же префикс длины, что и в
/// TCP/BLE) — сервер пересылает их напарнику, не разбирая.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'transport.dart';

/// Онлайн-транспорт с комнатами по коду.
class OnlineTransport implements Transport {
  OnlineTransport(this.serverUrl);

  /// Адрес сервера, например ws://192.168.1.5:45680
  final String serverUrl;
  WebSocket? _ws;
  final StreamController<Uint8List> _incoming =
      StreamController<Uint8List>.broadcast();

  /// Код комнаты (заполняется после hostRoom).
  String roomCode = '';

  Completer<Map<String, dynamic>>? _ackWaiter;
  bool _paired = false;

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  /// Хост: подключается к серверу и создаёт комнату. Возвращает её код.
  Future<String> hostRoom() async {
    await _connect();
    _ackWaiter = Completer<Map<String, dynamic>>();
    _ws!.add(jsonEncode({'t': 'join', 'role': 'host'}));
    final ack = await _ackWaiter!.future.timeout(const Duration(seconds: 8));
    if (ack['t'] != 'room' || ack['code'] is! String) {
      throw StateError('сервер не создал комнату');
    }
    roomCode = ack['code'] as String;
    _paired = true;
    return roomCode;
  }

  /// Гость: подключается к серверу и входит в комнату по коду.
  Future<void> joinRoom(String code) async {
    await _connect();
    _ackWaiter = Completer<Map<String, dynamic>>();
    _ws!.add(jsonEncode({'t': 'join', 'role': 'guest', 'code': code}));
    final ack = await _ackWaiter!.future.timeout(const Duration(seconds: 8));
    if (ack['t'] == 'noRoom') {
      throw StateError('комната не найдена или занята');
    }
    if (ack['t'] != 'paired') {
      throw StateError('сервер не подтвердил вход');
    }
    roomCode = code.toUpperCase();
    _paired = true;
  }

  Future<void> _connect() async {
    if (_ws != null) return;
    final uri = Uri.parse(serverUrl);
    final wsUri = uri.scheme.startsWith('http')
        ? uri.replace(
            scheme: uri.scheme == 'https' ? 'wss' : 'ws',
          )
        : uri;
    _ws = await WebSocket.connect(
      wsUri.toString(),
    ).timeout(const Duration(seconds: 8));
    _ws!.listen(
      _onData,
      onDone: () {
        _paired = false;
        if (!_incoming.isClosed) _incoming.close();
      },
      onError: (Object e) {
        if (!_incoming.isClosed) _incoming.addError(e);
      },
      cancelOnError: true,
    );
  }

  void _onData(dynamic data) {
    if (!_paired) {
      // Ждём служебный ответ сервера на join.
      final waiter = _ackWaiter;
      if (waiter != null && !waiter.isCompleted && data is String) {
        try {
          waiter.complete(
            (jsonDecode(data) as Map).cast<String, dynamic>(),
          );
        } on Object {
          waiter.completeError(StateError('неверный ответ сервера'));
        }
      }
      return;
    }
    if (data is String) {
      // Служебное сообщение после спаривания (peerGone и т.п.).
      try {
        final msg = jsonDecode(data) as Map<String, dynamic>;
        if (msg['t'] == 'peerGone' && !_incoming.isClosed) {
          _incoming.close();
        }
      } on Object {
        // Игнорируем непонятные кадры сервера.
      }
      return;
    }
    if (data is List<int>) {
      _incoming.add(Uint8List.fromList(data));
    }
  }

  @override
  Future<void> send(Uint8List bytes) async {
    if (!_paired) throw StateError('нет пары на сервере');
    _ws?.add(bytes);
  }

  @override
  Future<void> close() async {
    _paired = false;
    await _ws?.close();
    _ws = null;
    if (!_incoming.isClosed) await _incoming.close();
  }
}
