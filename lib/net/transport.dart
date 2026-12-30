/// Общий интерфейс транспорта: байты туда-сюда.
///
/// Конкретные транспорты: TCP (Wi-Fi), BLE (Bluetooth), pipe (бот и тесты).
library;

import 'dart:async';
import 'dart:typed_data';

abstract class Transport {
  /// Входящие байты: куски любого размера, сборка сообщений — выше по стеку.
  Stream<Uint8List> get incoming;

  /// Отправить байты.
  Future<void> send(Uint8List bytes);

  /// Закрыть соединение.
  Future<void> close();
}
