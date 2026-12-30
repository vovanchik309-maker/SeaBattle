     ///protocol
	 /// Сообщения, которыми обмениваются игроки, и их кодирование в байты.
///
/// Движок партии детерминирован: по сети летят только входы
/// (расстановка, выстрелы, выбор корабля), поэтому оба приложения,
/// применив одни и те же входы, получают одинаковое состояние.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'models.dart';

/// Одно сообщение между игроками.
class Msg {
  final String type;
  final Map<String, dynamic> data;

  Msg(this.type, [this.data = const {}]);

  dynamic operator [](String key) => data[key];

  @override
  String toString() => 'Msg($type, $data)';
}

Msg msgHello(String name) => Msg('hello', {'name': name});
Msg msgConfig(int mineCount) => Msg('config', {'mineCount': mineCount});
Msg msgStart(int first) => Msg('start', {'first': first});
Msg msgShot(Cell cell) => Msg('shot', {'cell': cell.index});
Msg msgGiveShip(int shipId) => Msg('giveShip', {'ship': shipId});

Msg msgPlacement(List<Ship> ships, Set<Cell> mines) => Msg('placement', {
      'ships': [
        for (final s in ships) [for (final c in s.cells) c.index],
      ],
      'mines': [for (final m in mines) m.index],
    });

/// Корабли из сообщения: id назначается по порядку в списке.
List<Ship> parseShips(List<dynamic> raw) => [
      for (var i = 0; i < raw.length; i++)
        Ship(
          i,
          [for (final idx in raw[i] as List) Cell.fromIndex(idx as int)],
        ),
    ];

Set<Cell> parseMines(List<dynamic> raw) =>
    {for (final idx in raw) Cell.fromIndex(idx as int)};

/// Кодирование: 4 байта длины (big-endian) + UTF-8 JSON.
Uint8List frameMessage(Msg msg) {
  final payload = utf8.encode(jsonEncode({'t': msg.type, ...msg.data}));
  final out = BytesBuilder();
  final len = payload.length;
  out.addByte((len >> 24) & 0xFF);
  out.addByte((len >> 16) & 0xFF);
  out.addByte((len >> 8) & 0xFF);
  out.addByte(len & 0xFF);
  out.add(payload);
  return out.toBytes();
}

/// Сборка сообщений из потока байт: принимаем куски любого размера
/// (TCP дробит как хочет, BLE режет по MTU) и выдаём готовые сообщения.
class MessageAssembler {
  final List<int> _buf = [];

  List<Msg> push(List<int> chunk) {
    _buf.addAll(chunk);
    final msgs = <Msg>[];
    while (_buf.length >= 4) {
      final len = (_buf[0] << 24) | (_buf[1] << 16) | (_buf[2] << 8) | _buf[3];
      if (len < 0 || len > 1 << 20) {
        throw const FormatException('неверный размер сообщения');
      }
      if (_buf.length < 4 + len) break;
      final payload = _buf.sublist(4, 4 + len);
      _buf.removeRange(0, 4 + len);
      final obj = jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;
      final type = obj.remove('t') as String;
      msgs.add(Msg(type, obj));
    }
    return msgs;
  }
}
