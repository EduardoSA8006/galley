/// Temperatura do aparelho: cada execução começa no mesmo estado da outra.
library;

import 'package:galley_device_meter/src/core/adb.dart';
import 'package:galley_device_meter/src/core/clock.dart';
import 'package:galley_device_meter/src/shared/lock_state.dart';
import 'package:galley_device_meter/src/shared/rules.dart';
import 'package:galley_device_meter/src/shared/stats.dart';

/// Uma leitura. [cpuC] é nulo sem sensor de CPU (Android 7 a 9); [status] é o
/// alerta térmico do Android, de 0 a 6.
typedef ThermalReading = ({double? cpuC, double? batteryC, int? status});

/// Lê o `dumpsys thermalservice` e o `battery`.
Future<ThermalReading> readThermal(Adb adb) async => parseThermal(
  await adb.read('dumpsys thermalservice', check: false),
  await adb.read('dumpsys battery', check: false),
);

/// Interpreta as duas saídas. As temperaturas em cache não contam: podem ser
/// de muito antes.
ThermalReading parseThermal(String thermal, String battery) {
  const title = 'Current temperatures from HAL:';
  final from = thermal.indexOf(title);
  final cpus = <double>[];
  if (from >= 0) {
    for (final line in thermal.substring(from + title.length).split('\n')) {
      if (line.startsWith('Current')) break;
      // `mType=0` é a CPU.
      final m = RegExp(r'mValue=(-?[\d.]+), mType=0,').firstMatch(line);
      final v = double.tryParse(m?[1] ?? '');
      if (v != null && v > 0 && v < 130) cpus.add(v);
    }
  }
  int? field(String text, String pattern) =>
      int.tryParse(RegExp(pattern, multiLine: true).firstMatch(text)?[1] ?? '');
  final tenths = field(battery, r'^\s*temperature:\s*(-?\d+)');
  return (
    cpuC: cpus.isEmpty ? null : median(cpus),
    batteryC: tenths == null ? null : tenths / 10,
    status: field(thermal, r'^Thermal Status:\s*(\d+)'),
  );
}

/// O que fazer antes de um par.
enum Gate {
  /// Pode medir.
  open,

  /// A temperatura não voltou: aquecer de novo e abrir outro bloco.
  reheat,
}

/// Segura as execuções até a temperatura voltar ao que era no fim do
/// aquecimento. Também cumpre o repouso mínimo e espera a tela desbloquear.
final class ThermalControl {
  /// Cria o controle.
  ThermalControl(this._adb, this._clock, this.say);

  final Adb _adb;
  final Clock _clock;

  /// Fala com a pessoa.
  final void Function(String) say;
  final List<ThermalReading> _warmup = [];

  /// A leitura mais recente.
  ThermalReading last = (cpuC: null, batteryC: null, status: null);

  /// Se falta sensor de CPU: a comparação passa a ser pela bateria.
  bool get limited => _warmup.any((r) => r.cpuC == null);

  double? _of(ThermalReading r) => limited ? r.batteryC : r.cpuC;

  /// Começa um aquecimento novo.
  void restart() => _warmup.clear();

  /// O repouso de uma execução de aquecimento, sem portão.
  Future<void> beforeWarmup() async {
    await _clock.delay(minimumRest);
    await waitUnlocked(_adb, _clock, say);
    _warmup.add(last = await readThermal(_adb));
  }

  /// Espera a temperatura voltar à referência, a mediana do fim do
  /// aquecimento.
  Future<Gate> beforePair() async {
    final reference = [
      for (final r in _warmup.skip(_warmup.length - warmupReference)) ?_of(r),
    ];
    return await _hold(
          reference.isEmpty ? null : median(reference),
          pairGateC,
          pairGateWait,
        )
        ? Gate.open
        : Gate.reheat;
  }

  /// Espera a temperatura de [first], a execução anterior do par. `false`
  /// pede para refazer o par.
  Future<bool> beforeSecond(ThermalReading first) =>
      _hold(_of(first), secondGateC, secondGateWait);

  Future<bool> _hold(double? target, double within, Duration limit) async {
    await _clock.delay(minimumRest);
    var since = _clock.nowMs;
    var told = false;
    while (true) {
      // O tempo com a tela bloqueada não conta no prazo.
      since += await waitUnlocked(_adb, _clock, say);
      last = await readThermal(_adb);
      final now = _of(last);
      // Sem nenhum sensor, só resta o repouso.
      final near = target == null
          ? limited
          : now != null && (now - target).abs() <= within + 1e-9;
      if (near && (last.status ?? 0) < 2) return true;
      if (_clock.nowMs - since >= limit.inMilliseconds) return false;
      if (!told) say('Esperando a temperatura do celular voltar ao ponto.');
      told = true;
      await _clock.delay(const Duration(seconds: 2));
    }
  }
}
