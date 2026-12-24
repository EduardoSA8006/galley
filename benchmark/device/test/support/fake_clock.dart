import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:galley_device_meter/src/core/clock.dart';

/// O tempo de um [FakeAsync].
final class FakeClock implements Clock {
  FakeClock(this._async);
  final FakeAsync _async;

  @override
  int get nowMs => _async.elapsed.inMilliseconds;

  @override
  Future<void> delay(Duration d) => Future.delayed(d);
}

/// Roda [body] em tempo falso até ele terminar e devolve o resultado; o erro
/// dele sai como está. Mais de 12 h falsas é travamento.
T inFakeTime<T>(Future<T> Function(FakeClock clock) body) {
  late T value;
  Object? error;
  StackTrace? stack;
  var done = false;
  FakeAsync().run((async) {
    body(FakeClock(async)).then(
      (v) {
        value = v;
        done = true;
      },
      onError: (Object e, StackTrace s) {
        error = e;
        stack = s;
        done = true;
      },
    );
    async.flushMicrotasks();
    while (!done && async.elapsed < const Duration(hours: 12)) {
      async.elapse(const Duration(milliseconds: 500));
    }
  });
  if (error != null) Error.throwWithStackTrace(error!, stack!);
  if (!done) throw StateError('não terminou em 12 h de tempo falso');
  return value;
}
