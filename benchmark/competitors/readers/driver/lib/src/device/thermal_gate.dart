// Portão de temperatura (§9.2) e decisão de meio de execução (I11, F18f).

import '../config/campaign_config.dart' show ThermalSpec;
import '../data/campaign_info.dart' show RestBaseline, SessionInfo;
import 'device.dart';

/// Temperatura de repouso (a da primeira sessão USB é o portão da campanha).
typedef ThermalBaseline = RestBaseline;

/// Decisão do portão: aberto ou espera com motivo.
final class GateDecision {
  const GateDecision.open() : reason = null;
  const GateDecision.wait(String this.reason);

  /// `null` = aberto.
  final String? reason;

  bool get open => reason == null;

  @override
  String toString() => open ? 'open' : 'wait($reason)';
}

/// Aberto se CPU ≤ repouso + `cpuDeltaC`, bateria ≤ repouso + `battDeltaC`
/// e `Thermal Status: 0`.
GateDecision decide(ThermalReading now, ThermalBaseline base, ThermalSpec s) {
  if (now.thermalStatus > 0) {
    return GateDecision.wait('thermal-status-${now.thermalStatus}');
  }
  final cpuMax = base.cpuC + s.cpuDeltaC;
  if (now.cpuC > cpuMax) {
    return GateDecision.wait(
      'cpu ${now.cpuC.toStringAsFixed(1)} °C > ${cpuMax.toStringAsFixed(1)} °C',
    );
  }
  final battMax = base.battC + s.battDeltaC;
  if (now.battC > battMax) {
    return GateDecision.wait(
      'bateria ${now.battC.toStringAsFixed(1)} °C > '
      '${battMax.toStringAsFixed(1)} °C',
    );
  }
  return const GateDecision.open();
}

/// Consulta a cada `pollS` até abrir; desiste depois de `maxWaitS` (`false`
/// = sessão pausada). [onWait] recebe cada leitura fechada.
Future<bool> waitForGate(
  Device d,
  ThermalBaseline base,
  ThermalSpec s, {
  required Clock clock,
  void Function(ThermalReading, GateDecision)? onWait,
}) async {
  final t0 = clock.nowMs();
  while (true) {
    final r = await d.thermals();
    final g = decide(r, base, s);
    if (g.open) return true;
    onWait?.call(r, g);
    if (clock.nowMs() - t0 >= s.maxWaitS * 1000) return false;
    await clock.delay(Duration(seconds: s.pollS));
  }
}

/// Mediana das leituras de [duration] de tela ligada sem nada rodando, uma a
/// cada [interval] (10 min e 15 s na campanha).
Future<ThermalBaseline> measureBaseline(
  Device d, {
  required Clock clock,
  Duration duration = const Duration(minutes: 10),
  Duration interval = const Duration(seconds: 15),
}) async {
  final cpu = <double>[];
  final batt = <double>[];
  final t0 = clock.nowMs();
  while (true) {
    final r = await d.thermals();
    cpu.add(r.cpuC);
    batt.add(r.battC);
    if (clock.nowMs() - t0 >= duration.inMilliseconds) break;
    await clock.delay(interval);
  }
  return ThermalBaseline(cpuC: _median(cpu), battC: _median(batt));
}

double _median(List<double> xs) {
  final s = [...xs]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
}

/// Decisão sobre uma execução pela leitura do fim.
final class MidRunDecision {
  const MidRunDecision.valid() : invalidReason = null;
  const MidRunDecision.invalid(String this.invalidReason);

  /// `'temperatura'` ou `null` (válida).
  final String? invalidReason;

  bool get valid => invalidReason == null;

  @override
  String toString() => valid ? 'valid' : 'invalid($invalidReason)';
}

/// Inválida (`'temperatura'`) só com `Thermal Status` > 0 no fim ou com o teto
/// de frequência abaixo do teto **em repouso** da sessão (estrangulamento; a
/// Samsung pode manter `scaling_max_freq < cpuinfo_max_freq` sem carga, por
/// isso não se compara com o `cpuinfo`). Temperatura acima do portão no fim
/// não invalida: vai para os dados (descartar puniria as execuções longas dos
/// leitores pesados). [start] fica na assinatura para o registro.
MidRunDecision decideMidRun(
  ThermalReading start,
  ThermalReading end, {
  required int restScalingMaxFreqKhz,
}) {
  if (end.thermalStatus > 0) return const MidRunDecision.invalid('temperatura');
  if (end.scalingMaxFreqKhz < restScalingMaxFreqKhz) {
    return const MidRunDecision.invalid('temperatura');
  }
  return const MidRunDecision.valid();
}

/// Chave, em `SessionInfo.conditions`, do teto de frequência em repouso que o
/// `doctor` grava (menor `scaling_max_freq` entre as políticas).
const String restScalingMaxFreqKey = 'restScalingMaxFreqKhz';

/// Teto de frequência em repouso gravado pelo `doctor` na sessão [s].
int? restScalingMaxFreqKhz(SessionInfo s) =>
    s.conditions[restScalingMaxFreqKey] as int?;
