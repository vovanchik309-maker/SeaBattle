/// Сеанс связи поверх транспорта: поток байт превращается в сообщения.
library;

import 'dart:async';

import '../core/protocol.dart';
import 'transport.dart';

/// Обёртка транспорта: собирает сообщения из байт и отправляет их обратно.
class GameConnection {
  GameConnection(this.transport) {
    _sub = transport.incoming.listen(
      (chunk) {
        try {
          for (final msg in _assembler.push(chunk)) {
            if (!_messages.isClosed) _messages.add(msg);
          }
        } on Object catch (e) {
          // Повреждённый поток байт — связь бесполезна.
          if (!_messages.isClosed) _messages.addError(e);
        }
      },
      onDone: () {
        if (!_messages.isClosed) _messages.close();
      },
      onError: (Object e) {
        if (!_messages.isClosed) _messages.addError(e);
      },
    );
  }

  final Transport transport;
  final MessageAssembler _assembler = MessageAssembler();
  final StreamController<Msg> _messages = StreamController<Msg>.broadcast();
  StreamSubscription<void>? _sub;

  /// Входящие сообщения соперника.
  Stream<Msg> get messages => _messages.stream;

  /// Отправить сообщение.
  void send(Msg msg) => transport.send(frameMessage(msg));

  Future<void> close() async {
    await _sub?.cancel();
    await transport.close();
    if (!_messages.isClosed) await _messages.close();
  }
}
