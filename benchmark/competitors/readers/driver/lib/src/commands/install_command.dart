import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../build/build_host.dart';
import '../config/campaign_config.dart';
import '../data/campaign_info.dart';
import '../device/adb.dart' show requireToken, shQuote;
import '../device/device.dart';
import '../paths.dart';
import 'command_failure.dart';
import 'device_options.dart';

/// Instala os APKs dos hosts habilitados e empurra os livros para o aparelho.
final class InstallCommand extends Command<int> {
  /// [root] é a pasta `readers/`; [device] substitui o aparelho (testes).
  InstallCommand({this._root, this._device, Clock? clock})
    : _clock = clock ?? const SystemClock() {
    argParser
      ..addOption(
        'campaign',
        help: 'Campanha (pasta em results/).',
        mandatory: true,
      )
      ..addOption(
        'builds',
        help:
            'Pasta com os <host>.json do build (padrão: results/<c>/builds, '
            'se existir; senão builds/).',
      )
      ..addFlag(
        'uninstall-all',
        negatable: false,
        help: 'Remove todos os hosts do aparelho (fim da campanha).',
      );
    addSerialOption(argParser);
  }

  final Directory? _root;
  final Device Function()? _device;
  final Clock _clock;

  @override
  String get name => 'install';

  @override
  String get description =>
      'Instala os APKs e empurra os livros para o aparelho.';

  @override
  Future<int> run() async {
    final args = argResults!;
    final readers = (_root ?? readersRoot()).path;
    final campaign = args['campaign'] as String;
    final cfg = CampaignConfig.load(p.join(readers, 'campaign.yaml'));
    final d =
        _device?.call() ??
        await adbDeviceFor(args['serial'] as String?, clock: _clock);

    if (args['uninstall-all'] as bool) {
      final removed = await uninstallAll(d);
      stdout.writeln(
        'Removidos: ${removed.isEmpty ? '-' : removed.join(', ')}',
      );
      return 0;
    }

    final campaignDir = p.join(readers, 'results', campaign);
    final infoPath = p.join(campaignDir, 'campaign.json');
    final info = File(infoPath).existsSync()
        ? CampaignInfo.load(infoPath)
        : null;
    final builds =
        (args['builds'] as String?) ??
        (Directory(p.join(campaignDir, 'builds')).existsSync()
            ? p.join(campaignDir, 'builds')
            : p.join(readers, 'builds'));
    await installHosts(
      d: d,
      cfg: cfg,
      buildsDir: builds,
      hostsDir: p.join(readers, 'hosts'),
      booksDir: p.join(readers, '.books'),
      bookSha256: readBookManifest(p.join(readers, 'books', 'manifest.json')),
      recordedApkSha256: info?.apkSha256 ?? const {},
      clock: _clock,
      say: stdout.writeln,
    );
    return 0;
  }
}

/// `books/manifest.json` → id do livro → `benchSha256`.
Map<String, String> readBookManifest(String path) {
  final j = jsonDecode(File(path).readAsStringSync()) as Map;
  return {
    for (final b in (j['books'] as List).cast<Map<String, Object?>>())
      b['id'] as String: b['benchSha256'] as String,
  };
}

String _sha256(File f) => sha256.convert(f.readAsBytesSync()).toString();

/// Hosts instalados na campanha: o `baseline` e os leitores habilitados.
List<HostSpec> enabledHosts(CampaignConfig cfg) => [
  cfg.hosts[baselineHostId]!,
  for (final r in cfg.readers)
    if (r.enabled) cfg.hosts[r.id]!,
];

/// Instala os APKs de [enabledHosts] (lidos de `<buildsDir>/<host>.json`,
/// caminho relativo a `<hostsDir>/<host>`) e empurra todos os livros.
///
/// Tudo é conferido antes do primeiro `install`: build `ok`, APK presente,
/// `sha256` do APK igual ao do build e, quando o `campaign.json` já gravou
/// [recordedApkSha256], igual ao gravado (F5); livros de [booksDir] com o
/// `sha256` do manifesto.
Future<void> installHosts({
  required Device d,
  required CampaignConfig cfg,
  required String buildsDir,
  required String hostsDir,
  required String booksDir,
  required Map<String, String> bookSha256,
  Map<String, String> recordedApkSha256 = const {},
  required Clock clock,
  void Function(String) say = _quiet,
}) async {
  final apks = <HostSpec, String>{};
  final tc = File(p.join(buildsDir, 'toolchain.json'));
  if (tc.existsSync()) {
    final stale = buildTargetMismatch(
      (jsonDecode(tc.readAsStringSync()) as Map).cast<String, Object?>(),
      cfg,
      'toolchain.json',
    );
    if (stale != null) throw CommandFailure(stale);
  }
  for (final h in enabledHosts(cfg)) {
    apks[h] = verifiedApk(
      h,
      cfg: cfg,
      buildsDir: buildsDir,
      hostsDir: hostsDir,
      recordedSha256: recordedApkSha256[h.id],
    );
  }
  final books = <BookSpec>[];
  for (final b in cfg.books) {
    final f = File(p.join(booksDir, '${b.id}.epub'));
    if (!f.existsSync()) {
      throw CommandFailure('${f.path} não existe; rode prepare-books.');
    }
    if (_sha256(f) != bookSha256[b.id]) {
      throw CommandFailure('${f.path}: sha256 difere do books/manifest.json.');
    }
    books.add(b);
  }

  // ABI do APK (pelo nome do split) × ABIs do aparelho, antes do primeiro
  // install (o A13 do usuário roda userspace 32 bits: só armeabi-v7a).
  final abis = (await d.shell('getprop ro.product.cpu.abilist'))
      .trim()
      .split(',')
      .where((a) => a.isNotEmpty)
      .toSet();
  for (final e in apks.entries) {
    final abi = RegExp(r'app-(.+)-release\.apk$')
        .firstMatch(p.basename(e.value))
        ?.group(1);
    if (abi != null && abis.isNotEmpty && !abis.contains(abi)) {
      throw CommandFailure(
        '${e.key.id}: APK $abi, mas o aparelho só aceita ${abis.join(', ')}; '
        'recompile com o --target-platform certo.',
      );
    }
  }

  for (final e in apks.entries) {
    say('Instalando ${e.key.package}');
    await d.install(e.value);
  }
  for (final h in apks.keys) {
    say('Livros → ${h.package}');
    await pushBooks(
      d,
      h.package,
      books,
      booksDir: booksDir,
      bookSha256: bookSha256,
      clock: clock,
    );
  }
}

