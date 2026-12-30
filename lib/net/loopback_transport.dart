/// Замкнутые друг на друга транспорты: для игры с ботом и автотестов.
library;

import 'dart:async';
import 'dart:typed_data';

import 'transport.dart';

/// Пара транспортов, пересылающих байты друг другу без сети.
class PipeTransport implements Transport {
  final _incoming = StreamController<Uint8List>.broadcast();
  PipeTransport? _peer;
  bool _closed = false;

  /// Создаёт пару связанных транспортов: всё, что отправлено в один,
  /// приходит во второй (асинхронно, как в настоящей сети).
  static (PipeTransport, PipeTransport) paired() {
    final a = PipeTransport();
    final b = PipeTransport();
    a._peer = b;
    b._peer = a;
    return (a, b);
  }

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> send(Uint8List bytes) async {
    if (_closed) return;
    final peer = _peer;
    if (peer == null || peer._closed) return;
    scheduleMicrotask(() => peer._incoming.add(bytes));
  }

  @override
  Future<void> close() async {
    _closed = true;
    if (!_incoming.isClosed) await _incoming.close();
  }
}
