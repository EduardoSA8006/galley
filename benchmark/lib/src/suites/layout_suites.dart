// ignore_for_file: implementation_imports, invalid_use_of_internal_member

import 'dart:convert';
import 'dart:typed_data';

import 'package:galley/src/engine.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/data/image_header.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/matched_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

import '../bench.dart';
import '../corpus/handmade.dart';
import 'document_suites.dart';
import 'style_suites.dart';

// Estas suítes só usam o medidor falso (Dart puro): nada aqui importa os
// arquivos `data/flutter_*` do layout, que arrastam `dart:ui` (o
// `dart compile exe` do bench_runner não os compila). O verificador de
// conservação (`conservation.dart`, `@internal`) também fica de fora: a
// conservação é conferida pelos testes do pacote, não pelo benchmark.

/// Página dos benchmarks de layout (a mesma dos testes: 448 × 624).
const LayoutConfig _config = LayoutConfig(
  viewportWidth: 448,
  viewportHeight: 624,
);

/// A mesma tela em rolagem contínua (`layout/scroll-*`).
const LayoutConfig _scrollConfig = LayoutConfig(
  viewportWidth: 448,
  viewportHeight: 624,
  mode: ReadingMode.scroll,
);

/// Ambiente de estilo da página de [_config].
const StyleEnvironment _env = StyleEnvironment(pageWidth: 448, pageHeight: 624);

/// Orçamento (µs) de um passo que não deve parar por tempo: o paginador é
/// levado ao fim num só passo por capítulo.
const int _unboundedBudgetMicros = 1 << 30;

/// Passo do `layout/steps-4ms`.
const int _stepBudgetMicros = 4000;

/// Custo simulado por unidade UTF-16 no `layout/steps-4ms`.
const double _stepMicrosPerChar = 0.05;

/// Parágrafos (ou itens) dos `layout/scroll-*`.
const int kScrollParagraphs = 800;

/// Parágrafos do `layout/fragment-many-breaks`.
const int kManyBreaksParagraphs = 2000;

/// Tamanho do capítulo do `layout/chapter-large-256kib`.
const int kChapterBytes = 256 * 1024;

/// Tamanho do capítulo do `layout/repaginate-font-size`.
const int kRepaginateBytes = 96 * 1024;

/// Tamanho do capítulo do `layout/steps-4ms`.
const int kStepsBytes = 256 * 1024;

/// Tabelas do `layout/tables-many`.
const int kManyTables = 200;

/// Linhas e colunas da tabela do `layout/table-large`.
const int kTableRows = 300;

/// Colunas da tabela do `layout/table-large`.
const int kTableColumns = 8;

/// Tamanho do texto do `layout/hyphenate-long-text`.
const int kHyphenateBytes = 192 * 1024;

/// Caminho da folha ligada pelo XHTML sintético.
const String _sheetPath = 'OEBPS/estilo.css';

const String _sheetLink = '<link rel="stylesheet" href="estilo.css"/>';

/// Repetições da paginação do spine por livro, para o ciclo cair em
/// 10–50 ms (calibradas em ~30 ms nativos).
/// Repetições de um livro novo, ainda sem calibração.
const int _defaultSpineRepeats = 100;

const Map<String, int> _spineRepeats = {
  'typography': 110,
  'publisher-css': 185,
  'tables': 110,
  'notes': 230,
  'images': 230,
  'cjk': 300,
  'rtl-bidi': 215,
  'fonts-idpf': 680,
  'fonts-adobe': 710,
  'epub2-ncx': 450,
};

/// Um capítulo pronto para o paginador.
typedef StyledChapterFixture = ({
  ParsedDocument document,
  MatchedDocument matched,
  StyledDocument styled,
});

BookStyleContext _context(Map<String, Uint8List> resources, String key) =>
    BookStyleContext(resolve: (p) => resources[p], bookKey: key);

StyledDocument _checkedStyled(StyledDocument s) {
  if (s.internalError != null) {
    throw StateError('erro interno no estilo: ${s.internalError}');
  }
  return s;
}

