import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;

import '../config/campaign_config.dart';
import '../data/campaign_info.dart';
import '../data/run_record.dart';
import '../data/runs_csv.dart';
import '../paths.dart';
import '../report/report.dart';
import '../run/calibration_file.dart';
import '../run/run_detail.dart';
import '../run/runner.dart' show calibrationPathFor;
import 'command_failure.dart';

/// Gera o `report.md` e o `claims.json` de uma campanha (Task 15).
///
/// `report --campaign <c> [--day2 <dir>]`: lê `campaign.json`, `runs.csv` e
/// `runs/<run_id>.json` da campanha, os `builds/<host>.json` e o
/// `campaign.yaml`, e grava os dois arquivos na pasta da campanha. `--day2` é
/// a pasta (ou o nome em `results/`) da repetição de um segundo dia.
final class ReportCommand extends Command<int> {
  /// [root] é a pasta `readers/` (testes).
  ReportCommand({this._root}) {
    argParser
      ..addOption(
        'campaign',
        help: 'Campanha (pasta em results/).',
        mandatory: true,
      )
      ..addOption(
        'day2',
        help:
            'Pasta (ou nome em results/) da campanha do segundo dia, com '
            'campaign.json e runs.csv.',
      );
  }

  final Directory? _root;

  @override
  String get name => 'report';

  @override
  String get description => 'Gera o report.md e o claims.json.';

  @override
  Future<int> run() async {
    final args = argResults!;
    final readers = (_root ?? readersRoot()).path;
    final dir = p.join(readers, 'results', args['campaign'] as String);
    final infoFile = File(p.join(dir, 'campaign.json'));
    if (!infoFile.existsSync()) {
      throw CommandFailure('${infoFile.path} não existe.');
    }
    final info = CampaignInfo.load(infoFile.path);
    final cfg = CampaignConfig.load(p.join(readers, 'campaign.yaml'));
    final runs = readRuns(File(p.join(dir, 'runs.csv')));

    final details = <String, RunDetail>{};
    final runsDir = Directory(p.join(dir, 'runs'));
    if (runsDir.existsSync()) {
      final files =
          runsDir
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.json'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      for (final f in files) {
        final d = RunDetail.fromJson(
          (jsonDecode(f.readAsStringSync()) as Map).cast<String, Object?>(),
        );
        details[d.runId] = d;
      }
    }

    final builds = <String, Map<String, Object?>>{};
    final buildsDir = Directory(p.join(readers, 'builds'));
    if (buildsDir.existsSync()) {
      for (final f in buildsDir.listSync().whereType<File>()) {
        final base = p.basename(f.path);
        if (!base.endsWith('.json') || base == 'toolchain.json') continue;
        builds[p.basenameWithoutExtension(base)] =
            (jsonDecode(f.readAsStringSync()) as Map).cast<String, Object?>();
      }
    }

    final calPath = calibrationPathFor(dir, readers);
    final calibration = File(calPath).existsSync()
        ? CalibrationFile.load(calPath)
        : null;

    CampaignInfo? day2Info;
    List<RunRecord>? day2Runs;
    final day2 = args['day2'] as String?;
    if (day2 != null) {
      final d2 = Directory(day2).existsSync()
          ? day2
          : p.join(readers, 'results', day2);
      final f = File(p.join(d2, 'campaign.json'));
      if (!f.existsSync()) throw CommandFailure('${f.path} não existe.');
      day2Info = CampaignInfo.load(f.path);
      day2Runs = readRuns(File(p.join(d2, 'runs.csv')));
    }

    final out = buildReport(
      info: info,
      cfg: cfg,
      runs: runs,
      details: details,
      builds: builds,
      calibration: calibration,
      day2Info: day2Info,
      day2Runs: day2Runs,
    );
    File(p.join(dir, 'report.md')).writeAsStringSync(out.markdown);
    File(p.join(dir, 'claims.json'))
        .writeAsStringSync('${out.claimsJsonText}\n');
    stdout.writeln(
      'Gravado ${p.join(dir, 'report.md')} e claims.json '
      '(${out.claims.length} afirmações).',
    );
    return 0;
  }
}
