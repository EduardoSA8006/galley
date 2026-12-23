/// De onde vem o Galley de cada lado da comparação e o app que o carrega.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Prefixo dos apps do medidor, sem o ponto final.
const String appOrg = 'online.eduardoalves.galleybench';

/// Nomes de variante que o gerador aceita. O `c` serve só para pôr a mesma
/// versão dos dois lados; o [comparedSlots] não o inclui.
const Set<String> variantSlots = {'a', 'b', 'c'};

/// As variantes de uma comparação.
const Set<String> comparedSlots = {'a', 'b'};

/// Pacote Android da variante [slot].
String packageOf(String slot) => '$appOrg.$slot';

/// Plataforma do `flutter build` para a [abi] do aparelho.
String targetPlatformOf(String abi) => switch (abi) {
  'arm64-v8a' => 'android-arm64',
  'armeabi-v7a' => 'android-arm',
  'x86_64' => 'android-x64',
  _ => throw FormatException(
    'o Flutter não compila em release para a ABI deste aparelho',
    abi,
  ),
};

/// Um app de teste compilado.
final class BuiltVariant {
  /// Cria o registro.
  const BuiltVariant({
    required this.slot,
    required this.source,
    required this.apk,
    required this.apkSha256,
    required this.dependencies,
    required this.flutterVersion,
  });

  /// `a`, `b` ou `c`.
  final String slot;

  /// O Galley que ele carrega.
  final GalleySource source;

  /// O instalador.
  final File apk;

  /// `sha256` de [apk].
  final String apkSha256;

  /// Versão de cada dependência, do `pubspec.lock` gerado.
  final Map<String, String> dependencies;

  /// Versão do Flutter que compilou.
  final String flutterVersion;
}

/// Origem do Galley: uma versão do pub.dev ou uma pasta local.
sealed class GalleySource {
  const GalleySource();

  /// Lê [v]: `0.2.4` ou o caminho de um pacote `galley`. Outra coisa lança
  /// [FormatException].
  static GalleySource parse(String v) {
    if (RegExp(r'^\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.+-]+)?$').hasMatch(v)) {
      return PublishedGalley(v);
    }
    final root = Directory(p.normalize(p.absolute(v)));
    final pubspec = File(p.join(root.path, 'pubspec.yaml'));
    if (!pubspec.existsSync() ||
        !RegExp(
          r'^name:\s*galley\s*$',
          multiLine: true,
        ).hasMatch(pubspec.readAsStringSync())) {
      throw FormatException(
        'esperado uma versão do pub.dev (ex.: 0.2.4) ou a pasta do Galley',
        v,
      );
    }
    final commit = _git(root, ['rev-parse', 'HEAD']);
    final status = _git(root, ['status', '--porcelain']);
    return LocalGalley(
      root,
      commit: commit?.trim() ?? 'desconhecido',
      dirty: commit == null || status == null || status.trim().isNotEmpty,
    );
  }

  /// O que identifica o código medido.
  String get id;

  /// Linhas da dependência no `pubspec.yaml` do app, já recuadas.
  String get dependency;
}

String? _git(Directory root, List<String> args) {
  try {
    final r = Process.runSync(
      'git',
      args,
      workingDirectory: root.path,
      stdoutEncoding: utf8,
    );
    return r.exitCode == 0 ? r.stdout as String : null;
  } on ProcessException {
    return null;
  }
}

/// Uma versão publicada no pub.dev.
final class PublishedGalley extends GalleySource {
  /// Cria a origem.
  const PublishedGalley(this.version);

  /// A versão, como no pub.dev.
  final String version;

  /// Se o medidor garante esta versão (da 0.2.0 em diante); antes dela, tenta.
  bool get guaranteed {
    final [major, minor, ...] = version.split('.');
    return int.parse(major) > 0 || int.parse(minor) >= 2;
  }

  @override
  String get id => 'pub:$version';

  @override
  String get dependency => '  galley: $version';
}

/// Uma pasta local com o Galley.
final class LocalGalley extends GalleySource {
  /// Cria a origem.
  const LocalGalley(this.root, {required this.commit, required this.dirty});

  /// Pasta do pacote.
  final Directory root;

  /// Commit em que a pasta está.
  final String commit;

  /// Se há mudança fora do commit (ou se não dá para saber).
  final bool dirty;

  @override
  String get id => 'local:${root.path}@$commit';

  // JSON é YAML válido: aspas e barras do caminho ficam escapadas.
  @override
  String get dependency => '  galley:\n    path: ${jsonEncode(root.path)}';
}
