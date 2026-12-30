/// Точка подключения сетевых транспортов.
///
/// На мобильных и десктопе (dart:io доступен) — реальные реализации:
/// TCP/Wi-Fi, BLE и онлайн-WebSocket. В браузере dart:io нет — там
/// подключаются заглушки из net_stub.dart (игра с ботом работает,
/// сетевые режимы недоступны).
library;

export 'ble_transport.dart'
    if (dart.library.js_interop) 'net_stub.dart';
export 'tcp_transport.dart'
    if (dart.library.js_interop) 'net_stub.dart';
export 'ws_transport.dart'
    if (dart.library.js_interop) 'net_stub.dart';
