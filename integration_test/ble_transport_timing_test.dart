import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:seabattle/net/ble_transport.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'BLE: три цикла сканирования и три цикла вещания с замерами',
    (tester) async {
      print('');
      print('==============================================');
      print(' BLE TIMING DIAGNOSTICS');
      print(' 3 guest cycles + 3 host cycles');
      print('==============================================');

      final results = <String, List<int>>{};

      Future<void> measure(
        String name,
        Future<void> Function() action,
      ) async {
        final stopwatch = Stopwatch()..start();

        print('');
        print('[TEST] $name BEGIN');

        final warnings = <Timer>[];

        for (final seconds in [1, 5, 10]) {
          warnings.add(
            Timer(Duration(seconds: seconds), () {
              print(
                '[TEST] WARNING: $name still running '
                'after ${stopwatch.elapsedMilliseconds} ms',
              );
            }),
          );
        }

        try {
          await action();

          stopwatch.stop();

          final elapsed = stopwatch.elapsedMilliseconds;

          print('[TEST] $name END: $elapsed ms');

          results.putIfAbsent(name, () => []).add(elapsed);
        } on Object catch (error) {
          stopwatch.stop();

          print(
            '[TEST] $name ERROR '
            'after ${stopwatch.elapsedMilliseconds} ms: $error',
          );

          rethrow;
        } finally {
          for (final timer in warnings) {
            timer.cancel();
          }
        }
      }

      // ------------------------------------------
      // Три цикла гостя: запуск и остановка поиска.
      // ------------------------------------------

      for (var cycle = 1; cycle <= 3; cycle++) {
        print('');
        print('========== GUEST CYCLE $cycle ==========');

        final guest = BleGuestTransport();

        try {
          await measure(
            'GUEST $cycle startScan',
            guest.startScan,
          );
        } finally {
          await measure(
            'GUEST $cycle close',
            guest.close,
          );
        }
      }

      // ------------------------------------------
      // Три цикла хоста: запуск и остановка вещания.
      // ------------------------------------------

      for (var cycle = 1; cycle <= 3; cycle++) {
        print('');
        print('========== HOST CYCLE $cycle ==========');

        final host = BleHostTransport();

        try {
          await measure(
            'HOST $cycle startAdvertising',
            () => host.start('Морской бой · BLE TEST'),
          );
        } finally {
          await measure(
            'HOST $cycle close',
            host.close,
          );
        }
      }

      // ------------------------------------------
      // Итоговая таблица.
      // ------------------------------------------

      print('');
      print('==============================================');
      print(' BLE TIMING SUMMARY');
      print('==============================================');

      for (final entry in results.entries) {
        final values = entry.value;

        final total = values.fold<int>(
          0,
          (sum, value) => sum + value,
        );

        final average = total / values.length;

        print(
          '${entry.key}: '
          '${values.join(' ms, ')} ms; '
          'average ${average.toStringAsFixed(1)} ms',
        );
      }

      print('==============================================');
      print(' BLE TIMING TEST FINISHED');
      print('==============================================');

      expect(results.length, 12);
    },
  );
}