import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../bmf.dart' as bmf;
import 'build.dart';
import 'orchestration.dart';

/// Teto do conteúdo que o Galley acrescenta ao `libapp.so`
/// (`.rodata` + `.text`): 3.600 KiB, temporário.
///
/// Era 3,5 MiB (3.670.016). Subiu 16 KiB com o Flutter 3.50.4, que acrescenta
/// 16.352 bytes ao mesmo código; volta quando o `package:xml` sair (0.4).
///
/// Vale como alarme de crescimento: o custo é código de produto, sem
/// gordura concentrada (ver `docs/PENDENCIAS.md`, "Tamanho (job `size`)").
const int sizeBudgetBytes = 3686400;

/// Chave do benchmark no BMF: conteúdo do `libapp.so` (`.rodata` + `.text`),
/// a métrica do teto.
const String sizeCodeBenchmarkKey = 'size/galley-libapp-arm64';

/// Chave do benchmark no BMF: diferença de tamanho dos arquivos APK
/// (informativa; anda em degraus de 64 KiB, o alinhamento dos segmentos do
/// `libapp.so`, que vai sem compressão no APK).
const String sizeBenchmarkKey = 'size/galley-delta-arm64';

/// Chave do benchmark no BMF: diferença do `libapp.so` comprimido com
/// `brotli -q 11`, uma estimativa do download (a loja comprime o APK).
/// Informativa.
const String sizeBrotliBenchmarkKey = 'size/galley-download-brotli-arm64';

/// Caminho (relativo ao app) do APK arm64 de release gerado por
/// `flutter build apk --split-per-abi`.
const String arm64ApkPath =
    'build/app/outputs/flutter-apk/app-arm64-v8a-release.apk';

/// Caminho (relativo ao app) do `libapp.so` arm64 sem símbolos de
/// depuração, o mesmo que vai dentro do APK.
const String arm64LibappPath =
    'build/app/intermediates/stripped_native_libs/release/'
    'stripReleaseDebugSymbols/out/lib/arm64-v8a/libapp.so';

/// Bytes que o `galley` acrescenta ao arquivo: tamanho de [withApk] menos o
/// de [withoutApk].
int sizeDelta(File withApk, File withoutApk) =>
    withApk.lengthSync() - withoutApk.lengthSync();

/// Se [delta] cabe no [budget] (padrão [sizeBudgetBytes], inclusive).
bool sizeWithinBudget(int delta, {int budget = sizeBudgetBytes}) =>
    delta <= budget;

/// Tamanho (`sh_size`) de cada seção de um ELF64 little-endian, pelo nome.
///
/// Lança [MeasurementFailure] se [elf] não for um ELF64 little-endian ou se
/// a tabela de seções sair do arquivo.
Map<String, int> elfSectionSizes(Uint8List elf) {
  Never fail(String why) =>
      throw MeasurementFailure('libapp.so ilegível: $why');
  if (elf.length < 64 ||
      elf[0] != 0x7F ||
      elf[1] != 0x45 ||
      elf[2] != 0x4C ||
      elf[3] != 0x46) {
    fail('não é ELF');
  }
  if (elf[4] != 2) fail('não é ELF64');
  if (elf[5] != 1) fail('não é little-endian');
  final data = ByteData.sublistView(elf);
  final shoff = data.getUint64(0x28, Endian.little);
  final shentsize = data.getUint16(0x3A, Endian.little);
  final shnum = data.getUint16(0x3C, Endian.little);
  final shstrndx = data.getUint16(0x3E, Endian.little);
  if (shentsize < 0x28 ||
      shstrndx >= shnum ||
      shoff + shentsize * shnum > elf.length) {
    fail('tabela de seções fora do arquivo');
  }
  int field32(int index, int at) =>
      data.getUint32(shoff + shentsize * index + at, Endian.little);
  int field64(int index, int at) =>
      data.getUint64(shoff + shentsize * index + at, Endian.little);
  final strtab = field64(shstrndx, 0x18);
  final strtabSize = field64(shstrndx, 0x20);
  if (strtab + strtabSize > elf.length) fail('.shstrtab fora do arquivo');
  String name(int offset) {
    if (offset >= strtabSize) fail('nome de seção fora da .shstrtab');
    var end = strtab + offset;
    while (end < strtab + strtabSize && elf[end] != 0) {
      end++;
    }
    return latin1.decode(Uint8List.sublistView(elf, strtab + offset, end));
  }

  return {
    for (var i = 0; i < shnum; i++) name(field32(i, 0)): field64(i, 0x20),
  };
}

/// Conteúdo de um `libapp.so`: `.rodata` + `.text` (o snapshot AOT, sem o
/// preenchimento de alinhamento entre segmentos).
int codeBytes(Uint8List elf) {
  final sections = elfSectionSizes(elf);
  final rodata = sections['.rodata'];
  final text = sections['.text'];
  if (rodata == null || text == null) {
    throw MeasurementFailure('libapp.so sem .rodata ou .text');
  }
  return rodata + text;
}