StyledChapterFixture _styleBytes(
  Uint8List xhtml, {
  Map<String, Uint8List> resources = const {},
  String path = 'OEBPS/grande.xhtml',
  String key = 'layout',
  bool hideNotes = false,
}) {
  final document = parseDocumentBytes(xhtml, path: path);
  final matched = matchDocument(
    _context(resources, key),
    document,
    _env,
    // O caminho da produção: as notas de rodapé referidas saem do fluxo.
    hiddenNodes: hideNotes
        ? linkPass(document.tree, path: path).hiddenNotes
        : null,
  );
  if (matched.internalError != null) {
    throw StateError('erro interno no casamento: ${matched.internalError}');
  }
  return (
    document: document,
    matched: matched,
    styled: _checkedStyled(restyle(matched, ReaderPreferences.none)),
  );
}

/// Capítulo de [bytes] com a folha da editora.
StyledChapterFixture largeStyledChapter(int bytes) => _styleBytes(
  buildLargeXhtml(bytes, head: _sheetLink),
  resources: {_sheetPath: Uint8List.fromList(utf8.encode(buildPublisherCss()))},
);

Uint8List _page(String body, {String css = ''}) => Uint8List.fromList(
  utf8.encode(
    '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE html>\n'
    '<html xmlns="http://www.w3.org/1999/xhtml" lang="pt-BR"><head>'
    '<title>Layout</title><style>$css</style></head><body>$body</body></html>',
  ),
);

/// Paginador de [chapters] com o medidor falso e o relógio [clock].
BookPaginator _paginator(
  List<StyledChapterFixture> chapters,
  FakeTextMeasurer measurer,
  FakeClock clock, {
  Map<String, Uint8List> resources = const {},
  LayoutConfig config = _config,
}) => BookPaginator(
  chapterCount: chapters.length,
  provider: _provider(chapters),
  measurer: measurer,
  config: config,
  resources: (p) async => resources[p],
  imageSizes: resolveImageSizes,
  clock: clock,
);

ChapterProvider _provider(List<StyledChapterFixture> chapters) =>
    (i) async => ChapterInput(
      document: chapters[i].document,
      styled: chapters[i].styled,
    );

const DocumentPosition _origin = DocumentPosition(0, 0, 0);

/// Leva [paginator] até `complete` em passos de [budgetMicros].
Future<void> _runToEnd(BookPaginator paginator, int budgetMicros) async {
  var steps = 0;
  while (true) {
    final r = await paginator.step(target: _origin, budgetMicros: budgetMicros);
    if (r == LayoutStep.complete) break;
    // Cada passo avança; o teto evita laço infinito num defeito do paginador.
    if (++steps > 10000000) throw StateError('a paginação não termina');
  }
}

/// Soma de páginas, passos que estouraram o orçamento, itens de pintura e
/// linhas do livro já paginado por [paginator].
Future<int> _checksum(BookPaginator paginator) async {
  if (paginator.index.length == 0) {
    throw StateError('o livro não paginou nenhuma página');
  }
  var sum = paginator.index.length * 7 + paginator.budgetOverruns * 1009;
  for (var n = 0; n < paginator.index.length; n++) {
    final content = await paginator.page(n);
    for (final item in content.items) {
      // Só o que pinta: a região de tabela marca um lugar.
      if (item is TableRegionItem) continue;
      sum++;
      if (item is TextLinesItem) sum += item.lineCount;
    }
  }
  return sum;
}

/// Paginação completa de [chapters] com o medidor falso; devolve a soma de
/// páginas, linhas e itens de pintura (e, com [countOverruns], os passos
/// que estouraram o orçamento).
///
/// O relógio é sempre um [FakeClock] (nunca o cronômetro real): o orçamento
/// de tempo não influi no resultado, que é determinístico.
Future<int> _paginate(
  List<StyledChapterFixture> chapters, {
  Map<String, Uint8List> resources = const {},
  int budgetMicros = _unboundedBudgetMicros,
  double microsPerChar = 0,
}) async {
  final clock = FakeClock();
  final paginator = _paginator(
    chapters,
    FakeTextMeasurer(clock: clock, microsPerChar: microsPerChar),
    clock,
    resources: resources,
  );
  await _runToEnd(paginator, budgetMicros);
  return _checksum(paginator);
}

/// O capítulo de [bytes] em 16 px e em 20 px (preferência de fonte 1,25).
({StyledChapterFixture normal, StyledChapterFixture big}) _repaginateInput(
  int bytes,
) {
  final normal = largeStyledChapter(bytes);
  final big = (
    document: normal.document,
    matched: normal.matched,
    styled: _checkedStyled(
      restyle(
        normal.matched,
        const ReaderPreferences(fontSize: Preference(1.25)),
      ),
    ),
  );
  return (normal: normal, big: big);
}

