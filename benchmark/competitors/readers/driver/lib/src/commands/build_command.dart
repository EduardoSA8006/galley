import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;

import '../build/build_host.dart';
import '../config/campaign_config.dart';
import '../paths.dart';
import 'command_failure.dart';

/// `build --host <id>|--all [--out <dir>]`: compila o(s) host(s) em release e
/// grava `<dir>/<id>.json` (padrão `builds/`, o versionado).
final class BuildCommand extends Command<int> {
  BuildCommand({ProcessRunner? runner}) : _runner = runner ?? runProcess {
    argParser
      ..addOption(
        'host',
        help: 'Id do host (baseline ou um leitor de campaign.yaml).',
      )
      ..addFlag('all', negatable: false, help: 'Compila todos os hosts.')
      ..addOption(
        'out',
        help: 'Pasta de saída dos <id>.json (padrão: builds/).',
      );
  }

  final ProcessRunner _runner;

  @override
  String get name => 'build';

  @override
  String get description =>
      'Compila o(s) host(s) em release e registra o resultado em builds/.';

  @override
  Future<int> run() async {
    final results = argResults!;
    final host = results['host'] as String?;
    final all = results['all'] as bool;
    if ((host == null) == !all) {
      usageException('Informe exatamente um entre --host <id> e --all.');
    }
    final cfg = CampaignConfig.load(campaignYamlPath());
    final ids = all ? cfg.hosts.keys.toList() : [host!];
    for (final id in ids) {
      if (!cfg.hosts.containsKey(id)) {
        throw CommandFailure(
          'Host desconhecido: "$id" (${cfg.hosts.keys.join(', ')}).',
        );
      }
    }
    final out = results['out'] as String?;
    var failed = 0;
    for (final id in ids) {
      stdout.writeln('== build $id');
      final native = cfg.readers
          .where((r) => r.id == id)
          .map((r) => r.nativeDependencies)
          .firstOrNull;
      final r = await buildHost(
        id,
        run: _runner,
        outDir: out,
        targetPlatform: cfg.targetPlatform,
        nativeDependencies: native ?? const [],
      );
      if (r.ok) {
        stdout.writeln('   ok ${r.apk} (${r.durationS.toStringAsFixed(0)} s)');
        for (final MapEntry(:key, :value) in r.nativeDependencies.entries) {
          stdout.writeln(
            value == null
                ? '   AVISO: $key não resolvido pelo Gradle'
                : '   $key: $value',
          );
        }
      } else {
        failed++;
        stdout.writeln('   FALHOU: ${r.reason}');
      }
      stdout.writeln('   registro: ${p.join(out ?? buildsDir(), '$id.json')}');
    }
    // Falha de build é resultado registrado, não erro do comando.
    if (failed > 0) {
      stdout.writeln('$failed host(s) não compilaram (ver os .json).');
    }
    return 0;
  }
}
