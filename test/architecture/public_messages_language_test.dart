// O app recebe `GalleyException.message`, `Diagnostic.message`, a
// `FormatException` dos `fromJson` públicos e o `ArgumentError`/`RangeError`
// dos métodos públicos: esses textos saem em inglês, a língua da
// documentação do pacote. A varredura olha todo literal de `lib/` e deixa de
// fora só o que não chega ao app como mensagem: `assert`, `toString()`, os
// `StateError` internos de [_internalStateErrors] e os de [_allowedFiles].
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Arquivos cujo português é dado ou não é mensagem, com o motivo.
const Map<String, String> _allowedFiles = {
  'lib/src/core/licenses/third_party_notices.dart': 'nomes próprios',
  'lib/src/core/xml/html5_entity_table.dart': 'tabela',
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
const Set<String> _internalCalls = {'assert', 'RegExp'};

/// Arquivos cujos `StateError` são invariantes internas, que nenhum método
/// público lança, com o motivo. Fora daqui o `StateError` é mensagem.
const Map<String, String> _internalStateErrors = {
  'lib/src/features/document/domain/tree_builder.dart':
      'montagem da árvore, tipo não exportado',
  'lib/src/features/document/domain/names.dart':
      'tabela de nomes congelada, tipo não exportado',
  'lib/src/features/layout/domain/identity_ref_counts.dart':
      'contagem de referências do paginador',
  'lib/src/features/layout/domain/box_builder.dart':
      'pilha de quadros da montagem das caixas',
  'lib/src/features/layout/data/flutter_text_measurer.dart':
      'ciclo de vida do parágrafo medido, não exportado',
  'lib/src/features/reader/data/chapter_worker_protocol.dart':
      'protocolo com o worker',
  'lib/src/features/reader/data/chapter_supervisor.dart':
      'protocolo com o worker',
  'lib/src/features/reader/presentation/anchors/anchor_resolver.dart':
      'protocolo da fonte de capítulos',
  'lib/src/features/reader/presentation/painting/page_painter.dart':
      'ciclo de vida da pintura, não exportado',
  'lib/src/features/reader/presentation/page/galley_page.dart':
      'ciclo de vida do PagePictureCache, não exportado',
};

/// Endereços não são texto: o `.com` deles não é a preposição.
final RegExp _url = RegExp(r'https?://\S+');

/// Quebra de linha dentro de um literal não separa uma expressão da lista.
final RegExp _blank = RegExp(r'\s+');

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
  r'fatia|metadados|linhas|faixas|estilo|registro|numa|nada|esta|vazio|'
  r'indispon[ií]vel|inv[aá]lid[oa]|posi[cç][aã]o|capitulo|quebrado|'
  r'excedid[oa]|desconhecid[oa]|negativ[oa]|texto|leitor|'
  // Rótulos curtos e sem acento, do tipo que vem antes de uma interpolação.
  r'busca|aviso|chave|fonte|trecho|tema|voz|fala|salto|rede|indice|pagina|'
  r'abrir|ler)\b',
  caseSensitive: false,
);

/// Um literal de [source]: o texto (sem as interpolações), a linha e as
/// chamadas abertas em volta dele, da mais externa à mais interna.
typedef _Literal = ({String text, int line, List<String> calls});

/// Entre dois pedaços do mesmo literal só há branco e comentário.
final RegExp _adjacent = RegExp(r'^(?:\s|//[^\n]*\n|/\*[\s\S]*?\*/)*r?$');

/// Os literais de texto de [source], sem os dos comentários; os pedaços
/// vizinhos (`'a ' 'b'`) viram um só, na linha do primeiro. Uma
/// interpolação `${...}` é lida como código: os literais dela saem à parte.
List<_Literal> _literals(String source) {
  final out = <_Literal>[];
  // Um `(`, `{` ou `[` aberto: o nome antes do `(`, ou `''`.
  final open = <String>[];
  final name = RegExp(r'([A-Za-z_$][\w$]*)(?:<[^<>()]*>)?\s*$');
  var i = 0;
  var line = 1;
  // Fim do último literal em [source] e o lugar dele em [out].
  var lastEnd = -1;
  var lastAt = -1;

  late void Function(int depth) code;

  void string(bool raw) {
    final quote = source[i];
    final triple = source.startsWith(quote * 3, i);
    final end = triple ? quote * 3 : quote;
    final text = StringBuffer();
    final at = line;
    final start = i;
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
    if (lastEnd >= 0 &&
        lastEnd <= start &&
        _adjacent.hasMatch(source.substring(lastEnd, start))) {
      final head = out[lastAt];
      out[lastAt] = (
        text: '${head.text}$text',
        line: head.line,
        calls: head.calls,
      );
    } else {
      lastAt = out.length;
      out.add((text: text.toString(), line: at, calls: List.of(open)));
    }
    lastEnd = i;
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
  final internalState = _internalStateErrors.containsKey(path);
  return [
    for (final l in _literals(source))
      if (_portuguese.hasMatch(
            l.text.replaceAll(_url, '').replaceAll(_blank, ' '),
          ) &&
          !l.calls.any(_internalCalls.contains) &&
          !(internalState && l.calls.contains('StateError')) &&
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

  test('controle: frases sem acento e literais partidos em linhas', () {
    const phrases = [
      'Nada encontrado',
      'O spine esta vazio',
      r'capitulo $n indisponivel',
      'Posicao salva invalida',
      'Link quebrado',
      'Tamanho excedido',
      'Profundidade excedida',
      'Formato desconhecido',
      'negativo',
    ];
    for (final phrase in phrases) {
      expect(
        _publicPortuguese('f.dart', "report('$phrase');"),
        hasLength(1),
        reason: phrase,
      );
    }
    expect(
      _publicPortuguese('f.dart', "throw RangeError('posicao invalida');"),
      hasLength(1),
    );
    expect(
      _publicPortuguese('f.dart', "report(\n  'The cache de '\n  'x',\n);"),
      ["f.dart:2: 'The cache de x'"],
    );
    expect(
      _publicPortuguese('f.dart', "report('''The cache\nde x''');"),
      hasLength(1),
    );
  });

  test('controle: rótulo curto e sem acento antes de interpolação', () {
    for (final label in ['Busca', 'Aviso', 'Fonte', 'Voz', 'Salto', 'Trecho']) {
      expect(
        _publicPortuguese('f.dart', "report('$label: \$e');"),
        hasLength(1),
        reason: label,
      );
    }
    expect(
      _publicPortuguese('f.dart', r"report('Search failed: $e');"),
      isEmpty,
    );
  });

  test('controle: StateError só é isento nos arquivos listados', () {
    const source = "throw StateError('já usado');";
    expect(_publicPortuguese('f.dart', source), hasLength(1));
    expect(_publicPortuguese(_internalStateErrors.keys.first, source), isEmpty);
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
