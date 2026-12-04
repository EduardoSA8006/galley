/// Gerador da tabela de dobra de caixa e de acentos da busca.
///
/// Uso: `dart run tool/unicode_fold/generate_fold_table.dart <dir>`, onde
/// `<dir>` contém `UnicodeData.txt` e `CaseFolding.txt` do Unicode 16.0.0
/// (`https://www.unicode.org/Public/16.0.0/ucd/`). Grava
/// `lib/src/features/reading/data/fold_table_data.dart` com as três
/// `String`s do formato de `FoldTable` (doc em
/// `lib/src/features/reading/domain/text_fold.dart`) e, no cabeçalho, a
/// versão do Unicode e o SHA-1 das entradas.
///
/// O arquivo sai já formatado (`dart format` não o altera); o teste
/// `test/tool/generate_fold_table_test.dart` confere que renderizar de novo
/// os dados commitados reproduz o arquivo e, com `GALLEY_UNICODE_DIR`
/// apontando para as entradas, que regenerar também reproduz.
///
/// Fica fora do pacote publicado (`.pubignore`).
library;

import 'dart:convert';
import 'dart:io';

import 'package:galley/src/features/container/data/crypto/sha1.dart';

/// Caminho do arquivo gerado, relativo à raiz do pacote.
const String foldTableOutputPath =
    'lib/src/features/reading/data/fold_table_data.dart';

/// Faixas cobertas (inclusivas): latino, grego, cirílico, as marcas do
/// hebraico (niqqud) e do árabe (harakat), as letras árabes com hamza ou
/// madda (decompostas nessas marcas: `أ` = `ا` + U+0654), latino e grego
/// estendidos, e as ligaduras latinas e formas hebraicas de apresentação.
const List<(int, int)> foldRanges = [
  (0x0000, 0x052F),
  (0x0591, 0x05C7),
  (0x0610, 0x061A),
  (0x0622, 0x0626),
  (0x064B, 0x065F),
  (0x0670, 0x0670),
  (0x06C0, 0x06C0),
  (0x06C2, 0x06C2),
  (0x06D3, 0x06D3),
  (0x06D6, 0x06ED),
  (0x1E00, 0x1FFF),
  (0xFB00, 0xFB4F),
];

/// Ligaduras da seção "sempre": expandem com qualquer opção.
const (int, int) _alwaysRange = (0xFB00, 0xFB06);

/// Letras que não perdem a marca na base: `й`/`Й` são letras distintas do
/// russo, não `и` com acento.
const Set<int> _baseExceptions = {0x0419, 0x0439};

bool _inRanges(int cp) {
  for (final (lo, hi) in foldRanges) {
    if (cp >= lo && cp <= hi) return true;
  }
  return false;
}

List<int> _hexList(String s) => [
  for (final h in s.trim().split(' '))
    if (h.isNotEmpty) int.parse(h, radix: 16),
];

/// Os dados da tabela de dobra tirados de [unicodeData] (`UnicodeData.txt`)
/// e [caseFolding] (`CaseFolding.txt`).
({String caseData, String baseData, String decompositionData}) buildFoldData(
  String unicodeData,
  String caseFolding,
) {
  final category = <int, String>{};
  final canonical = <int, List<int>>{};
  for (final line in const LineSplitter().convert(unicodeData)) {
    if (line.trim().isEmpty) continue;
    final f = line.split(';');
    final cp = int.parse(f[0], radix: 16);
    category[cp] = f[2];
    final d = f[5].trim();
    if (d.isNotEmpty && !d.startsWith('<')) canonical[cp] = _hexList(d);
  }

  final caseMap = <int, List<int>>{};
  final always = <int, List<int>>{};
  for (final raw in const LineSplitter().convert(caseFolding)) {
    final line = raw.split('#').first.trim();
    if (line.isEmpty) continue;
    final f = line.split(';');
    final status = f[1].trim();
    if (status != 'C' && status != 'F') continue;
    final cp = int.parse(f[0].trim(), radix: 16);
    if (!_inRanges(cp)) continue;
    final target = _hexList(f[2]);
    if (cp >= _alwaysRange.$1 && cp <= _alwaysRange.$2) {
      always[cp] = target;
    } else {
      caseMap[cp] = target;
    }
  }

  List<int> full(int cp) {
    final d = canonical[cp];
    if (d == null) return [cp];
    return [for (final u in d) ...full(u)];
  }

  bool isMn(int cp) => category[cp] == 'Mn';

  final decomposition = <int, List<int>>{};
  final base = <int, List<int>>{};
  final candidates = {...category.keys, ...canonical.keys}.where(_inRanges);
  for (final cp in candidates) {
    if (isMn(cp)) {
      base[cp] = const [];
    }
    if (canonical.containsKey(cp)) {
      final d = full(cp);
      decomposition[cp] = d;
      if (!isMn(cp) && !_baseExceptions.contains(cp) && d.skip(1).every(isMn)) {
        base[cp] = [d.first];
      }
    }
  }

  _checkCaseClosure(caseMap, base, decomposition);
  _checkDecompositionCoverage(canonical, full, base);

  return (
    caseData: '${_encode(caseMap)}\u0000${_encode(always)}',
    baseData: _encode(base),
    decompositionData: _encode(decomposition),
  );
}

