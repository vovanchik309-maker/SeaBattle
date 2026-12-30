
/// Проверки SoundManager: аудиофокус, пауза в фоне, отложенный трек.
library;

import 'package:audioplayers/audioplayers.dart';
import 'package:audioplayers_platform_interface/audioplayers_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seabattle/audio/sound_manager.dart';

import 'fake_audio_platform.dart';

void main() {
  late FakeAudioPlatform platform;
  late SoundManager manager;

  setUp(() {
    installFakeAudio();
    platform =
        AudioplayersPlatformInterface.instance as FakeAudioPlatform;
    manager = SoundManager();
  });

  group('аудиофокус', () {
    test('музыка запрашивает фокус, эффекты — нет', () async {
      await manager.playMusic('battle.mp3');
      await manager.playEffect('hit.mp3');

      final musicId = platform.playerIdForSource('battle.mp3');
      final effectId = platform.playerIdForSource('hit.mp3');
      expect(musicId, isNotNull);
      expect(effectId, isNotNull);
      expect(effectId, isNot(musicId), reason: 'эффекты играют на своём плеере');

      final musicContext = platform.lastContextByPlayer[musicId!]!;
      final effectContext = platform.lastContextByPlayer[effectId!]!;
      expect(
        musicContext.android.audioFocus,
        AndroidAudioFocus.gain,
        reason: 'музыка — главный звук',
      );
      expect(
        effectContext.android.audioFocus,
        AndroidAudioFocus.none,
        reason: 'иначе эффект переводит музыку в паузу без возврата',
      );
    });

    test('у каждого файла эффекта — свой плеер', () async {
      await manager.playEffect('hit.mp3');
      await manager.playEffect('splash.mp3');

      final hitId = platform.playerIdForSource('hit.mp3');
      final splashId = platform.playerIdForSource('splash.mp3');
      expect(hitId, isNot(splashId));
    });

    test('при нулевой громкости эффекты не запускаются', () async {
      await manager.setEffectsVolume(0);
      await manager.playEffect('hit.mp3');

      expect(platform.playerIdForSource('hit.mp3'), isNull);
    });
  });

  group('музыка в фоне', () {
    test('уход в фон ставит паузу, возврат продолжает трек', () async {
      await manager.playMusic('battle.mp3');
      final id = platform.playerIdForSource('battle.mp3')!;
      expect(platform.callsFor(id, 'pause'), isEmpty);

      await manager.pauseForBackground();
      expect(platform.callsFor(id, 'pause'), hasLength(1));

      final resumesBefore = platform.callsFor(id, 'resume').length;

      await manager.resumeForBackground();

      expect(
        platform.callsFor(id, 'resume'),
        hasLength(resumesBefore + 1),
      );
      expect(platform.playerIdForSource('battle.mp3'), id);
    });

    test('трек, выбранный в фоне, запускается после возврата', () async {
      await manager.playMusic('battle.mp3');
      await manager.pauseForBackground();

      await manager.playMusic('victory.mp3', loop: false);
      expect(
        platform.playerIdForSource('victory.mp3'),
        isNull,
        reason: 'в фоне новый трек не стартует',
      );

      await manager.resumeForBackground();
      expect(platform.playerIdForSource('victory.mp3'), isNotNull);
    });

    test('тот же трек в фоне не перезапускается заново', () async {
      await manager.playMusic('battle.mp3');
      final id = platform.playerIdForSource('battle.mp3')!;
      final startsBefore = platform.callsFor(id, 'setSourceUrl').length;

      await manager.pauseForBackground();
      await manager.playMusic('battle.mp3');

      final resumesBefore = platform.callsFor(id, 'resume').length;

      await manager.resumeForBackground();

      expect(
        platform.callsFor(id, 'setSourceUrl').length,
        startsBefore,
        reason: 'трек продолжается, а не начинается сначала',
      );
      expect(
        platform.callsFor(id, 'resume'),
        hasLength(resumesBefore + 1),
      );
    });

    test('повторный уход в фон безопасен', () async {
      await manager.playMusic('menu.mp3');
      final id = platform.playerIdForSource('menu.mp3')!;

      await manager.pauseForBackground();
      await manager.pauseForBackground();
      expect(platform.callsFor(id, 'pause'), hasLength(1));
    });
  });
}
