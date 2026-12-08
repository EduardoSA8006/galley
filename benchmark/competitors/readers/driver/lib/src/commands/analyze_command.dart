import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;

import '../config/campaign_config.dart';
import '../paths.dart';
import '../run/runner.dart';

/// Reanalisa os brutos de uma campanha (Task 17).
///
/// `analyze --campaign <c> [--reason "<texto>"] [--repetitions n]`: refaz o
/// `runs.csv` de todos os leitores. Sai com 2 quando limiares ou
/// `calibration.json` mudaram depois do congelamento sem `--reason`, e com 4
/// quando alguma célula fica abaixo das repetições.
final class AnalyzeCommand extends Command<int> {
  /// [root] é a pasta `readers/` (testes).
  AnalyzeCommand({this._root}) {
    argParser
      ..addOption(
        'campaign',
        help: 'Campanha (pasta em results/).',
        mandatory: true,
      )
      ..addOption(
        'reason',
        help:
            'Motivo de reanalisar com limiares ou calibração mudados depois '
            'do congelamento (vai para thresholdOverrides e para o relatório).',
      )
      ..addOption(
        'repetitions',
        help: 'Execuções válidas esperadas por célula (padrão: campaign.yaml).',
      )
      ..addOption(
        'max-attempts',
        help:
            'Tentativas por célula antes de "falhou" (padrão: '
            'thresholds.maxAttemptsPerCell).',
      );
  }

  final Directory? _root;

  @override
  String get name => 'analyze';

  @override
  String get description => 'Reanalisa os brutos de uma campanha.';

  @override
  Future<int> run() async {
    final args = argResults!;
    final readers = (_root ?? readersRoot()).path;
    final dir = p.join(readers, 'results', args['campaign'] as String);
    final reps = args['repetitions'] as String?;
    final out = await analyzeCampaign(
      campaignDir: dir,
      cfg: CampaignConfig.load(p.join(readers, 'campaign.yaml')),
      calibrationPath: calibrationPathFor(dir, readers),
      readersDir: readers,
      reason: args['reason'] as String?,
      repetitions: reps == null ? null : int.parse(reps),
      maxAttemptsPerCell: switch (args['max-attempts'] as String?) {
        final String m => int.parse(m),
        null => null,
      },
      say: stdout.writeln,
    );
    return out.exitCode;
  }
}
