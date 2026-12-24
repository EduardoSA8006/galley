/// Cria o app de teste de uma variante: `flutter create` com o molde de
/// `hosts/galley` por cima.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:galley_device_meter/src/core/process_runner.dart';
import 'package:galley_device_meter/src/features/versoes/variant.dart';
import 'package:galley_device_meter/src/shared/books.dart';
import 'package:galley_device_meter/src/shared/rules.dart';
import 'package:path/path.dart' as p;

/// Falha ao criar ou compilar uma variante.
final class VariantFailure implements Exception {
  /// Cria a falha.
  const VariantFailure(this.message, {this.log});

  /// O que houve, para a pessoa.
  final String message;

  /// Saída completa do comando que falhou.
  final File? log;

  @override
  String toString() =>
      log == null ? message : '$message\nLog completo: ${log!.path}';
}

/// Cria os apps de teste em `runsDir/variantes`.
final class VariantBuilder {
  /// Cria o gerador. [fetch] traz um livro; [template] é a pasta do molde.
  VariantBuilder({
    required Directory runsDir,
    required this._run,
    Future<File> Function(MeterBook book)? fetch,
    Directory? template,
  }) : _runs = Directory(p.absolute(runsDir.path)),
       _template = template ?? _defaultTemplate(),
       _fetch =
           fetch ??
           ((b) => fetchBook(
             b,
             cache: Directory(p.join(runsDir.path, 'livros')),
             corpusCache: Directory(
               p.join(_packageRoot().path, '..', '..', '.corpus-cache'),
             ),
           ));

  final Directory _runs;
  final ProcessRunner _run;
  final Future<File> Function(MeterBook book) _fetch;
  final Directory _template;

  /// Cria o app de [slot] com o Galley de [s], sem compilar, e devolve a
  /// pasta dele. Recomeça do zero a cada chamada.
  Future<Directory> generate(String slot, GalleySource s) async {
    if (!variantSlots.contains(slot)) {
      throw ArgumentError.value(slot, 'slot', 'esperado a, b ou c');
    }
    final app = await _cleared('variantes', slot);
    await run('flutter', [
      'create',
      // Sem o contador de exemplo nem o teste dele, que usa `MyApp`.
      '--empty',
      '--no-pub',
      '--platforms=android',
      '--org',
      appOrg,
      '--project-name',
      slot,
      app.path,
    ], what: 'criar o app de teste');

    // O molde manda nestas pastas: nada do modelo do Flutter fica nelas.
    for (final dir in ['lib', 'test']) {
      final d = Directory(p.join(app.path, dir));
      if (d.existsSync()) await d.delete(recursive: true);
    }
    final files = {
      ...templateFiles(slot),
      'pubspec.yaml': utf8.encode(_pubspec(slot, s)),
    };
    for (final MapEntry(key: path, value: bytes) in files.entries) {
      final f = File(p.joinAll([app.path, ...p.posix.split(path)]));
      await f.parent.create(recursive: true);
      await f.writeAsBytes(bytes);
    }
    for (final b in meterBooks) {
      final asset = File(p.join(app.path, 'assets', 'books', '${b.id}.epub'));
      await asset.parent.create(recursive: true);
      await (await _fetch(b)).copy(asset.path);
    }
    return app;
  }

  /// A pasta de [slot] em [kind], apagada. Recusa um link no caminho: apagar
  /// por ele sairia da pasta de trabalho.
  Future<Directory> _cleared(String kind, String slot) async {
    final parent = Directory(p.join(_runs.path, kind));
    for (final path in [_runs.path, parent.path]) {
      if (FileSystemEntity.isLinkSync(path)) {
        throw VariantFailure('não apago nada por dentro de um link: $path');
      }
    }
    await parent.create(recursive: true);
    final dir = Directory(p.join(parent.path, slot));
    if (FileSystemEntity.isLinkSync(dir.path)) {
      await Link(dir.path).delete();
    } else if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
    return dir;
  }

  /// Compila o app de [slot] em release para a [abi]. Com a mesma origem,
  /// molde, Flutter e ABI, devolve o que já existe; pasta local com mudança
  /// não commitada compila sempre.
  Future<BuiltVariant> build(
    String slot,
    GalleySource s, {
    required String abi,
  }) async {
    final platform = targetPlatformOf(abi);
    final dirty = s is LocalGalley && s.dirty;
    final flutter = await run('flutter', [
      '--version',
      '--machine',
    ], what: 'ler a versão do Flutter');
    final key =
        '${sha256.convert(utf8.encode(jsonEncode([_pubspec(slot, s), s.id, dirty, templateSha256(), flutter, abi])))}';
    final out = Directory(p.join(_runs.path, 'apks', slot));
    final apk = File(p.join(out.path, 'app.apk'));
    final record = File(p.join(out.path, 'variante.json'));

    var saved = _readRecord(record);
    if (dirty ||
        saved?['key'] != key ||
        !apk.existsSync() ||
        saved?['apkSha256'] != await _sha256Of(apk)) {
      final app = await generate(slot, s);
      await run(
        'flutter',
        ['build', 'apk', '--release', '--target-platform', platform],
        what: 'compilar o app de teste',
        inDir: app,
      );
      await (await _cleared('apks', slot)).create();
      await File(
        p.join(app.path, 'build/app/outputs/flutter-apk/app-release.apk'),
      ).copy(apk.path);
      saved = {
        'key': key,
        'apkSha256': await _sha256Of(apk),
        'dependencies': lockedVersions(
          await File(p.join(app.path, 'pubspec.lock')).readAsString(),
        ),
      };
      await record.writeAsString(jsonEncode(saved));
    }
    return BuiltVariant(
      slot: slot,
      source: s,
      apk: apk,
      apkSha256: saved!['apkSha256']! as String,
      dependencies: (saved['dependencies']! as Map<String, Object?>).cast(),
      flutterVersion:
          (jsonDecode(flutter) as Map<String, Object?>)['frameworkVersion']!
              as String,
    );
  }

