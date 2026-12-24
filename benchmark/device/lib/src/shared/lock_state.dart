/// Tela bloqueada ou apagada: medir assim só gasta tentativa.
library;

import 'package:galley_device_meter/src/core/adb.dart';
import 'package:galley_device_meter/src/core/clock.dart';
import 'package:galley_device_meter/src/shared/rules.dart';

/// A pessoa não voltou a tempo, ou não dá para seguir. O que já foi medido
/// fica.
final class SessionStopped implements Exception {
  /// Cria a parada.
  const SessionStopped(this.code, this.message);

  /// Motivo curto, para o arquivo de resultado.
  final String code;

  /// Motivo e o que fazer, para a pessoa.
  final String message;

  @override
  String toString() => message;
}

/// Lê os `dumpsys` de `trust`, `window` e `power`, juntos em [out]. Com mais
/// de um usuário (a Pasta Segura fica sempre bloqueada), vale o atual. Sinal
/// que o aparelho não dá não bloqueia.
bool parseLocked(String out) {
  final users = RegExp(
    r'^.*\bdeviceLocked=([01])\b.*$',
    multiLine: true,
  ).allMatches(out).toList();
  final user =
      users.where((m) => m[0]!.contains('(current)')).firstOrNull ??
      users.firstOrNull;
  final awake = RegExp(r'\bmWakefulness=(\w+)').firstMatch(out)?[1];
  return user?[1] == '1' ||
      RegExp(r'\bisKeyguardShowing=true\b').hasMatch(out) ||
      (awake != null && awake != 'Awake');
}

/// Se a tela está bloqueada ou apagada agora.
Future<bool> readLocked(Adb adb) async => parseLocked(
  [
    for (final service in ['trust', 'window', 'power'])
      await adb.read('dumpsys $service', check: false),
  ].join('\n'),
);

/// Espera a tela ser desbloqueada, por até [returnDeadline], e devolve quanto
/// esperou, em ms.
Future<int> waitUnlocked(
  Adb adb,
  Clock clock,
  void Function(String) say,
) async {
  if (!await readLocked(adb)) return 0;
  final since = clock.nowMs;
  say(
    'A tela do celular está bloqueada. Desbloqueie e deixe a tela acesa; '
    'espero até ${returnDeadline.inMinutes} min.',
  );
  do {
    if (clock.nowMs - since >= returnDeadline.inMilliseconds) {
      throw const SessionStopped(
        'tela-bloqueada',
        'O celular ficou bloqueado tempo demais, e a medição parou.',
      );
    }
    await clock.delay(const Duration(seconds: 5));
  } while (await readLocked(adb));
  say('Celular desbloqueado; seguindo.');
  return clock.nowMs - since;
}
