import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:seabattle/net/tcp_transport.dart';

import 'helpers.dart';

/// Требование плана: 20 игровых сессий — 10 пар «создатель + гость»,
/// одновременно играющих полные партии по настоящим TCP-сокетам.
void main() {
  test(
    '10 пар по TCP: партии доигрываются, победители совпадают',
    timeout: const Timeout(Duration(minutes: 3)),
    () async {
      final rng = Random(2026);
      final games = <Future<({int winnerA, int winnerB})>>[];
      for (var i = 0; i < 10; i++) {
        games.add(_playOverTcp(45700 + i, rng));
      }
      final results = await Future.wait(games);
      for (final r in results) {
        expect(r.winnerA, anyOf(0, 1));
        expect(r.winnerA, r.winnerB);
      }
    },
  );
}

Future<({int winnerA, int winnerB})> _playOverTcp(int port, Random rng) async {
  final host = TcpHostTransport(port: port);
  await host.start();
  final guest = TcpGuestTransport('127.0.0.1', port: port);
  final connecting = guest.connect();
  await host.waitForClient();
  await connecting;

  try {
    return await playFullGame(host, guest, rng);
  } finally {
    await host.close();
    await guest.close();
  }
}
