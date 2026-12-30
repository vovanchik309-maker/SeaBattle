/// Управление музыкой и звуковыми эффектами игры.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SoundManager {
  final AudioPlayer _musicPlayer = AudioPlayer();
  final Map<String, AudioPlayer> _effectPlayers = {};

  double musicVolume = 0.7;
  double effectsVolume = 1.0;

  String? _currentMusic;
  bool _currentMusicLoops = true;
  bool _backgrounded = false;
  bool _pendingStart = false;

  Future<void>? _initialization;

  /// Музыка — главный звук, запрашивает аудиофокус.
  static final AudioContext _musicContext = AudioContext(
    android: AudioContextAndroid(
      audioFocus: AndroidAudioFocus.gain,
      contentType: AndroidContentType.music,
      usageType: AndroidUsageType.game,
      audioMode: AndroidAudioMode.normal,
    ),
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.playback,
      options: const {},
    ),
  );

  /// Эффекты — поверх музыки, фокус не трогают.
  /// На iOS `ambient` уже микшируется — `mixWithOthers` указывать нельзя.
  static final AudioContext _effectContext = AudioContext(
    android: AudioContextAndroid(
      audioFocus: AndroidAudioFocus.none,
      contentType: AndroidContentType.sonification,
      usageType: AndroidUsageType.game,
      audioMode: AndroidAudioMode.normal,
    ),
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.ambient,
      options: const {},
    ),
  );

  Future<void> initialize() {
    return _initialization ??= _initialize();
  }

  Future<void> _initialize() async {
    final prefs = await SharedPreferences.getInstance();

    musicVolume = prefs.getDouble('musicVolume') ?? 0.7;
    effectsVolume = prefs.getDouble('effectsVolume') ?? 1.0;

    await _musicPlayer.setReleaseMode(ReleaseMode.loop);
    await _musicPlayer.setVolume(musicVolume);
  }

  Future<void> setMusicVolume(double value) async {
    await initialize();

    musicVolume = value.clamp(0.0, 1.0).toDouble();
    await _musicPlayer.setVolume(musicVolume);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('musicVolume', musicVolume);
  }

  Future<void> setEffectsVolume(double value) async {
    await initialize();

    effectsVolume = value.clamp(0.0, 1.0).toDouble();

    // Уже созданным плеерам эффектов обновляем громкость.
    for (final p in _effectPlayers.values) {
      unawaited(p.setVolume(effectsVolume));
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('effectsVolume', effectsVolume);
  }

  Future<void> playMusic(
    String file, {
    bool loop = true,
  }) async {
    await initialize();

    if (_currentMusic == file && _currentMusicLoops == loop) {
      if (_musicPlayer.state == PlayerState.playing) return;

      if (_musicPlayer.state == PlayerState.paused) {
        if (_backgrounded) return;
        try {
          await _musicPlayer.resume();
        } catch (e) {
          debugPrint('resume music $file: $e');
        }
        return;
      }
    }

    _currentMusic = file;
    _currentMusicLoops = loop;
    _pendingStart = true;

    if (_backgrounded) return;

    await _startCurrentMusic();
  }

  Future<void> _startCurrentMusic() async {
    final file = _currentMusic;
    if (file == null) return;

    _pendingStart = false;

    await _musicPlayer.setReleaseMode(
      _currentMusicLoops ? ReleaseMode.loop : ReleaseMode.release,
    );

    try {
      await _musicPlayer.play(
        AssetSource('sounds/$file'),
        volume: musicVolume,
        ctx: _musicContext,
      );
    } catch (e) {
      debugPrint('play music $file: $e');
    }
  }

  Future<void> pauseForBackground() async {
    if (_backgrounded) return;
    _backgrounded = true;

    try {
      if (_musicPlayer.state == PlayerState.playing) {
        await _musicPlayer.pause();
      }
    } catch (e) {
      debugPrint('pauseForBackground: $e');
    }
  }

  Future<void> resumeForBackground() async {
    if (!_backgrounded) return;

    _backgrounded = false;
    if (_currentMusic == null) return;

    if (_pendingStart) {
      await _startCurrentMusic();
      return;
    }

    try {
      if (_musicPlayer.state == PlayerState.paused) {
        await _musicPlayer.resume();
      } else if (_musicPlayer.state == PlayerState.stopped ||
          _musicPlayer.state == PlayerState.completed) {
        await _startCurrentMusic();
      }
    } catch (e) {
      debugPrint('resumeForBackground: $e');
    }
  }

  /// Эффект без лишних ожиданий в критическом пути.
  /// Громкость ставится один раз при создании плеера,
  /// stop() не вызываем — play() сам заменяет источник.
  Future<void> playEffect(String file) async {
    await initialize();

    if (effectsVolume <= 0) return;

    final player = _effectPlayers.putIfAbsent(file, () {
      final p = AudioPlayer();
      unawaited(p.setVolume(effectsVolume));
      return p;
    });

    try {
      await player.play(
        AssetSource('sounds/$file'),
        ctx: _effectContext,
      );
    } catch (e) {
      debugPrint('Ошибка воспроизведения $file: $e');
    }
  }

  Future<void> stopMusic() async {
    await initialize();

    _currentMusic = null;
    _pendingStart = false;

    try {
      await _musicPlayer.stop();
    } catch (e) {
      debugPrint('stopMusic: $e');
    }
  }

  Future<void> dispose() async {
    await _musicPlayer.dispose();

    for (final player in _effectPlayers.values) {
      await player.dispose();
    }

    _effectPlayers.clear();
  }
}