  /// Os arquivos do molde para [slot], pelo caminho no app. Só a linha
  /// `package` do Kotlin muda de um slot para outro.
  Map<String, List<int>> templateFiles(String slot) {
    final out = <String, List<int>>{};
    for (final dir in ['lib', 'test']) {
      final root = Directory(p.join(_template.path, dir));
      for (final f in root.listSync(recursive: true).whereType<File>()) {
        final path = p.split(p.relative(f.path, from: _template.path));
        out[p.posix.joinAll(path)] = f.readAsBytesSync();
      }
    }
    out['lib/config.g.dart'] = utf8.encode(hostConfig());
    out['analysis_options.yaml'] = utf8.encode(_analysisOptions);
    final kotlin = File(
      p.join(_template.path, 'android', 'MainActivity.kt.tmpl'),
    ).readAsStringSync();
    final package = packageOf(slot);
    out['android/app/src/main/kotlin/${package.replaceAll('.', '/')}/'
        'MainActivity.kt'] = utf8.encode(
      kotlin.replaceFirst('__PACKAGE__', package),
    );
    return out;
  }

  /// `sha256` do molde, o mesmo em todos os slots.
  String templateSha256() {
    final files = templateFiles('a').entries.toList()
      ..sort((x, y) => x.key.compareTo(y.key));
    return sha256
        .convert(
          utf8.encode(
            jsonEncode([
              for (final f in files) [f.key, '${sha256.convert(f.value)}'],
            ]),
          ),
        )
        .toString();
  }

  /// Roda [exe] e devolve a saída; falha vira [VariantFailure], com a saída
  /// guardada em arquivo.
  Future<String> run(
    String exe,
    List<String> args, {
    required String what,
    Directory? inDir,
  }) async {
    final ProcessResult r;
    try {
      r = await _run(exe, args, workingDirectory: inDir?.path);
    } on ProcessException catch (e) {
      throw VariantFailure(
        'não deu para $what: o comando `$exe` não abriu (${e.message}). '
        'Confira se ele está instalado e no PATH.',
      );
    }
    if (r.exitCode != 0) {
      final log = File(p.join(_runs.path, 'falha.log'));
      await log.parent.create(recursive: true);
      await log.writeAsString(
        '\$ $exe ${args.join(' ')}\n${r.stdout}\n${r.stderr}\n',
      );
      throw VariantFailure(
        'não deu para $what: `$exe ${args.first}` saiu com ${r.exitCode}.',
        log: log,
      );
    }
    return r.stdout as String;
  }
}

Map<String, Object?>? _readRecord(File f) {
  if (!f.existsSync()) return null;
  try {
    return jsonDecode(f.readAsStringSync()) as Map<String, Object?>;
  } on FormatException {
    return null;
  }
}

Future<String> _sha256Of(File f) async =>
    '${await sha256.bind(f.openRead()).first}';

/// As versões de um `pubspec.lock`, por pacote.
Map<String, String> lockedVersions(String lock) => {
  for (final m in RegExp(
    r'^  (\w+):\n(?:    .*\n)*?    version: "([^"]+)"',
    multiLine: true,
  ).allMatches(lock.replaceAll('\r\n', '\n')))
    m[1]!: m[2]!,
};

Directory _packageRoot() => Directory.fromUri(
  Isolate.resolvePackageUriSync(Uri.parse('package:galley_device_meter/'))!
      .resolve('..'),
);

Directory _defaultTemplate() =>
    Directory(p.join(_packageRoot().path, 'hosts', 'galley'));

/// Constantes do app de teste, vindas de `books.dart` e `rules.dart`: o molde
/// não as repete.
String hostConfig() {
  final books = [
    for (final b in meterBooks)
      '  ${jsonEncode(b.id)}: (\n'
          '    sha256: ${jsonEncode(b.sha256)},\n'
          '    spineIndex: ${b.spineIndex},\n'
          '    prefix: ${jsonEncode(b.prefix)},\n'
          '  ),',
  ];
  return '''
// Gerado pelo medidor (variant_builder.dart). Não editar.

typedef HostBook = ({String sha256, int spineIndex, String prefix});

const Map<String, HostBook> hostBooks = {
${books.join('\n')}
};

const int warmOpens = $warmOpens;
const Duration observation = Duration(milliseconds: ${observation.inMilliseconds});
const Duration markDeadline = Duration(milliseconds: ${markDeadline.inMilliseconds});
const Duration blankPage = Duration(milliseconds: ${blankPage.inMilliseconds});
''';
}

const String _analysisOptions = '''
include: package:flutter_lints/flutter.yaml

linter:
  rules:
    # O pacote tem o nome do slot: os testes do molde só podem usar caminho
    # relativo.
    avoid_relative_lib_imports: false
''';

String _pubspec(String slot, GalleySource s) =>
    '''
name: $slot
description: App de teste do medidor do Galley.
publish_to: none
version: 1.0.0+1

environment:
  sdk: ">=3.13.0 <4.0.0"

dependencies:
  flutter:
    sdk: flutter
  crypto: ^3.0.6
${s.dependency}

dev_dependencies:
  archive: ^4.0.0
  flutter_lints: ^6.0.0
  flutter_test:
    sdk: flutter

flutter:
  assets:
    - assets/books/
''';
