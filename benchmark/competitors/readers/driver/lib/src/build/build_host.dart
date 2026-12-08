import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../config/campaign_config.dart';
import '../paths.dart';
import 'gradle_versions.dart';
import 'native_dependencies.dart';

/// Executa um programa e devolve a saída inteira em memória.
typedef ProcessRunner = Future<ProcessResult> Function(
  String exe,
  List<String> args, {
  String? workingDirectory,
});

/// Inicia um programa com a saída em fluxo de bytes (o `ffmpeg` da Task 8).
typedef ProcessStarter = Future<Process> Function(
  String exe,
  List<String> args, {
  String? workingDirectory,
});

/// `ProcessRunner` de verdade (`Process.run`, sem shell).
Future<ProcessResult> runProcess(
  String exe,
  List<String> args, {
  String? workingDirectory,
}) => Process.run(exe, args, workingDirectory: workingDirectory);

/// `ProcessStarter` de verdade (`Process.start`, sem shell).
Future<Process> startProcess(
  String exe,
  List<String> args, {
  String? workingDirectory,
}) => Process.start(exe, args, workingDirectory: workingDirectory);

/// Motivo gravado quando o `gen_snapshot` cai no bug do AOT
/// (dart-lang/sdk#64917, `linearscan.cc UNREACHABLE`).
const String dartAotBugReason = 'dart-aot-64917';

/// Caminho do APK do split de [targetPlatform] (ex.: `android-arm` →
/// `app-armeabi-v7a-release.apk`) relativo ao host.
String apkPathFor(String targetPlatform) {
  final abi = abiForTargetPlatform(targetPlatform);
  return 'build/app/outputs/flutter-apk/app-$abi-release.apk';
}

/// Resultado do build de um host (o que vai para `builds/<id>.json`).
final class BuildResult {
  const BuildResult({
    required this.host,
    required this.flutter,
    required this.dart,
    required this.toolchain,
    required this.config,
    required this.targetPlatform,
    required this.ok,
    required this.reason,
    required this.apk,
    required this.apkSha256,
    required this.durationS,
    this.nativeDependencies = const {},
    this.notes = const {},
  });

  final String host;
  final String? flutter;
  final String? dart;

  /// `null` se os arquivos Android do host não puderam ser lidos.
  final AndroidToolchain? toolchain;

  /// `unified` (configuração Android única da §7.2), `template` (outra) ou
  /// `unknown` (não deu para ler).
  final String config;

  /// `--target-platform` do build (ex.: `android-arm`).
  final String targetPlatform;
  final bool ok;
  final String? reason;

  /// Caminho do APK (relativo ao host); `null` em falha.
  final String? apk;
  final String? apkSha256;
  final double durationS;

  /// Versões resolvidas pelo Gradle por grupo Maven declarado no
  /// `campaign.yaml` (ver `parseNativeDependencies`); vazio quando o leitor
  /// não declara grupos ou o build falhou.
  final Map<String, Object?> nativeDependencies;

  /// Fatos registrados à mão em `<host>/build-notes.json` (ex.: `outOfTheBox`
  /// e `constraints` do `epub_view`); entram no JSON ao final, sem sobrescrever
  /// as chaves do próprio resultado.
  final Map<String, Object?> notes;

  Map<String, Object?> toJson() {
    final json = <String, Object?>{
      'host': host,
      'flutter': flutter,
      'dart': dart,
      'toolchain': toolchain?.toJson(),
      'config': config,
      'targetPlatform': targetPlatform,
      'abi': abiForTargetPlatform(targetPlatform),
      'ok': ok,
      'reason': reason,
      'apk': apk,
      'apkSha256': apkSha256,
      'durationS': double.parse(durationS.toStringAsFixed(1)),
      if (nativeDependencies.isNotEmpty)
        'nativeDependencies': nativeDependencies,
    };
    for (final e in notes.entries) {
      json.putIfAbsent(e.key, () => e.value);
    }
    return json;
  }
}

