import 'package:flutter_test/flutter_test.dart';
import 'package:seabattle/core/models.dart';
import 'package:seabattle/core/protocol.dart';

void main() {
  test('сообщение собирается из однобайтовых кусков', () {
    final ships = [Ship(0, [const Cell(0, 0), const Cell(0, 1)])];
    final bytes = frameMessage(msgPlacement(ships, {const Cell(5, 5)}));
    final assembler = MessageAssembler();
    final got = <Msg>[];
    for (final b in bytes) {
      got.addAll(assembler.push([b]));
    }
    expect(got, hasLength(1));
    expect(got.first.type, 'placement');
    final parsed = parseShips(got.first['ships'] as List);
    expect(parsed.single.cells, [const Cell(0, 0), const Cell(0, 1)]);
    expect(parseMines(got.first['mines'] as List), {const Cell(5, 5)});
  });

  test('два сообщения в одном куске и наоборот', () {
    final combined = [
      ...frameMessage(msgShot(const Cell(3, 4))),
      ...frameMessage(msgHello('Вася')),
    ];
    final assembler = MessageAssembler();
    final got = assembler.push(combined);
    expect(got.map((m) => m.type), ['shot', 'hello']);
    expect(got.first['cell'], 43); // y * 10 + x = 4 * 10 + 3
    expect(got[1]['name'], 'Вася');

    // Дробим ровно посередине между сообщениями.
final assembler2 = MessageAssembler();
final firstFrame = frameMessage(msgShot(const Cell(3, 4)));
final split = firstFrame.length;

final m1 = assembler2.push(combined.sublist(0, split));
expect(m1.map((m) => m.type), ['shot']);

final m2 = assembler2.push(combined.sublist(split));
expect(m2.map((m) => m.type), ['hello']);
  });
}
