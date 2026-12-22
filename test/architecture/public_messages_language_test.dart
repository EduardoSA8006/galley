// O app recebe `GalleyException.message`, `Diagnostic.message`, a
// `FormatException` dos `fromJson` públicos e o `ArgumentError`/`RangeError`
// dos métodos públicos: esses textos saem em inglês, a língua da
// documentação do pacote. A varredura olha todo literal de `lib/` e deixa de
// fora só o que não chega ao app como mensagem: `assert`, `StateError`
// (invariante interna), `toString()` e os arquivos de [_allowedFiles].
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Arquivos cujo português é dado ou não é mensagem, com o motivo.
const Map<String, String> _allowedFiles = {
  'lib/src/core/licenses/third_party_notices.dart': 'nomes próprios',
  'lib/src/features/container/data/zip/cp437.dart': 'tabela',
  'lib/src/features/container/domain/metadata/language_tables.dart': 'tabela',
  'lib/src/features/reading/data/fold_table_data.dart': 'tabela',
  'lib/src/features/layout/domain/estimate.dart': 'pangramas de calibração',
  'lib/src/features/layout/domain/conservation.dart': 'só testes e benchmark',
  'lib/src/features/reader/presentation/painting/unavailable_block.dart':
      'texto do aviso, escolhido pelo idioma do app',
  'lib/src/features/layout/domain/fake_text_measurer.dart': 'só testes',
  'lib/src/features/reading/domain/sentences.dart': 'abreviações',
  'lib/src/features/reading/domain/page_semantics.dart':
      'textConserved: só testes e benchmark',
};

/// Chamadas cujo texto não é mensagem pública.
/// `RegExp` é padrão de casamento de dados do livro, não mensagem.
const Set<String> _internalCalls = {'assert', 'StateError', 'RegExp'};

/// Endereços não são texto: o `.com` deles não é a preposição.
final RegExp _url = RegExp(r'https?://\S+');

/// Acento, ou palavra portuguesa que não existe em inglês.
final RegExp _portuguese = RegExp(
  '[áàâãéêíóôõúçÁÀÂÃÉÊÍÓÔÕÚÇ]|'
  r'\b(sem|deve|livro|esperado|falhou|falha|foi|para|uma|fora|maior|menor|'
  r'com|dentro|ausente|obrigatório|leitura|nenhum|nenhuma|capa|arquivo|'
  r'linha|tabela|caixa|margem|elemento|mais|tipo|usando|recurso|entrada|'
  r'ignorado|ignorada|pedido|prazo|cache de|erro|nome|valor|campo|veio|'
  r'malformad[oa]|lid[oa]|pelo|pela|vale|inesperado|repetid[oa]|duplicad[oa]|'
  r'ultrapassam?|truncad[oa]|inexistente|inconsistente|declara|fechad[oa]|'
  r'cortad[oa]|recortad[oa]|descartad[oa]|pulad[oa]|ficar|caiu|imagem|alvo|'
  r'fatia|metadados|linhas|faixas|estilo|registro|numa)\b',
  caseSensitive: false,
);

/// Um literal de [source]: o texto (sem as interpolações), a linha e as
/// chamadas abertas em volta dele, da mais externa à mais interna.
typedef _Literal = ({String text, int line, List<String> calls});