/// Um ciclo do `layout/repaginate-font-size` num só [BookPaginator]: pagina
/// em 16 px, troca para 20 px por `reconfigure` (provedor com o estilo
/// novo), pagina até o fim, volta a 16 px (do cache por capítulo) e pagina
/// de novo. Devolve a soma dos checksums das três fases; [pages] recebe as
/// páginas de cada fase e [measuredOnReturn] as medições da volta.
Future<int> _repaginate(
  StyledChapterFixture normal,
  StyledChapterFixture big, {
  List<int>? pages,
  void Function(int calls)? measuredOnReturn,
}) async {
  final clock = FakeClock();
  final measurer = FakeTextMeasurer(clock: clock);
  final paginator = _paginator([normal], measurer, clock);
  await _runToEnd(paginator, _unboundedBudgetMicros);
  var sum = await _checksum(paginator);
  pages?.add(paginator.index.length);
  for (final (i, chapter) in [big, normal].indexed) {
    final before = measurer.layoutCalls + measurer.relayoutCalls;
    await paginator.reconfigureNow(
      provider: _provider([chapter]),
      keep: _origin,
    );
    await _runToEnd(paginator, _unboundedBudgetMicros);
    if (i == 1) {
      measuredOnReturn?.call(
        measurer.layoutCalls + measurer.relayoutCalls - before,
      );
    }
    sum = sum * 31 + await _checksum(paginator);
    pages?.add(paginator.index.length);
  }
  return sum;
}

/// Páginas das três fases do `layout/repaginate-font-size` (16 → 20 → 16
/// px) pelo `reconfigure` ([reconfigured]) e por paginadores novos
/// ([fresh]), e as medições da volta a 16 px ([measuredOnReturn]). Para os
/// testes do benchmark.
Future<({List<int> reconfigured, List<int> fresh, int measuredOnReturn})>
repaginateFontSizePages({int bytes = kRepaginateBytes}) async {
  final input = _repaginateInput(bytes);
  final reconfigured = <int>[];
  var measured = -1;
  await _repaginate(
    input.normal,
    input.big,
    pages: reconfigured,
    measuredOnReturn: (n) => measured = n,
  );
  final fresh = <int>[];
  for (final chapter in [input.normal, input.big, input.normal]) {
    final clock = FakeClock();
    final paginator = _paginator([chapter], FakeTextMeasurer(), clock);
    await _runToEnd(paginator, _unboundedBudgetMicros);
    fresh.add(paginator.index.length);
  }
  return (reconfigured: reconfigured, fresh: fresh, measuredOnReturn: measured);
}

String _breakHeadings(int i) => i % 25 == 0 ? '<h2>Título $i</h2>' : '';

/// 2.000 parágrafos curtos com `break-before` alternado (`page`, `avoid`,
/// `auto`), títulos e `orphans/widows: 3`.
Uint8List buildManyBreaksXhtml() {
  const breaks = <String>['page', 'avoid', 'auto', 'column'];
  final b = StringBuffer();
  for (var i = 0; i < kManyBreaksParagraphs; i++) {
    b.write(
      '${_breakHeadings(i)}<p style="break-before:${breaks[i % 4]}">'
      'Parágrafo curto número $i, com algumas palavras para ocupar duas ou '
      'três linhas na página de leitura e testar órfãs e viúvas.</p>',
    );
  }
  return _page(
    b.toString(),
    css:
        'body{margin:0} p{margin:0 0 0.5em;orphans:3;widows:3} '
        'h2{break-after:avoid;margin:1em 0 0.5em}',
  );
}

/// Tabela de [kTableRows] × [kTableColumns] com `colspan`.
Uint8List buildLargeTableXhtml() {
  final b = StringBuffer('<table class="t"><tbody>');
  for (var r = 0; r < kTableRows; r++) {
    b.write('<tr>');
    if (r % 7 == 3) {
      b.write('<td colspan="3">mescla $r</td>');
      for (var c = 3; c < kTableColumns; c++) {
        b.write('<td>${r * c}</td>');
      }
    } else {
      for (var c = 0; c < kTableColumns; c++) {
        b.write('<td>L$r C$c ${r * 31 + c}</td>');
      }
    }
    b.write('</tr>');
  }
  b.write('</tbody></table>');
  return _page(
    b.toString(),
    css:
        'body{margin:0} table.t{border-collapse:collapse;width:100%} '
        'td{padding:2px 4px;border:1px solid #888}',
  );
}