/// Compila o host em release (`flutter build apk --release --split-per-abi
/// --target-platform` da campanha) e grava o JSON do resultado em
/// `outDir` (e, só em falha, o `.log` com a saída inteira).
///
/// [outDir] é `builds/` por padrão (o versionado); [hostPath] é a pasta do
/// host em `hosts/` por padrão. Nenhuma falha de build lança exceção: ela é
/// resultado (`ok: false`).
///
/// Com [nativeDependencies] (grupos Maven), depois de um build bem-sucedido
/// roda `android/gradlew :app:dependencies --configuration
/// releaseRuntimeClasspath` e grava as versões resolvidas; se o Gradle falhar,
/// os grupos ficam `null` (o APK continua válido).
Future<BuildResult> buildHost(
  String id, {
  required ProcessRunner run,
  String? outDir,
  String? hostPath,
  required String targetPlatform,
  String flutterExe = 'flutter',
  List<String> nativeDependencies = const [],
}) async {
  final apkRel = apkPathFor(targetPlatform);
  final host = hostPath ?? hostDir(id);
  final out = outDir ?? buildsDir();
  Directory(out).createSync(recursive: true);
  final sw = Stopwatch()..start();
  final log = StringBuffer();

  Future<ProcessResult> step(String title, List<String> args) async {
    log.writeln('\$ $flutterExe ${args.join(' ')}   # $title');
    final r = await run(flutterExe, args, workingDirectory: host);
    log
      ..writeln(r.stdout)
      ..writeln(r.stderr)
      ..writeln('# exit ${r.exitCode}');
    return r;
  }

  String? flutterVersion;
  String? dartVersion;
  String? reason;

  final version = await step('versão', const ['--version', '--machine']);
  if (version.exitCode == 0) {
    try {
      final j = jsonDecode(_jsonPart('${version.stdout}'));
      if (j is Map) {
        flutterVersion = j['frameworkVersion'] as String?;
        dartVersion = j['dartSdkVersion'] as String?;
      }
    } on FormatException {
      // versão ilegível não derruba o build; fica `null` no registro
    }
  } else {
    reason = 'flutter-version: ${_failureSummary(version)}';
  }

  if (reason == null) {
    final pub = await step('dependências', const ['pub', 'get']);
    if (pub.exitCode != 0) reason = 'pub-get: ${_failureSummary(pub)}';
  }

  if (reason == null) {
    final build = await step('build', [
      'build',
      'apk',
      '--release',
      '--split-per-abi',
      '--target-platform',
      targetPlatform,
    ]);
    if (build.exitCode != 0) {
      reason = '${build.stdout}\n${build.stderr}'.contains('linearscan.cc')
          ? dartAotBugReason
          : 'build: ${_failureSummary(build)}';
    }
  }
  sw.stop();

  String? apk;
  String? apkSha;
  if (reason == null) {
    final f = File(p.join(host, apkRel));
    if (f.existsSync()) {
      apk = apkRel;
      apkSha = sha256.convert(f.readAsBytesSync()).toString();
    } else {
      reason = 'apk-ausente: $apkRel não foi gerado';
    }
  }

  var native = const <String, Object?>{};
  if (reason == null && nativeDependencies.isNotEmpty) {
    final android = p.join(host, 'android');
    final gradlew = p.join(android, 'gradlew');
    const args = [
      ':app:dependencies',
      '--configuration',
      'releaseRuntimeClasspath',
      '-q',
    ];
    log.writeln('\$ $gradlew ${args.join(' ')}   # dependências nativas');
    final r = await run(gradlew, args, workingDirectory: android);
    log.writeln('# exit ${r.exitCode}');
    native = r.exitCode == 0
        ? parseNativeDependencies('${r.stdout}', nativeDependencies)
        : {for (final g in nativeDependencies) g: null};
  }

  final (toolchain, config) = _readToolchain(host);
  final notes = _readNotes(host);
  final result = BuildResult(
    host: id,
    flutter: flutterVersion,
    dart: dartVersion,
    toolchain: toolchain,
    config: config,
    targetPlatform: targetPlatform,
    ok: reason == null,
    reason: reason,
    apk: apk,
    apkSha256: apkSha,
    durationS: sw.elapsedMilliseconds / 1000,
    nativeDependencies: native,
    notes: notes,
  );

  File(p.join(out, '$id.json')).writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(result.toJson())}\n',
  );
  final logFile = File(p.join(out, '$id.log'));
  if (result.ok) {
    if (logFile.existsSync()) logFile.deleteSync();
  } else {
    logFile.writeAsStringSync(log.toString());
  }
  return result;
}