/// Os literais de texto de [source], sem os dos comentários. Uma
/// interpolação `${...}` é lida como código: os literais dela saem à parte.
List<_Literal> _literals(String source) {
  final out = <_Literal>[];
  // Um `(`, `{` ou `[` aberto: o nome antes do `(`, ou `''`.
  final open = <String>[];
  final name = RegExp(r'([A-Za-z_$][\w$]*)(?:<[^<>()]*>)?\s*$');
  var i = 0;
  var line = 1;

  late void Function(int depth) code;

  void string(bool raw) {
    final quote = source[i];
    final triple = source.startsWith(quote * 3, i);
    final end = triple ? quote * 3 : quote;
    final text = StringBuffer();
    final at = line;
    i += end.length;
    while (i < source.length && !source.startsWith(end, i)) {
      final c = source[i];
      if (c == '\n') line++;
      if (!raw && c == r'\') {
        i += 2;
        continue;
      }
      if (!raw && source.startsWith(r'${', i)) {
        i += 2;
        code(open.length);
        i++; // o `}`
        text.write(' ');
        continue;
      }
      text.write(c);
      i++;
    }
    i += end.length;
    out.add((text: text.toString(), line: at, calls: List.of(open)));
  }

  code = (depth) {
    while (i < source.length) {
      final c = source[i];
      if (c == '\n') line++;
      if (source.startsWith('//', i)) {
        while (i < source.length && source[i] != '\n') {
          i++;
        }
        continue;
      }
      if (source.startsWith('/*', i)) {
        final end = source.indexOf('*/', i + 2);
        line += '\n'.allMatches(source.substring(i, end)).length;
        i = end + 2;
        continue;
      }
      if (c == "'" || c == '"') {
        final raw =
            i > 0 &&
            source[i - 1] == 'r' &&
            (i < 2 || !RegExp(r'\w').hasMatch(source[i - 2]));
        string(raw);
        continue;
      }
      if (c == '(' || c == '[' || c == '{') {
        final before = source.substring(i < 80 ? 0 : i - 80, i);
        open.add(c == '(' ? name.firstMatch(before)?.group(1) ?? '' : '');
      } else if (c == ')' || c == ']' || c == '}') {
        if (c == '}' && open.length == depth && depth >= 0) return;
        if (open.isNotEmpty) open.removeLast();
      }
      i++;
    }
  };
  code(-1);
  return out;
}

/// As linhas do corpo dos `toString()` de [source].
Set<int> _toStringLines(String source) {
  final out = <int>{};
  for (final m in RegExp(r'String toString\(\)').allMatches(source)) {
    // Até o fim do membro: uma linha em branco ou um `}` de classe.
    final end = source.indexOf(RegExp(r'\n\s*\n|\n\}'), m.end);
    final first = '\n'.allMatches(source.substring(0, m.start)).length + 1;
    final last =
        '\n'
            .allMatches(source.substring(0, end < 0 ? source.length : end))
            .length +
        1;
    for (var l = first; l <= last; l++) {
      out.add(l);
    }
  }
  return out;
}

/// As mensagens em português de [source] que chegam ao app.
List<String> _publicPortuguese(String path, String source) {
  final skip = _toStringLines(source);
  return [
    for (final l in _literals(source))
      if (_portuguese.hasMatch(l.text.replaceAll(_url, '')) &&
          !l.calls.any(_internalCalls.contains) &&
          !skip.contains(l.line))
        "$path:${l.line}: '${l.text}'",
  ];
}

void main() {
  test('controle: a varredura separa mensagem, comentário e interno', () {
    const source = r'''
// 'não é mensagem'
void f() {
  throw NotAnEpubException('Arquivo mimetype ausente.');
  sink.report(Diagnostic(message: "a ${x('página')} b"));
  report('NCX malformado: x');
  final capa = RegExp('capa|portada');
  const ns = 'http://ns.adobe.com/pdf/enc#RC';
  report('O container declara 2 rootfiles.');
  assert(a, 'não chega');
  throw StateError('já usado');
  throw const NotAnEpubException('The mimetype entry is missing.');
}
  @override
  String toString() =>
      'Item(página $x)';
''';
    expect(_publicPortuguese('f.dart', source), [
      "f.dart:3: 'Arquivo mimetype ausente.'",
      "f.dart:4: 'página'",
      "f.dart:5: 'NCX malformado: x'",
      "f.dart:8: 'O container declara 2 rootfiles.'",
    ]);
  });

  test('as exceções com texto fixo falam inglês', () {
    final file = File('lib/src/core/errors/galley_exception.dart');
    expect(_publicPortuguese(file.path, file.readAsStringSync()), isEmpty);
  });

  test('nenhuma mensagem que chega ao app está em português', () {
    final found = <String>[];
    final files =
        Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    expect(files, isNotEmpty);
    for (final f in files) {
      if (_allowedFiles.containsKey(f.path)) continue;
      found.addAll(_publicPortuguese(f.path, f.readAsStringSync()));
    }
    expect(
      found,
      isEmpty,
      reason: '${found.length} mensagens em português:\n${found.join('\n')}',
    );
  });
}
