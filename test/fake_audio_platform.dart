/// Фейковая аудио-платформа для тестов: вместо звука записывает вызовы.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers_platform_interface/audioplayers_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Directory? _fakeTempDir;

void installFakeAudio() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(const {});

  AudioplayersPlatformInterface.instance = FakeAudioPlatform();
  GlobalAudioplayersPlatformInterface.instance = FakeGlobalAudioPlatform();

  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (call) async {
      if (call.method == 'getTemporaryDirectory') {
        return (_fakeTempDir ??=
                Directory.systemTemp.createTempSync('seabattle_audio_test'))
            .path;
      }
      return null;
    },
  );
}

class FakeAudioCall {
  const FakeAudioCall(this.playerId, this.method, [this.args]);

  final String playerId;
  final String method;
  final Object? args;

  @override
  String toString() => '$method($playerId, $args)';
}

class FakeAudioPlatform extends AudioplayersPlatformInterface {
  final List<FakeAudioCall> calls = [];
  final Map<String, AudioContext> lastContextByPlayer = {};
  final Map<String, StreamController<AudioEvent>> _events = {};

  void reset() {
    calls.clear();
    lastContextByPlayer.clear();
  }

  StreamController<AudioEvent> _eventsFor(String playerId) =>
      _events.putIfAbsent(playerId, StreamController<AudioEvent>.broadcast);

  List<FakeAudioCall> callsFor(String playerId, [String? method]) => calls
      .where(
        (c) => c.playerId == playerId && (method == null || c.method == method),
      )
      .toList();

  String? playerIdForSource(String sourceTail) {
    for (final call in calls.reversed) {
      if (call.method == 'setSourceUrl' &&
          call.args is String &&
          (call.args as String).contains(sourceTail)) {
        return call.playerId;
      }
    }
    return null;
  }

  @override
  Future<void> create(String playerId) async =>
      calls.add(FakeAudioCall(playerId, 'create'));

  @override
  Future<void> dispose(String playerId) async =>
      calls.add(FakeAudioCall(playerId, 'dispose'));

  @override
  Future<void> pause(String playerId) async =>
      calls.add(FakeAudioCall(playerId, 'pause'));

  @override
  Future<void> stop(String playerId) async =>
      calls.add(FakeAudioCall(playerId, 'stop'));

  @override
  Future<void> resume(String playerId) async =>
      calls.add(FakeAudioCall(playerId, 'resume'));

  @override
  Future<void> release(String playerId) async =>
      calls.add(FakeAudioCall(playerId, 'release'));

  @override
  Future<void> seek(String playerId, Duration position) async =>
      calls.add(FakeAudioCall(playerId, 'seek', position));

  @override
  Future<void> setBalance(String playerId, double balance) async =>
      calls.add(FakeAudioCall(playerId, 'setBalance', balance));

  @override
  Future<void> setVolume(String playerId, double volume) async =>
      calls.add(FakeAudioCall(playerId, 'setVolume', volume));

  @override
  Future<void> setReleaseMode(String playerId, ReleaseMode releaseMode) async =>
      calls.add(FakeAudioCall(playerId, 'setReleaseMode', releaseMode.name));

  @override
  Future<void> setPlaybackRate(String playerId, double playbackRate) async =>
      calls.add(FakeAudioCall(playerId, 'setPlaybackRate', playbackRate));

  @override
  Future<void> setSourceUrl(
    String playerId,
    String url, {
    bool? isLocal,
    String? mimeType,
  }) async {
    calls.add(FakeAudioCall(playerId, 'setSourceUrl', url));
    _eventsFor(playerId).add(
      const AudioEvent(eventType: AudioEventType.prepared, isPrepared: true),
    );
  }

  @override
  Future<void> setSourceBytes(
    String playerId,
    Uint8List bytes, {
    String? mimeType,
  }) async {
    calls.add(FakeAudioCall(playerId, 'setSourceBytes'));
    _eventsFor(playerId).add(
      const AudioEvent(eventType: AudioEventType.prepared, isPrepared: true),
    );
  }

  @override
  Future<void> setAudioContext(
    String playerId,
    AudioContext audioContext,
  ) async {
    calls.add(FakeAudioCall(playerId, 'setAudioContext'));
    lastContextByPlayer[playerId] = audioContext;
  }

  @override
  Future<void> setPlayerMode(String playerId, PlayerMode playerMode) async =>
      calls.add(FakeAudioCall(playerId, 'setPlayerMode', playerMode.name));

  @override
  Future<int?> getDuration(String playerId) async => 1000;

  @override
  Future<int?> getCurrentPosition(String playerId) async => 0;

  @override
  Future<void> emitLog(String playerId, String message) async {}

  @override
  Future<void> emitError(String playerId, String code, String message) async {}

  @override
  Stream<AudioEvent> getEventStream(String playerId) =>
      _eventsFor(playerId).stream;
}

class FakeGlobalAudioPlatform extends GlobalAudioplayersPlatformInterface {
  @override
  Future<void> init() async {}

  @override
  Future<void> setGlobalAudioContext(AudioContext ctx) async {}

  @override
  Future<void> emitGlobalLog(String message) async {}

  @override
  Future<void> emitGlobalError(String code, String message) async {}

  @override
  Stream<GlobalAudioEvent> getGlobalEventStream() =>
      const Stream<GlobalAudioEvent>.empty();
}