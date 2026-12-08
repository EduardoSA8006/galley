import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;

import '../config/campaign_config.dart';
import '../data/campaign_info.dart';
import '../device/device.dart';
import '../paths.dart';
import '../run/runner.dart';
import '../run/scenarios.dart';
import 'device_options.dart';

/// Executa um cenário de medição (Task 17).
///
/// `run --campaign <c> --scenario <cenário> [--resume] [--readers x,y]`
/// `[--books x,y] [--repetitions n]`, com o cenário em `a`, `b`, `c`, `d`,
/// `e-video`, `e-perfetto` ou `f`. Sai com 3 quando a
/// sessão pausa (portão de temperatura ou bateria) e com 1 numa recusa.
final class RunCommand extends Command<int> {
  /// [root] é a pasta `readers/`; [device] substitui o aparelho (testes).
  RunCommand({this._root, this._device, Clock? clock})
    : _clock = clock ?? const SystemClock() {
    argParser
      ..addOption(
        'campaign',
        help: 'Campanha (pasta em results/).',
        mandatory: true,
      )
      ..addOption(
        'scenario',
        help: 'Cenário (§10.9).',
        allowed: [for (final s in Scenario.values) s.cliName],
        mandatory: true,
      )
      ..addFlag(
        'resume',
        negatable: false,
        help: 'Continua da última rodada do cenário no runs.csv.',
      )
      ..addOption(
        'readers',
        help: 'Só estes hosts (separados por vírgula; inclui "baseline").',
      )
      ..addOption('books', help: 'Só estes livros (separados por vírgula).')
      ..addOption(
        'repetitions',
        help: 'Execuções válidas por célula (padrão: campaign.yaml).',
      )
      ..addOption(
        'max-attempts',
        help:
            'Tentativas por célula antes de "falhou" (padrão: '
            'thresholds.maxAttemptsPerCell do campaign.yaml).',
      );
    addSerialOption(argParser);
  }

  final Directory? _root;
  final Device Function()? _device;
  final Clock _clock;

  @override
  String get name => 'run';

  @override
  String get description => 'Executa um cenário de medição.';

  @override
  Future<int> run() async {
    final args = argResults!;
    final readers = (_root ?? readersRoot()).path;
    final campaign = args['campaign'] as String;
    final dir = p.join(readers, 'results', campaign);
    final scenario = Scenario.parse(args['scenario'] as String);
    Set<String>? list(String k) => (args[k] as String?)
        ?.split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet();
    final reps = args['repetitions'] as String?;
    final infoPath = p.join(dir, 'campaign.json');
    final sensor = File(infoPath).existsSync()
        ? CampaignInfo.load(infoPath).device['cpuThermalSensor'] as String?
        : null;
    final d =
        _device?.call() ??
        await adbDeviceFor(
          args['serial'] as String?,
          clock: _clock,
          readersDir: readers,
          cpuSensor: sensor,
        );
    try {
      await runCampaign(
        d,
        CampaignConfig.load(p.join(readers, 'campaign.yaml')),
        scenario: scenario,
        campaign: campaign,
        resume: args['resume'] as bool,
        readers: list('readers'),
        books: list('books'),
        repetitions: reps == null ? null : int.parse(reps),
        maxAttemptsPerCell: switch (args['max-attempts'] as String?) {
          final String m => int.parse(m),
          null => null,
        },
        readersDir: readers,
        campaignDir: dir,
        clock: _clock,
        say: stdout.writeln,
      );
    } on SessionPaused catch (e) {
      stderr.writeln('$e');
      return e.exitCode;
    } on StateError catch (e) {
      stderr.writeln(e.message);
      return 1;
    }
    return 0;
  }
}
