/// Дымовые проверки приложения.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:audioplayers_platform_interface/audioplayers_platform_interface.dart';
import 'package:seabattle/audio/sound_manager.dart';
import 'package:seabattle/coordinator.dart';
import 'package:seabattle/main.dart';

import 'fake_audio_platform.dart';

void main() {
  late FakeAudioPlatform platform;

  setUp(() {
    installFakeAudio();
    platform =
        AudioplayersPlatformInterface.instance as FakeAudioPlatform;
  });

  /// Ждёт, пока playMusic('menu.mp3') из конструктора GameCoordinator
  /// полностью завершится: resume вызван → state == playing.
  /// unawaited-вызов в конструкторе + реальный файловый I/O
  /// (AudioCache копирует mp3 во временную папку) не дают гарантии,
  /// что к моменту проверки play уже стартовал.
  Future<void> waitForMenuPlaying() async {
    for (var i = 0; i < 100; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final id = platform.playerIdForSource('menu.mp3');
      if (id != null && platform.callsFor(id, 'resume').isNotEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return;
      }
    }
  }

  testWidgets('SeaBattleApp builds', (WidgetTester tester) async {
    await tester.pumpWidget(const SeaBattleApp());
    await tester.pump();
    expect(find.byType(SeaBattleApp), findsOneWidget);
  });

  test('app starts with menu music', () async {
    final coordinator = GameCoordinator();
    addTearDown(coordinator.dispose);

    await waitForMenuPlaying();

    expect(platform.playerIdForSource('menu.mp3'), isNotNull);
  });

  test(
    'блокировка экрана ставит музыку на паузу, возврат продолжает',
    () async {
      final coordinator = GameCoordinator();
      addTearDown(coordinator.dispose);

      await waitForMenuPlaying();

      final menuPlayerId = platform.playerIdForSource('menu.mp3');
      expect(menuPlayerId, isNotNull);

      // audioplayers.play() сам вызывает resume() при старте — это
      // первый resume. Наш resumeForBackground() добавит ещё один.
      // Поэтому проверяем прирост, а не абсолютное значение.
      final resumesBefore =
          platform.callsFor(menuPlayerId!, 'resume').length;

      coordinator.didChangeAppLifecycleState(AppLifecycleState.inactive);
      coordinator.didChangeAppLifecycleState(AppLifecycleState.paused);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(platform.callsFor(menuPlayerId, 'pause'), hasLength(1));

      coordinator.didChangeAppLifecycleState(AppLifecycleState.hidden);
      coordinator.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(
        platform.callsFor(menuPlayerId, 'resume'),
        hasLength(resumesBefore + 1),
      );
    },
  );

  test('playMusic(victory, loop: false) запускает трек', () async {
    final sm = SoundManager();
    addTearDown(sm.dispose);

    await sm.initialize();
    await sm.playMusic('battle.mp3');
    await sm.playMusic('victory.mp3', loop: false);

    final id = platform.playerIdForSource('victory.mp3');
    expect(id, isNotNull);

    expect(
      platform.callsFor(id!, 'setReleaseMode').last.args,
      'release',
    );
  });

  test(
    'эффект выстрела не ставит боевую музыку на паузу',
    () async {
      final sm = SoundManager();
      addTearDown(sm.dispose);

      await sm.initialize();
      await sm.playMusic('battle.mp3');
      final battlePlayerId = platform.playerIdForSource('battle.mp3');
      expect(battlePlayerId, isNotNull);

      await sm.playEffect('torpedo.mp3');
      await sm.playEffect('hit.mp3');

      expect(
        platform.callsFor(battlePlayerId!, 'pause'),
        isEmpty,
        reason: 'эффект выстрела не должен ставить музыку на паузу',
      );
    },
  );
}