/// BMF com os deltas em `size-bytes`: [code] (conteúdo do `libapp.so`, a
/// métrica do teto), [apk] (arquivo) e, se dado, [brotli] (download).
Map<String, Object> sizeBmf({
  required int code,
  required int apk,
  int? brotli,
}) => bmf.toBmf({
  sizeCodeBenchmarkKey: [
    bmf.Measure(slug: bmf.MeasureSlug.sizeBytes, value: code.toDouble()),
  ],
  sizeBenchmarkKey: [
    bmf.Measure(slug: bmf.MeasureSlug.sizeBytes, value: apk.toDouble()),
  ],
  if (brotli != null)
    sizeBrotliBenchmarkKey: [
      bmf.Measure(slug: bmf.MeasureSlug.sizeBytes, value: brotli.toDouble()),
    ],
});

/// O que o build de um app deixa para a medida.
typedef _Built = ({File apk, File libapp});

Future<_Built> _build(Directory app, StringSink log) async {
  log.writeln(
    'Compilando ${app.uri.pathSegments.where((s) => s.isNotEmpty).last}…',
  );
  final get = await Process.run('flutter', [
    'pub',
    'get',
  ], workingDirectory: app.path);
  if (get.exitCode != 0) {
    throw MeasurementFailure('flutter pub get falhou:\n${get.stderr}');
  }
  final build = await Process.run('flutter', [
    'build',
    'apk',
    '--release',
    '--split-per-abi',
    '--target-platform',
    'android-arm64',
  ], workingDirectory: app.path);
  if (build.exitCode != 0) {
    throw MeasurementFailure(
      'flutter build apk falhou em ${app.path}:\n${build.stdout}\n${build.stderr}',
    );
  }
  final apk = File('${app.path}/$arm64ApkPath');
  final libapp = File('${app.path}/$arm64LibappPath');
  for (final f in [apk, libapp]) {
    if (!f.existsSync()) {
      throw MeasurementFailure('não encontrado: ${f.path}');
    }
  }
  return (apk: apk, libapp: libapp);
}

/// Tamanho de [file] comprimido com `brotli -q 11`, ou `null` (com aviso em
/// [log]) se o `brotli` não estiver instalado ou falhar.
Future<int?> _brotliBytes(File file, StringSink log) async {
  try {
    final r = await Process.run('brotli', [
      '-c',
      '-q',
      '11',
      file.path,
    ], stdoutEncoding: null);
    if (r.exitCode == 0) return (r.stdout as List<int>).length;
    log.writeln('brotli falhou (${r.exitCode}); sem a medida de download');
  } on ProcessException {
    log.writeln('brotli não encontrado; sem a medida de download');
  }
  return null;
}

String _mib(int bytes) => (bytes / 1048576).toStringAsFixed(3);

/// Executa o modo `size`: compila os dois apps de `benchmark/size/` (release,
/// split por ABI, arm64), calcula a diferença do conteúdo do `libapp.so`
/// (`.rodata` + `.text`), a do arquivo APK e, com o `brotli` instalado, a
/// do `libapp.so` comprimido, e confere o teto contra a primeira.
///
/// Escreve o BMF em [outPath] (se dado). Devolve 0 dentro do teto, 1 acima
/// dele e [exitMeasurementFailure] se a compilação ou a leitura falhou.
Future<int> runSize({String? outPath, StringSink? log}) async {
  final logSink = log ?? stderr;
  try {
    final root = await repoRoot();
    final withApp = await _build(
      Directory('${root.path}/benchmark/size/with_galley'),
      logSink,
    );
    final withoutApp = await _build(
      Directory('${root.path}/benchmark/size/without_galley'),
      logSink,
    );
    final code =
        codeBytes(withApp.libapp.readAsBytesSync()) -
        codeBytes(withoutApp.libapp.readAsBytesSync());
    final apk = sizeDelta(withApp.apk, withoutApp.apk);
    final withBrotli = await _brotliBytes(withApp.libapp, logSink);
    final withoutBrotli = withBrotli == null
        ? null
        : await _brotliBytes(withoutApp.libapp, logSink);
    final brotli = withBrotli == null || withoutBrotli == null
        ? null
        : withBrotli - withoutBrotli;
    if (outPath != null) {
      await File(outPath).writeAsString(
        const JsonEncoder.withIndent('  ')
            .convert(sizeBmf(code: code, apk: apk, brotli: brotli)),
      );
    }
    final ok = sizeWithinBudget(code);
    stdout
      ..writeln(
        'Delta do libapp.so arm64 (.rodata + .text): $code bytes '
        '(${_mib(code)} MiB; teto $sizeBudgetBytes). '
        '${ok ? 'dentro do teto' : 'ACIMA do teto'}',
      )
      ..writeln(
        'Delta do APK arm64 (informativo): $apk bytes (${_mib(apk)} MiB)',
      )
      ..writeln(
        brotli == null
            ? 'Delta do download (brotli): não medido'
            : 'Delta do download, libapp.so em brotli -q 11 (informativo): '
                  '$brotli bytes (${_mib(brotli)} MiB)',
      );
    return ok ? 0 : 1;
  } on MeasurementFailure catch (e) {
    logSink.writeln(e.message);
    return exitMeasurementFailure;
  }
}
