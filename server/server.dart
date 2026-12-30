// Сервер-ретранслятор для онлайн-партий «Морского боя».
//
// Запуск (локально или на любом VPS с Dart):
//   dart run server/server.dart --port 45680
//
// Протокол: клиент подключается по WebSocket и первым кадром шлёт JSON
//   {"t":"join","role":"host"}            — сервер создаёт комнату, отвечает {"t":"room","code":"ABC123"}
//   {"t":"join","role":"guest","code":"ABC123"} — сервер отвечает {"t":"paired"} или {"t":"noRoom"}
// Дальше сервер просто пересылает кадры между парой игроков
// (в кадрах — обычные сообщения партии, сервер игры не понимает).

import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:math';

final Map<String, List<WebSocket>> _rooms = <String, List<WebSocket>>{};
final Map<String, DateTime> _lastSeen = <String, DateTime>{};

const String _alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; // без O/0/1/I/L

String _newCode() {
  final rnd = Random();
  return List.generate(6, (_) => _alphabet[rnd.nextInt(_alphabet.length)]).join();
}

Future<void> main(List<String> args) async {
  var port = 45680;
  for (var i = 0; i + 1 < args.length; i++) {
    if (args[i] == '--port') {
      port = int.tryParse(args[i + 1]) ?? port;
    }
  }
  final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
  stdout.writeln('Морской бой: сервер-ретранслятор запущен на порту $port');

  // Подчистка брошенных комнат.
  Timer.periodic(const Duration(minutes: 10), (_) {
    final now = DateTime.now();
    for (final code in List.of(_rooms.keys)) {
      final seen = _lastSeen[code];
      if (seen != null && now.difference(seen) > const Duration(hours: 2)) {
        for (final ws in _rooms.remove(code) ?? const <WebSocket>[]) {
          ws.close();
        }
        _lastSeen.remove(code);
      }
    }
  });

  await for (final req in server) {
    try {
      if (WebSocketTransformer.isUpgradeRequest(req)) {
        final ws = await WebSocketTransformer.upgrade(req);
        _handleSocket(ws);
      } else {
        req.response.statusCode = 200;
        req.response.write('SeaBattle relay OK');
        await req.response.close();
      }
    } on Object catch (e) {
      stdout.writeln('Ошибка соединения: $e');
    }
  }
}

void _handleSocket(WebSocket ws) {
  String? room;
  int role = -1;

  void leave() {
    if (room == null) return;
    final pair = _rooms.remove(room);
    final other = pair?[role == 0 ? 1 : 0];
    try {
      other?.add(jsonEncode({'t': 'peerGone'}));
      other?.close();
    } on Object {
      // Напарник уже отвалился.
    }
    room = null;
  }

  ws.listen(
    (data) {
      if (room != null) {
        final pair = _rooms[room];
        if (pair == null) {
          ws.close();
          return;
        }
        _lastSeen[room!] = DateTime.now();
        final other = pair[role == 0 ? 1 : 0];
        if (other.readyState == WebSocket.open) {
          other.add(data);
        }
        return;
      }
      // Первый кадр: подключение к комнате.
      final Map<String, dynamic> msg;
      try {
        msg = jsonDecode(data as String) as Map<String, dynamic>;
      } on Object {
        ws.close();
        return;
      }
      if (msg['t'] != 'join') {
        ws.close();
        return;
      }
      final r = msg['role'] == 'host' ? 0 : 1;
      final code = (msg['code'] as String?)?.toUpperCase() ?? '';

      if (r == 1) {
        // Гость: комната должна существовать и ждать второго.
        final pair = _rooms[code];
        if (pair == null ||
            pair.length != 1 ||
            pair[0].readyState != WebSocket.open) {
          ws.add(jsonEncode({'t': 'noRoom'}));
          return;
        }
        pair.add(ws);
        room = code;
        role = 1;
        _lastSeen[code] = DateTime.now();
        pair[0].add(jsonEncode({'t': 'paired'}));
        ws.add(jsonEncode({'t': 'paired'}));
        stdout.writeln('Комната $code: игроки соединены');
      } else {
        // Хост: сервер выдаёт код комнаты.
        var c = code;
        if (c.isEmpty || _rooms.containsKey(c)) {
          do {
            c = _newCode();
          } while (_rooms.containsKey(c));
        }
        _rooms[c] = <WebSocket>[ws];
        _lastSeen[c] = DateTime.now();
        room = c;
        role = 0;
        ws.add(jsonEncode({'t': 'room', 'code': c}));
        stdout.writeln('Комната $code создана');
      }
    },
    onDone: leave,
    onError: (_) => leave(),
    cancelOnError: true,
  );
}