/// [kManyTables] tabelas de 8 × 5 sem nenhuma largura declarada, com 12 a 40
/// caracteres por célula: um capítulo dominado por tabelas comuns.
Uint8List buildManyTablesXhtml() {
  const words = 'medida valor coluna região norte leste total parcial ';
  final b = StringBuffer();
  for (var t = 0; t < kManyTables; t++) {
    b.write('<table><tbody>');
    for (var r = 0; r < 8; r++) {
      b.write('<tr>');
      for (var c = 0; c < 5; c++) {
        final k = t * 40 + r * 5 + c;
        final from = k % 9;
        b.write('<td>${words.substring(from, from + 12 + k * 7 % 29)}</td>');
      }
      b.write('</tr>');
    }
    b.write('</tbody></table>');
  }
  return _page(
    b.toString(),
    css: 'body{margin:0} table{margin:0 0 1em} td{padding:2px 4px}',
  );
}

/// O que há num capítulo de `layout/scroll-*` ([buildScrollXhtml]).
enum ScrollContent {
  /// Só parágrafos.
  paragraphs,

  /// Uma lista, um parágrafo por item.
  list,

  /// Parágrafos com um float a cada 10 e uma tabela pequena a cada 40.
  floats,
}

/// XHTML de um capítulo com [kScrollParagraphs] parágrafos de 20 a 36
/// palavras.
Uint8List buildScrollXhtml(ScrollContent content) {
  final b = StringBuffer();
  final list = content == ScrollContent.list;
  if (list) b.write('<ol>');
  for (var i = 0; i < kScrollParagraphs; i++) {
    if (content == ScrollContent.floats) {
      if (i % 10 == 0) {
        b.write('<div class="f"><p>nota lateral $i com algum texto</p></div>');
      }
      if (i % 40 == 20) {
        b.write('<table>');
        for (var r = 0; r < 4; r++) {
          b.write('<tr><td>linha $r</td><td>valor ${i * r}</td></tr>');
        }
        b.write('</table>');
      }
    }
    b.write(list ? '<li>' : '<p>');
    for (var w = 0; w < 20 + i % 17; w++) {
      if (w > 0) b.write(' ');
      b.write('palavra${(i * 31 + w * 7) % 97}');
    }
    b.write(list ? '</li>' : '</p>');
  }
  if (list) b.write('</ol>');
  return _page(
    b.toString(),
    css:
        'body{margin:0} p,li{margin:0 0 8px} '
        '.f{float:left;width:30%;border:1px solid}',
  );
}

/// Rolagem de [chapter] em passos de 4 ms simulados: até o capítulo
/// completar ou, com [firstWindow], até `LayoutStep.targetReady` no começo
/// (as faixas da primeira tela).
Future<int> _scroll(
  StyledChapterFixture chapter, {
  bool firstWindow = false,
}) async {
  final clock = FakeClock();
  final paginator = _paginator(
    [chapter],
    FakeTextMeasurer(clock: clock, microsPerChar: _stepMicrosPerChar),
    clock,
    config: _scrollConfig,
  );
  if (!firstWindow) {
    await _runToEnd(paginator, _stepBudgetMicros);
    return _checksum(paginator);
  }
  while (await paginator.step(
        target: _origin,
        budgetMicros: _stepBudgetMicros,
      ) ==
      LayoutStep.progressed) {}
  // Só a primeira faixa: quantas ficam prontas até aqui não é parte da conta.
  return (await paginator.page(0)).items.length;
}

/// Texto de pelo menos [targetBytes] bytes, em parágrafos alternando pt e en.
List<(String, String)> buildHyphenationText(int targetBytes) {
  const pt =
      'A impressionantemente extraordinária responsabilidade administrativa '
      'determinou que os desenvolvedores reconsiderassem completamente as '
      'recomendações tipográficas internacionais anteriormente aprovadas. ';
  const en =
      'The extraordinarily comprehensive internationalization requirements '
      'necessitated understanding characteristically uncompromising '
      'typographical considerations throughout the documentation. ';
  final out = <(String, String)>[];
  var bytes = 0;
  var i = 0;
  while (bytes < targetBytes) {
    final unit = i.isEven ? pt : en;
    final text = unit * 6;
    out.add((i.isEven ? 'pt' : 'en', text));
    bytes += utf8.encode(text).length;
    i++;
  }
  return out;
}