void _quiet(String _) {}

/// Abre o app uma vez em `blank` para ele mesmo criar
/// `Android/data/<pkg>/files` (com o dono certo) e o fecha.
Future<void> ensureAppFiles(
  Device d,
  String pkg, {
  required Clock clock,
}) async {
  final dir = appFilesDir(pkg);
  await d.start(pkg, mode: 'blank');
  var ok = false;
  for (var i = 0; i < 20 && !ok; i++) {
    ok =
        (await d.shell('test -d ${shQuote(dir)} && echo ok || echo no'))
            .trim() ==
        'ok';
    if (!ok) await clock.delay(const Duration(milliseconds: 500));
  }
  await d.forceStop(pkg);
  if (!ok) throw CommandFailure('$pkg não criou $dir.');
}

/// Abre em `blank`, cria `files/books/`, empurra cada livro de [booksDir] e
/// confere o `sha256sum` no aparelho contra [bookSha256].
Future<void> pushBooks(
  Device d,
  String pkg,
  List<BookSpec> books, {
  required String booksDir,
  required Map<String, String> bookSha256,
  required Clock clock,
}) async {
  await ensureAppFiles(d, pkg, clock: clock);
  final dir = '${appFilesDir(pkg)}/books';
  await d.shell('mkdir -p ${shQuote(dir)}');
  for (final b in books) {
    final remote = '$dir/${requireToken(b.id, 'book')}.epub';
    await d.push(p.join(booksDir, '${b.id}.epub'), remote);
    final got = (await d.shell('sha256sum ${shQuote(remote)}'))
        .trim()
        .split(' ')
        .first;
    if (got != bookSha256[b.id]) {
      throw CommandFailure(
        '$pkg: $remote no aparelho tem sha256 $got, esperado '
        '${bookSha256[b.id]}.',
      );
    }
  }
}

/// Um livro (usado depois do `pm clear` da Task 17, que apaga `files/`).
Future<void> pushBook(
  Device d,
  String pkg,
  BookSpec b, {
  required String booksDir,
  required Map<String, String> bookSha256,
  required Clock clock,
}) => pushBooks(
  d,
  pkg,
  [b],
  booksDir: booksDir,
  bookSha256: bookSha256,
  clock: clock,
);

/// Remove do aparelho todo pacote `online.eduardoalves.galleybench.*`.
Future<List<String>> uninstallAll(Device d) async {
  final out = await d.shell('pm list packages $hostPackagePrefix');
  final pkgs = [
    for (final m in RegExp(r'^package:(\S+)', multiLine: true).allMatches(out))
      if (benchPackagePattern.hasMatch(m.group(1)!)) m.group(1)!,
  ];
  for (final pkg in pkgs) {
    await d.uninstall(pkg);
  }
  return pkgs;
}

/// APK do host [h] conferido contra `<buildsDir>/<host>.json`: build `ok`,
/// alvo do `campaign.yaml`, arquivo presente, `sha256` igual ao do build e,
/// se houver, ao gravado no `campaign.json` ([recordedSha256]).
String verifiedApk(
  HostSpec h, {
  required CampaignConfig cfg,
  required String buildsDir,
  required String hostsDir,
  String? recordedSha256,
}) {
  final jf = File(p.join(buildsDir, '${h.id}.json'));
  if (!jf.existsSync()) throw CommandFailure('${jf.path} não existe.');
  final j = (jsonDecode(jf.readAsStringSync()) as Map).cast<String, Object?>();
  if (j['ok'] != true || j['apk'] == null) {
    throw CommandFailure('${h.id}: build sem APK (${j['reason']}).');
  }
  final stale = buildTargetMismatch(j, cfg, '${h.id}.json');
  if (stale != null) throw CommandFailure(stale);
  final apk = File(p.join(hostsDir, h.id, j['apk']! as String));
  if (!apk.existsSync()) throw CommandFailure('${apk.path} não existe.');
  final sha = _sha256(apk);
  if (j['apkSha256'] != sha) {
    throw CommandFailure(
      '${h.id}: o APK em disco ($sha) não é o do build '
      '(${j['apkSha256']}); recompile ou aponte --builds.',
    );
  }
  if (recordedSha256 != null && recordedSha256 != sha) {
    throw CommandFailure(
      '${h.id}: sha256 do APK ($sha) difere do gravado no campaign.json '
      '($recordedSha256); recusado.',
    );
  }
  return apk.path;
}
