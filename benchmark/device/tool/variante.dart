/// Cria o app de teste de uma versão do Galley e o compila ou testa, sem
/// celular.
library;

import 'dart:io';

import 'package:args/args.dart';
import 'package:galley_device_meter/src/core/process_runner.dart';
import 'package:galley_device_meter/src/features/versoes/variant.dart';
import 'package:galley_device_meter/src/features/versoes/variant_builder.dart';

Future<void> main(List<String> args) async {
  final parser = ArgParser()
    ..addOption('galley', help: 'Versão do pub.dev (0.2.4) ou pasta local.')
    ..addOption(
      'slot',
      defaultsTo: 'a',
      allowed: variantSlots,
      help: 'Nome da variante.',
    )
    ..addOption('abi', defaultsTo: 'arm64-v8a', help: 'ABI do aparelho.')
    ..addFlag(
      'so-testar',
      negatable: false,
      help: 'Analisa e roda os testes do molde, sem compilar.',
    );
  try {
    final options = parser.parse(args);
    final version = options.option('galley');
    if (version == null) throw const FormatException('falta --galley');
    final source = GalleySource.parse(version);
    if (source case PublishedGalley(guaranteed: false)) {
      stderr.writeln('aviso: antes da 0.2.0 o medidor tenta, sem garantia');
    }
    final builder = VariantBuilder(
      runsDir: Directory('.runs'),
      run: runProcess,
    );
    final slot = options.option('slot')!;
    if (!options.flag('so-testar')) {
      final built = await builder.build(
        slot,
        source,
        abi: options.option('abi')!,
      );
      stdout.writeln('${built.apk.path}\nsha256 ${built.apkSha256}');
      return;
    }
    final app = await builder.generate(slot, source);
    await builder.run(
      'flutter',
      ['pub', 'get'],
      what: 'resolver as dependências',
      inDir: app,
    );
    await builder.run(
      'flutter',
      ['analyze', '--no-pub', '--fatal-infos'],
      what: 'analisar o molde',
      inDir: app,
    );
    final out = await builder.run(
      'flutter',
      ['test', '--no-pub', '-j', '2', '-r', 'expanded'],
      what: 'passar nos testes do molde',
      inDir: app,
    );
    stdout.writeln(out.trimRight());
  } on FormatException catch (e) {
    stderr.writeln('${e.message}\n\n${parser.usage}');
    exitCode = 64;
  } on VariantFailure catch (e) {
    stderr.writeln(e);
    final log = e.log;
    if (log != null) {
      final lines = log.readAsLinesSync();
      final from = lines.length > 60 ? lines.length - 60 : 0;
      stderr.writeln(lines.skip(from).join('\n'));
    }
    exitCode = 1;
  }
}