/// A consulta aplica a caixa ao resultado do primeiro passo (base ou
/// decomposição) sem repetir esse passo: o alvo de uma dobra de caixa tem de
/// já estar na forma do primeiro passo. Falha se o Unicode quebrar isso.
void _checkCaseClosure(
  Map<int, List<int>> caseMap,
  Map<int, List<int>> base,
  Map<int, List<int>> decomposition,
) {
  for (final step in [base, decomposition]) {
    final after = <int>{};
    for (final cp in {...caseMap.keys, ...step.keys}) {
      after.addAll(step[cp] ?? [cp]);
    }
    for (final u in after) {
      for (final t in caseMap[u] ?? const <int>[]) {
        final again = step[t];
        if (again != null && !(again.length == 1 && again.first == t)) {
          throw StateError(
            'alvo de caixa U+${_hex(t)} (de U+${_hex(u)}) muda no primeiro '
            'passo',
          );
        }
      }
    }
  }
}

/// Dentro do alcance da consulta (U+0000–U+1FFF e U+FB00–U+FB4F), todo
/// caractere cuja decomposição leva uma marca removida tem de estar nas
/// faixas; senão o NFD perderia a marca e o NFC não (ex.: `أ` fora e
/// U+0654 dentro). Falha se uma faixa deixar um desses de fora.
void _checkDecompositionCoverage(
  Map<int, List<int>> canonical,
  List<int> Function(int) full,
  Map<int, List<int>> base,
) {
  final removed = {
    for (final MapEntry(:key, :value) in base.entries)
      if (value.isEmpty) key,
  };
  for (final cp in canonical.keys) {
    final inLookup = cp < 0x2000 || (cp >= 0xFB00 && cp <= 0xFB4F);
    if (!inLookup || _inRanges(cp)) continue;
    if (full(cp).any(removed.contains)) {
      throw StateError(
        'U+${_hex(cp)} decompõe numa marca removida e está fora das faixas',
      );
    }
  }
}

String _hex(int cp) => cp.toRadixString(16).toUpperCase().padLeft(4, '0');

String _encode(Map<int, List<int>> records) {
  final out = StringBuffer();
  for (final cp in records.keys.toList()..sort()) {
    final units = records[cp]!;
    if (cp > 0xFFFF || units.any((u) => u > 0xFFFF) || units.length > 9) {
      throw StateError('registro fora do formato: U+${_hex(cp)}');
    }
    out
      ..writeCharCode(cp)
      ..writeCharCode(0x30 + units.length);
    units.forEach(out.writeCharCode);
  }
  return out.toString();
}

/// Unidade que vai crua no literal: ASCII imprimível e as letras do latino,
/// grego e cirílico (sem as marcas combinantes); o resto vai como escape.
bool _rawInLiteral(int u) =>
    (u >= 0x20 && u <= 0x7E && u != 0x27 && u != 0x5C && u != 0x24) ||
    (u >= 0xC0 && u <= 0x2AF && u != 0xD7 && u != 0xF7) ||
    (u >= 0x370 && u <= 0x482) ||
    (u >= 0x48A && u <= 0x52F) ||
    (u >= 0x1E00 && u <= 0x1FFF);