/// Lê `<host>/build-notes.json` (opcional): objeto JSON de fatos registrados
/// à mão. Ausente ou inválido vira vazio.
Map<String, Object?> _readNotes(String host) {
  final f = File(p.join(host, 'build-notes.json'));
  if (!f.existsSync()) return const {};
  try {
    final j = jsonDecode(f.readAsStringSync());
    if (j is Map<String, Object?>) return j;
  } on FormatException {
    // notas ilegíveis não derrubam o build
  }
  return const {};
}

String _failureSummary(ProcessResult r) {
  final lines = '${r.stderr}\n${r.stdout}'
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.isEmpty) return 'exit ${r.exitCode}';
  // Prefere a linha que o Gradle/Flutter marca como causa; senão a primeira.
  final cause = lines.firstWhere(
    (l) =>
        l.startsWith('FAILURE:') ||
        l.contains('Error:') ||
        l.contains('error:'),
    orElse: () => lines.first,
  );
  final line = cause.length > 200 ? cause.substring(0, 200) : cause;
  return 'exit ${r.exitCode}: $line';
}

/// `flutter --version --machine` pode imprimir avisos antes do JSON.
String _jsonPart(String s) {
  final i = s.indexOf('{');
  return i < 0 ? s : s.substring(i);
}

(AndroidToolchain?, String) _readToolchain(String host) {
  String? read(List<String> candidates) {
    for (final c in candidates) {
      final f = File(p.join(host, 'android', c));
      if (f.existsSync()) return f.readAsStringSync();
    }
    return null;
  }

  final settings = read(const ['settings.gradle.kts', 'settings.gradle']);
  final wrapper = read(const ['gradle/wrapper/gradle-wrapper.properties']);
  final app = read(const ['app/build.gradle.kts', 'app/build.gradle']);
  if (settings == null || wrapper == null || app == null) {
    return (null, 'unknown');
  }
  String? activity;
  final src = Directory(p.join(host, 'android', 'app', 'src', 'main'));
  if (src.existsSync()) {
    for (final e in src.listSync(recursive: true)) {
      if (e is File && p.basename(e.path) == 'MainActivity.kt') {
        activity = e.readAsStringSync();
        break;
      }
    }
  }
  try {
    final t = parseAndroidToolchain(
      settingsGradle: settings,
      wrapperProperties: wrapper,
      appBuildGradle: app,
      mainActivity: activity,
    );
    return (t, t.isUnified ? 'unified' : 'template');
  } on FormatException {
    return (null, 'unknown');
  }
}

/// Confere `targetPlatform`/`abi` de um `builds/*.json` (ou do
/// `toolchain.json`) contra a campanha; devolve o motivo da divergência ou
/// `null` se batem. Campo ausente conta como divergência (build antigo).
String? buildTargetMismatch(
  Map<String, Object?> json,
  CampaignConfig cfg,
  String name,
) {
  final platform = json['targetPlatform'];
  final abi = json['abi'];
  if (platform != cfg.targetPlatform || abi != cfg.targetAbi) {
    return '$name: targetPlatform/abi ${platform ?? 'ausente'}/'
        '${abi ?? 'ausente'}, mas a campanha pede '
        '${cfg.targetPlatform}/${cfg.targetAbi}; recompile (build --all).';
  }
  return null;
}