/// Capítulos estilizados do spine de `hm/<name>` e os recursos (imagens).
Future<
  ({List<StyledChapterFixture> chapters, Map<String, Uint8List> resources})
>
_spineInput(String name) async {
  final corpus = await buildHandmadeCorpus();
  final book = await EpubBook.fromBytes(corpus['hm/$name']!);
  try {
    final resources = <String, Uint8List>{
      for (final item in book.manifest.values)
        if (item.mediaType != 'application/xhtml+xml')
          item.path: await book.resource(item.path),
    };
    final chapters = <StyledChapterFixture>[];
    for (final item in book.spine.items) {
      chapters.add(
        _styleBytes(
          await book.resource(item.item.path),
          resources: resources,
          path: item.item.path,
          key: 'hm/$name',
          hideNotes: true,
        ),
      );
    }
    return (chapters: chapters, resources: resources);
  } finally {
    await book.close();
  }
}

/// Id do `layout/spine-hm-*` do livro [name].
String _spineId(String name) =>
    name == 'notes' ? 'layout/spine-hm-notes-v2' : 'layout/spine-hm-$name';

/// Benchmarks de layout com o medidor falso: paginação de capítulo grande,
/// repaginação com outra fonte, fragmentação, tabela, hifenização, o spine
/// dos livros `hm/*` e a paginação em passos de 4 ms.
List<Bench> layoutBenches() => <Bench>[
  PreparedBench('layout/chapter-large-256kib', () async {
    final chapter = largeStyledChapter(kChapterBytes);
    return () => _paginate([chapter]);
  }),
  // O mesmo capítulo em 16, 20 e 16 px (preferência de fonte 1,25) num só
  // paginador, trocando o estilo por `reconfigure`: a repaginação depois de
  // uma troca de tamanho (descarte da janela, cache por capítulo).
  PreparedBench('layout/repaginate-font-size', () async {
    final input = _repaginateInput(kRepaginateBytes);
    return () => _repaginate(input.normal, input.big);
  }),
  PreparedBench('layout/fragment-many-breaks', () async {
    final chapter = _styleBytes(buildManyBreaksXhtml());
    return () => _paginate([chapter]);
  }),
  PreparedBench('layout/table-large', () async {
    final chapter = _styleBytes(buildLargeTableXhtml());
    return () => _paginate([chapter]);
  }),
  PreparedBench('layout/tables-many', () async {
    final chapter = _styleBytes(buildManyTablesXhtml());
    return () => _paginate([chapter]);
  }),
  PreparedBench('layout/hyphenate-long-text', () async {
    final paragraphs = buildHyphenationText(kHyphenateBytes);
    // Os padrões são montados uma vez (no primeiro pedido), fora da medição.
    final hyphenators = <String, Hyphenator>{
      'pt': HyphenationCatalog.forLanguage('pt')!,
      'en': HyphenationCatalog.forLanguage('en')!,
    };
    return () {
      var sum = 0;
      for (final (language, text) in paragraphs) {
        sum += insertSoftHyphens(text, hyphenators[language]!).length;
      }
      return sum;
    };
  }),
  for (final name in kHandmadeSpineBooks)
    // `-v2` em notes: as notas de rodapé referidas saem do fluxo (SP7,
    // Task 7), carga diferente da medida antes.
    PreparedBench(_spineId(name), () async {
      final input = await _spineInput(name);
      final repeats = _spineRepeats[name] ?? _defaultSpineRepeats;
      return () async {
        var sum = 0;
        for (var r = 0; r < repeats; r++) {
          sum += await _paginate(input.chapters, resources: input.resources);
        }
        return sum;
      };
    }),
  PreparedBench('layout/steps-4ms', () async {
    final chapter = largeStyledChapter(kStepsBytes);
    return () => _paginate(
      [chapter],
      budgetMicros: _stepBudgetMicros,
      microsPerChar: _stepMicrosPerChar,
    );
  }),
  for (final (name, content) in const [
    ('chapter', ScrollContent.paragraphs),
    ('list', ScrollContent.list),
    ('floats', ScrollContent.floats),
  ])
    PreparedBench('layout/scroll-$name-$kScrollParagraphs', () async {
      final chapter = _styleBytes(buildScrollXhtml(content));
      return () => _scroll(chapter);
    }),
  PreparedBench('layout/scroll-first-window', () async {
    final chapter = _styleBytes(buildScrollXhtml(ScrollContent.paragraphs));
    return () => _scroll(chapter, firstWindow: true);
  }),
];