String _escape(int u) {
  if (_rawInLiteral(u)) return String.fromCharCode(u);
  switch (u) {
    case 0x27:
      return r"\'";
    case 0x5C:
      return r'\\';
    case 0x24:
      return r'\$';
  }
  final hex = u.toRadixString(16).toUpperCase();
  return u < 0x100 ? '\\x${hex.padLeft(2, '0')}' : '\\u${hex.padLeft(4, '0')}';
}

/// Colunas de conteúdo por linha do literal (80 − recuo de 4 − aspas).
const int _literalWidth = 74;

String _literal(String data) {
  if (data.isEmpty) return "    ''";
  final lines = <String>[];
  var line = StringBuffer();
  var width = 0;
  for (final u in data.codeUnits) {
    final piece = _escape(u);
    if (width + piece.length > _literalWidth) {
      lines.add("    '$line'");
      line = StringBuffer();
      width = 0;
    }
    line.write(piece);
    width += piece.length;
  }
  lines.add("    '$line'");
  return lines.join('\n');
}

/// O arquivo Dart com os dados [data], já no formato do `dart format`.
String renderFoldTableFile({
  required String unicodeVersion,
  required String unicodeDataSha1,
  required String caseFoldingSha1,
  required ({String caseData, String baseData, String decompositionData}) data,
}) {
  return '// GERADO por tool/unicode_fold/generate_fold_table.dart — não '
      'editar.\n'
      '// Unicode $unicodeVersion; SHA-1 das entradas: '
      'UnicodeData.txt $unicodeDataSha1, CaseFolding.txt $caseFoldingSha1.\n'
      '\n'
      '/// Dados da tabela de dobra de caixa e de acentos da busca (formato na\n'
      '/// doc de [FoldTable]), gerados do Unicode $unicodeVersion.\n'
      'library;\n'
      '\n'
      "import '../domain/text_fold.dart';\n"
      '\n'
      '/// Dobra de caixa (C + F) e, depois de U+0000, a seção "sempre" (as\n'
      '/// ligaduras U+FB00–U+FB06).\n'
      'const String kCaseFoldData =\n'
      '${_literal(data.caseData)};\n'
      '\n'
      '/// Letra base sem marcas; marca `Mn` removida.\n'
      'const String kBaseFoldData =\n'
      '${_literal(data.baseData)};\n'
      '\n'
      '/// Decomposição canônica completa.\n'
      'const String kDecompositionData =\n'
      '${_literal(data.decompositionData)};\n'
      '\n'
      '/// A tabela de dobra gerada.\n'
      'final FoldTable kFoldTable = FoldTable.decode(\n'
      '  kCaseFoldData,\n'
      '  kBaseFoldData,\n'
      '  kDecompositionData,\n'
      ');\n';
}

String _sha1Hex(String text) => [
  for (final b in sha1(utf8.encode(text))) b.toRadixString(16).padLeft(2, '0'),
].join();

/// O arquivo gerado das entradas [unicodeData] e [caseFolding] (texto
/// integral dos arquivos do Unicode; a versão vem do cabeçalho do
/// `CaseFolding.txt`).
String generateFoldTableFile(String unicodeData, String caseFolding) {
  final version = RegExp(r'^# CaseFolding-(\d+\.\d+\.\d+)\.txt')
      .firstMatch(caseFolding);
  if (version == null) {
    throw const FormatException('CaseFolding.txt sem a versão no cabeçalho');
  }
  return renderFoldTableFile(
    unicodeVersion: version[1]!,
    unicodeDataSha1: _sha1Hex(unicodeData),
    caseFoldingSha1: _sha1Hex(caseFolding),
    data: buildFoldData(unicodeData, caseFolding),
  );
}

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln(
      'uso: dart run tool/unicode_fold/generate_fold_table.dart <dir>',
    );
    exitCode = 64;
    return;
  }
  final dir = args.single;
  final ud = File('$dir/UnicodeData.txt').readAsStringSync();
  final cf = File('$dir/CaseFolding.txt').readAsStringSync();
  final out = File(foldTableOutputPath)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(generateFoldTableFile(ud, cf));
  stdout.writeln('${out.path}: ${out.lengthSync()} bytes');
}
