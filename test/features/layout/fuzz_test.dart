// Fuzz de estilos extremos (Task 17, spec §8.11 "Robustez"): `Random(42)`,
// 1.000 documentos com valores de estilo nos extremos — `font-size` 0, 1e-9
// e 10000, `line-height` 0 e 1e6, larguras e margens negativas e enormes,
// `calc(100% - 1e9px)`, `%`/`vw`/`vh`, `text-indent: -5000px`,
// `letter-spacing: -100px`, `orphans`/`widows` 0 e 99999, bordas de 1e6 px,
// tabelas com `colspan`/`rowspan` aleatórios (inclusive 0 e 1000), floats,
// listas e imagens de 10000 × 10000 — em páginas de 1 × 1 a 400 × 576.
//
// Invariantes duras, por documento: nenhuma exceção nem
// `layout.internalError`; o fluxo termina; nenhuma coordenada NaN ou
// infinita em `PageContent` (itens, trechos de posição, recorte e linhas
// pintadas); conservação ([checkConservation]); e o mesmo capítulo no
// [BookPaginator] chega a `complete` sem erro interno. "Termina depressa"
// é conferido pelo trabalho determinístico ([CountingMeasurer]: unidades
// medidas + passos + páginas) contra um teto; o tempo de parede é só uma
// guarda frouxa de travamento (120 s por documento).
//
// Variáveis de ambiente: FUZZ_SEED (semente, padrão 42), FUZZ_DOCS
// (documentos, padrão 1000), WORK_LIMIT (teto do trabalho), FUZZ_DIR
// (grava os casos que falham), FUZZ_ONLY=<i> (só o documento i, imprime o
// fonte). No job `heavy` os 1.000 documentos rodam em 4 testes de um quarto
// cada: o teto FUZZ_CLASSIFIED vale por quarto (não pelos 1.000), e com
// FUZZ_DIR os quartos escrevem no mesmo diretório (`current.html` e
// `log.txt` se misturam). Para depurar, rode um quarto só (`--plain-name`).
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';

import '../../support/conservation.dart';
import '../../support/counting_measurer.dart';
import '../../support/layout_fixture.dart';
import '../../support/page_checks.dart';
import '../../support/synthetic_xhtml.dart';

/// Tamanhos das imagens do fuzz (a de 10000 × 10000 é a da Revisão 2).
const Map<String, ImageSize?> _sizes = {
  'OEBPS/text/a.png': ImageSize(100, 100),
  'OEBPS/text/big.png': ImageSize(10000, 10000),
  'OEBPS/text/w.png': ImageSize(4000, 20),
  'OEBPS/text/z.png': ImageSize(0, 0),
};

/// Declarações extremas sorteadas para cada elemento.
const List<String> _extremes = [
  'font-size:0',
  'font-size:1e-9px',
  'font-size:10000px',
  'font-size:10vw',
  'line-height:0',
  'line-height:1e6',
  'line-height:1e6px',
  'width:-100px',
  'width:1e9px',
  'width:0',
  'width:150%',
  'width:50vw',
  'width:calc(100% - 1e9px)',
  'width:calc(100% + 1e9px)',
  'max-width:0',
  'min-width:1e9px',
  'height:1e9px',
  'height:100vh',
  'height:0',
  'min-height:1e7px',
  'margin:-1e6px',
  'margin:1e9px',
  'margin-left:-5000px',
  'margin-top:-5000px',
  'margin-left:200vw',
  'margin-right:150%',
  'padding:1e6px',
  'padding-left:120%',
  'text-indent:-5000px',
  'text-indent:5000px',
  'text-indent:100%',
  'letter-spacing:-100px',
  'letter-spacing:1000px',
  'word-spacing:-500px',
  'word-spacing:1e6px',
  'orphans:0',
  'orphans:99999',
  'widows:0',
  'widows:99999',
  'border:1e6px solid black',
  'border-width:1e6px',
  'border-left:5000px solid',
  'border-spacing:1e6px',
  'border-collapse:collapse',
  'white-space:nowrap',
  'white-space:pre',
  'hyphens:auto',
  'text-align:justify',
  'direction:rtl',
  'float:left',
  'float:right',
  'display:inline-block',
  'display:list-item',
  'clear:both',
  'break-before:page',
  'break-inside:avoid',
  'vertical-align:1e6px',
  'vertical-align:super',
];

const List<String> _words = [
  'paralelepípedo',
  'extraordinariamente',
  'o',
  'e',
  'inconstitucionalissimamente',
  'casa',
  'de',
  'responsabilidade',
  'aaaa',
  'http://exemplo.com/um/caminho/muito/longo/sem/espacos/nenhum',
];

String _text(math.Random rnd, int n) =>
    List.generate(n, (_) => _words[rnd.nextInt(_words.length)]).join(' ');

String _style(math.Random rnd) {
  final n = rnd.nextInt(4);
  if (n == 0) return '';
  final decls = List.generate(
    n,
    (_) => _extremes[rnd.nextInt(_extremes.length)],
  );
  return ' style="${decls.join(';')}"';
}

String _span(math.Random rnd) => rnd.nextInt(3) == 0
    ? '<span${_style(rnd)}>${_text(rnd, 1 + rnd.nextInt(4))}</span>'
    : '';

String _inline(math.Random rnd) {
  final n = switch (rnd.nextInt(5)) {
    0 => 0,
    1 => 1 + rnd.nextInt(2),
    2 => _tiny ? 4 : 80 + rnd.nextInt(200),
    _ => 3 + rnd.nextInt(_tiny ? 6 : 30),
  };
  final b = StringBuffer(_text(rnd, n));
  if (rnd.nextInt(3) == 0) b.write(' ${_span(rnd)} ${_text(rnd, 3)}');
  if (rnd.nextInt(8) == 0) {
    b.write(' <img src="${_image(rnd)}"${_style(rnd)}/> ');
  }
  return b.toString();
}

String _image(math.Random rnd) =>
    const ['a.png', 'big.png', 'w.png', 'z.png'][rnd.nextInt(4)];

String _span0(math.Random rnd) =>
    rnd.nextBool() ? '0' : '${const [1, 2, 3, 7, 1000][rnd.nextInt(5)]}';

String _table(math.Random rnd, int depth) {
  final rows = 1 + rnd.nextInt(_tiny ? 2 : 6);
  final cols = 1 + rnd.nextInt(5);
  final b = StringBuffer('<table${_style(rnd)}>');
  if (rnd.nextInt(4) == 0) {
    b.write('<caption${_style(rnd)}>${_text(rnd, 3)}</caption>');
  }
  for (var r = 0; r < rows; r++) {
    b.write('<tr${rnd.nextInt(4) == 0 ? _style(rnd) : ''}>');
    for (var c = 0; c < cols; c++) {
      final rs = rnd.nextInt(5) == 0 ? ' rowspan="${_span0(rnd)}"' : '';
      final cs = rnd.nextInt(5) == 0 ? ' colspan="${_span0(rnd)}"' : '';
      final content = depth < 2 && rnd.nextInt(10) == 0
          ? _table(rnd, depth + 1)
          : _inline(rnd);
      b.write('<td$rs$cs${_style(rnd)}>$content</td>');
    }
    b.write('</tr>');
  }
  b.write('</table>');
  return b.toString();
}

String _block(math.Random rnd, int depth) {
  switch (rnd.nextInt(depth < 3 ? 9 : 6)) {
    case 0:
    case 1:
    case 2:
      return '<p${_style(rnd)}>${_inline(rnd)}</p>';
    case 3:
      return _table(rnd, 0);
    case 4:
      final tag = rnd.nextBool() ? 'ul' : 'ol';
      final items = List.generate(
        1 + rnd.nextInt(4),
        (_) => '<li${_style(rnd)}>${_inline(rnd)}</li>',
      ).join();
      return '<$tag${_style(rnd)}>$items</$tag>';
    case 5:
      return '<img src="${_image(rnd)}"${_style(rnd)}/>';
    default:
      final kids = List.generate(
        1 + rnd.nextInt(4),
        (_) => _block(rnd, depth + 1),
      ).join();
      return '<div${_style(rnd)}>$kids</div>';
  }
}

/// Um documento do fuzz: corpo e tamanho da página de conteúdo.
typedef _Doc = ({String body, double width, double height});

/// Página minúscula (1 × 1, 30 × 40): o documento é menor — numa página
/// de 1 px cada caractere de texto `nowrap`/`pre` quebrado em qualquer
/// ponto vira uma linha e cada linha uma página, e um documento grande
/// passa de 2 milhões de páginas (volume, não custo superlinear).
bool _tiny = false;

_Doc _generate(math.Random rnd) {
  final (w, h) = const [
    (400.0, 576.0),
    (400.0, 576.0),
    (250.0, 100.0),
    (30.0, 40.0),
    (1.0, 1.0),
  ][rnd.nextInt(5)];
  _tiny = h <= 40;
  final n = _tiny ? 1 + rnd.nextInt(2) : 1 + rnd.nextInt(6);
  final body = List.generate(n, (_) => _block(rnd, 0)).join();
  return (body: body, width: w, height: h);
}

/// Resultado de um documento.
final class _Result {
  final List<String> problems = [];

  /// Violações de conservação (o caso vai para a 21b se for horizontal ou
  /// de margem/recuo negativo).
  final List<String> conservation = [];
  int work = 0;
}

/// Pagina [doc] com o fluxo direto (todas as páginas e diagnósticos) e
/// confere as invariantes.
_Result _check(_Doc doc) {
  final res = _Result();
  final TestChapter c;
  try {
    c = chapter(doc.body, css: 'body{margin:0} p{margin:0}');
  } on Object catch (e) {
    res.problems.add('estilo/documento: $e');
    return res;
  }
  final measurer = CountingMeasurer();
  final sink = CollectingDiagnosticSink();
  final pages = <PageContent>[];
  final sw = Stopwatch()..start();
  var steps = 0;
  late FlowLayouter flow;
  try {
    flow = FlowLayouter(
      c.boxes(),
      c.document,
      c.styled,
      LayoutContext(
        measurer: measurer,
        fonts: const FontContext(),
        imageSizes: _sizes,
        // A base de `vw`/`vh` é a do estilo (página 448 × 624 de
        // `kLayoutTestEnvironment`): o verificador confere pelo estilo.
        viewportWidth: 448,
        viewportHeight: 624,
        sink: sink,
        bookLanguage: 'pt',
        hyphenation: HyphenationContext(HyphenationCatalog.forLanguage),
      ),
      spineIndex: 0,
      contentWidth: doc.width,
      fragmentainerHeight: doc.height,
    );
    for (;;) {
      if (sw.elapsedMilliseconds > _wallGuardMs) {
        res.problems.add('travado? > $_wallGuardMs ms (${pages.length} pp.)');
        return res;
      }
      steps++;
      final step = flow.step();
      if (step is FlowPage) pages.add(step.page);
      if (step is FlowEnd) break;
    }
  } on Object catch (e, st) {
    res.problems.add(
      'exceção $e ${st.toString().split('\n').take(5).join(' | ')}',
    );
    return res;
  }
  // Medições + unidades do fluxo (cortes, fatias, fragmentador de
  // tabela) + linhas e páginas (Ruling T17c).
  res.work = measurer.chars + steps + layoutWork(flow, pages);
  if (res.work > _workLimit) {
    res.problems.add('trabalho ${res.work} > teto $_workLimit');
  }
  for (final d in sink.diagnostics) {
    if (d.code == DiagnosticCodes.layoutInternalError) {
      res.problems.add('erro interno: ${d.message}');
    }
  }
  for (var i = 0; i < pages.length; i++) {
    final bad = nonFinite(pages[i]);
    if (bad.isNotEmpty) res.problems.add('p$i não finito: ${bad.take(3)}');
  }
  res.problems.addAll(_geometryProblems(pages, math.Random(doc.body.length)));
  final report = conservationOf(c, pages, sink.diagnostics);
  for (final v in report.violations) {
    res.conservation.add('${v.kind.name} n${v.node}: ${v.reason}');
  }
  return res;
}

/// Caracteres conferidos pela invariante de geometria (prova de que ela
/// roda: um fuzz sem candidatos passaria em branco).
int _geometryChecked = 0;

/// Caracteres sorteados por documento na invariante de geometria.
const int _geometrySamples = 20;

/// Invariante de geometria (7a, Task 17; spec SP7 §8.2a/§10): para cada
/// caractere visível sorteado, `positionAtPoint` no centro da caixa dele dá
/// a posição do caractere no documento.
///
/// Sorteia até [_geometrySamples] páginas (com repetição) e, em cada uma,
/// um caractere entre os candidatos: do documento (`SourceMap.fromDocument`,
/// nem o hífen inserido, U+00AD, U+FFFC nem branco), de uma linha inteira
/// dentro do recorte, com uma caixa só e finita cujo centro não cai sobre
/// o trecho de outro parágrafo (sobreposição por margem negativa, float ou
/// `inline-block`: aí o menor trecho vence por regra, e o caractere sob o
/// ponto não é o sorteado). [rnd] é só da invariante: não mexe na geração
/// dos documentos.
List<String> _geometryProblems(List<PageContent> pages, math.Random rnd) {
  final out = <String>[];
  if (pages.isEmpty) return out;
  final cache = <int, List<_Visible>>{};
  for (var n = 0; n < _geometrySamples; n++) {
    final i = rnd.nextInt(pages.length);
    final candidates = cache[i] ??= _visibleChars(pages[i]);
    if (candidates.isEmpty) continue;
    final v = candidates[rnd.nextInt(candidates.length)];
    _geometryChecked++;
    final got = positionAtPoint(pages[i], v.x, v.y);
    if (got != v.position) {
      out.add(
        'geometria p$i: caractere ${v.position} em (${v.x}, ${v.y}) deu '
        '$got',
      );
    }
  }
  return out;
}

/// Um caractere visível: o centro da caixa e a posição dele no documento.
typedef _Visible = ({double x, double y, DocumentPosition position});

/// Os caracteres candidatos da invariante em [page] (ver
/// [_geometryProblems]).
List<_Visible> _visibleChars(PageContent page) {
  final out = <_Visible>[];
  final spine = page.start.spineIndex;
  final clip = page.clip;
  bool inClip(double x, double y) =>
      x.isFinite &&
      y.isFinite &&
      x >= clip.left &&
      x <= clip.right &&
      y >= clip.top &&
      y <= clip.bottom;
  for (final item in page.items) {
    if (item is! TextLinesItem) continue;
    final pi = item.paragraph;
    if (pi < 0 || pi >= page.paragraphs.length) continue;
    final source = page.sourceOf(pi);
    if (source == null) continue;
    final m = page.paragraphs[pi];
    final text = m.spec.text;
    final map = source.map;
    final last = item.firstLine + item.lineCount;
    for (var l = item.firstLine; l < last; l++) {
      if (l < 0 || l >= m.lineCount) continue;
      final line = m.lineAt(l);
      final top = item.dy + line.top;
      final bottom = top + line.height;
      if (!inClip(item.dx + line.left, top) ||
          !inClip(item.dx + line.left + line.width, bottom)) {
        continue;
      }
      for (var k = line.start; k < line.end && k < text.length; k++) {
        final u = text.codeUnitAt(k);
        if (u == 0xAD || u == 0xFFFC || (u >= 0xD800 && u <= 0xDFFF)) continue;
        if (text.substring(k, k + 1).trim().isEmpty) continue;
        if (source.hyphen && k == text.length - 1) continue;
        final o = k - source.delta;
        if (o < 0 || o >= map.length || !map.fromDocument(o)) continue;
        final boxes = m.boxesFor(k, k + 1);
        if (boxes.length != 1) continue;
        final box = boxes.single;
        if (!(box.width > 0.01 && box.height > 0.01)) continue;
        final x = item.dx + box.left + box.width / 2;
        final y = item.dy + box.top + box.height / 2;
        if (!inClip(x, y) || y < top || y > bottom) continue;
        final covered = page.positions.any(
          (s) =>
              s.paragraph != pi &&
              spanShownOnPage(s, page) &&
              s.rect.left <= x &&
              x <= s.rect.right &&
              s.rect.top <= y &&
              y <= s.rect.bottom,
        );
        if (covered) continue;
        out.add((
          x: x,
          y: y,
          position: DocumentPosition(spine, map.nodeAt(o), map.nodeOffsetAt(o)),
        ));
      }
    }
  }
  return out;
}

/// O mesmo documento no [BookPaginator] (margens 24 em volta da área de
/// conteúdo): chega a `complete`, sem erro interno.
Future<List<String>> _checkBook(_Doc doc) async {
  final c = chapter(doc.body, css: 'body{margin:0} p{margin:0}');
  final sink = CollectingDiagnosticSink();
  final p = BookPaginator(
    chapterCount: 1,
    provider: (_) async => ChapterInput(document: c.document, styled: c.styled),
    measurer: CountingMeasurer(),
    config: LayoutConfig(
      viewportWidth: doc.width + 48,
      viewportHeight: doc.height + 48,
    ),
    resources: (_) async => null,
    imageSizes: (paths, _) async => {for (final p in paths) p: _sizes[p]},
    hyphenators: HyphenationCatalog.forLanguage,
    bookLanguage: 'pt',
    sink: sink,
  );
  final out = <String>[];
  final sw = Stopwatch()..start();
  try {
    while (await p.step(
          target: const DocumentPosition(0, 0, 0),
          budgetMicros: 1 << 30,
        ) !=
        LayoutStep.complete) {
      if (sw.elapsedMilliseconds > _wallGuardMs) {
        out.add('paginador travado? > $_wallGuardMs ms');
        return out;
      }
    }
  } on Object catch (e, st) {
    out.add('paginador: exceção $e ${st.toString().split('\n').take(5)}');
    return out;
  }
  if (!p.complete) out.add('paginador não completo');
  if (p.hadInternalError(0)) out.add('paginador: erro interno');
  for (var i = 0; i < p.index.length && i < 3; i++) {
    final bad = nonFinite(await p.page(i));
    if (bad.isNotEmpty) out.add('paginador p$i não finito: ${bad.take(3)}');
  }
  return out;
}

/// Documentos do fuzz no job `heavy`.
const int _heavyDocs = 1000;

/// Testes (fatias) em que o job `heavy` divide os [_heavyDocs].
const int _heavySlices = 4;

/// Guarda de travamento por documento (ms): só pega laço que não termina;
/// o custo é conferido pelo contador de trabalho.
const int _wallGuardMs = 120000;

/// Teto do trabalho determinístico por documento (`WORK_LIMIT`).
final int _workLimit = int.parse(
  Platform.environment['WORK_LIMIT'] ?? '$_kWorkLimit',
);

/// Medido (2026-11-27, Random(42), 1.000 documentos; contador com cortes e
/// fragmentador de tabela — Ruling T17c): o maior é 2.674.470 (documento
/// 529); teto ~3× o maior, como no fuzz da revisão.
const int _kWorkLimit = 8000000;

/// Margens e recuos negativos (`margin*`/`text-indent` com valor
/// começando em `-`): o caso da Task 21b.
final RegExp _negative = RegExp(
  r'((?:margin(?:-[a-z]+)?|text-indent):)-[^;"]*',
);

/// [body] sem margens nem recuos negativos (trocados por 0).
String _withoutNegatives(String body) =>
    body.replaceAllMapped(_negative, (m) => '${m[1]}0');

/// Declarações que mexem na extensão horizontal (margens, padding e bordas
/// laterais, recuo, larguras, espaçamentos de letra e palavra,
/// `white-space` que impede a quebra): contenção horizontal, Task 21b.
final RegExp _horizontal = RegExp(
  r'(?:margin(?:-[a-z]+)?|padding(?:-left|-right)?|border(?:-left|-right|-width)?'
  r'|text-indent|(?:min-|max-)?width|letter-spacing|word-spacing|white-space'
  r'|direction):[^;"]*;?',
);

/// [body] sem as declarações horizontais de [_horizontal].
String _withoutHorizontal(String body) => body.replaceAll(_horizontal, '');

/// Linhas de altura ~0 (`line-height: 0`, `font-size` 0 ou 1e-9 px): o
/// verificador conta uma linha de altura 0 exatamente na borda de baixo
/// do recorte (float cortado, que se repete inteiro em cada página) como
/// mostrada nas duas páginas (Task 21b, verificador).
final RegExp _zeroLine = RegExp(r'(?:line-height:0|font-size:(?:0|1e-9px));?');

/// `vertical-align` (sup/sub sem `PositionSpan`: F1 da Task 21b).
final RegExp _verticalAlign = RegExp(r'vertical-align:[^;"]*;?');

/// Passos de neutralização da classificação, cumulativos e em ordem:
/// categoria → transformação do corpo.
final List<(String, String Function(String))> _neutralize = [
  ('negativo', _withoutNegatives),
  ('horizontal', _withoutHorizontal),
  ('linha de altura 0', (b) => b.replaceAll(_zeroLine, '')),
  ('vertical-align', (b) => b.replaceAll(_verticalAlign, '')),
];

/// Documentos com falha de conservação classificados (cada um refaz o
/// layout até 4 vezes; `FUZZ_CLASSIFIED`, padrão 0 para o fuzz caber no
/// job `heavy`); os demais entram como "não classificado".
final int _maxClassified = int.parse(
  Platform.environment['FUZZ_CLASSIFIED'] ?? '0',
);

/// Resumo do fuzz.
final class _Summary {
  final List<String> failures = [];

  /// Documentos com falha de conservação que some sem margens/recuos
  /// negativos (Task 21b).
  final List<String> negative = [];

  /// Documentos com falha de conservação que some só sem as declarações
  /// horizontais, `line-height: 0` ou `vertical-align` (Task 21b), por
  /// categoria de [_neutralize].
  final Map<String, List<String>> by21b = {};

  /// Todos os casos da Task 21b.
  List<String> get all21b => [...negative, ...by21b.values.expand((l) => l)];

  /// Documentos com falha de conservação que fica sem eles.
  final List<String> conservation = [];
  int maxWork = 0;
  int maxWorkAt = -1;
}

/// Gera os [docs] documentos de `Random(seed)` e confere os de índice em
/// `[from, to)` (os anteriores são gerados e descartados: cada documento é
/// o mesmo rodando tudo ou uma fatia).
Future<_Summary> _fuzz({
  required int seed,
  required int docs,
  int from = 0,
  int? to,
}) async {
  final dir = Platform.environment['FUZZ_DIR'];
  final only = int.tryParse(Platform.environment['FUZZ_ONLY'] ?? '');
  final rnd = math.Random(seed);
  final sum = _Summary();
  final end = to ?? docs;
  var classified = 0;
  for (var i = 0; i < end; i++) {
    final doc = _generate(rnd);
    if (i < from) continue;
    if (only != null && i != only) continue;
    if (dir != null) {
      File('$dir/current.html')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '<!-- $i w=${doc.width} h=${doc.height} -->\n${doc.body}',
        );
    }
    final sw = Stopwatch()..start();
    final r = _check(doc);
    if (r.problems.isEmpty) r.problems.addAll(await _checkBook(doc));
    var kind = '';
    if (r.conservation.isNotEmpty && classified >= _maxClassified) {
      kind = 'não classificado';
    } else if (r.conservation.isNotEmpty) {
      classified++;
      bool ok(_Result x) => x.conservation.isEmpty && x.problems.isEmpty;
      kind = 'conservação';
      var body = doc.body;
      for (final (name, f) in _neutralize) {
        final next = f(body);
        if (next == body) continue;
        body = next;
        if (ok(_check((body: body, width: doc.width, height: doc.height)))) {
          kind = name;
          break;
        }
      }
    }
    if (dir != null) {
      File('$dir/log.txt').writeAsStringSync(
        '$i ${sw.elapsedMilliseconds} ms trabalho ${r.work} $kind '
        '${r.problems.take(2)} ${r.conservation.take(2)}\n',
        mode: FileMode.append,
      );
    }
    if (r.work > sum.maxWork) {
      sum.maxWork = r.work;
      sum.maxWorkAt = i;
    }
    final tag = '[$i ${doc.width}×${doc.height}]';
    if (r.problems.isNotEmpty) {
      sum.failures.add('$tag ${r.problems.take(3).join(' ;; ')}');
    }
    if (kind.isNotEmpty) {
      (switch (kind) {
        'negativo' => sum.negative,
        'conservação' => sum.conservation,
        _ => sum.by21b.putIfAbsent(kind, () => []),
      }).add('$tag ${r.conservation.take(3).join(' ;; ')}');
    }
    if (dir != null && (r.problems.isNotEmpty || kind.isNotEmpty)) {
      File('$dir/case_${kind.isEmpty ? 'falha' : kind}_$i.html')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '<!-- w=${doc.width} h=${doc.height} -->\n${doc.body}',
        );
    }
  }
  print(
    'fuzz semente $seed, documentos $from..${end - 1}: trabalho máximo ${sum.maxWork} '
    '(documento ${sum.maxWorkAt}); falhas ${sum.failures.length}; '
    'conservação ${sum.conservation.length}; conservação só com '
    'margens/recuos negativos (21b) ${sum.negative.length}; demais da '
    '21b ${{for (final e in sum.by21b.entries) e.key: e.value.length}}',
  );
  return sum;
}

/// Resultado de paginar um capítulo inteiro no [BookPaginator].
typedef _Run = ({
  ParsedDocument document,
  BookPaginator paginator,
  CountingMeasurer measurer,
  int steps,
  int ms,
});

/// Pagina o capítulo [source] (documento inteiro, analisado e estilizado
/// pelo SP3/SP4) até `complete` em [config].
Future<_Run> _paginateSource(
  Uint8List source, {
  LayoutConfig config = const LayoutConfig(
    viewportWidth: 448,
    viewportHeight: 624,
  ),
  Map<String, ImageSize?> sizes = const {},
}) async {
  final sw = Stopwatch()..start();
  final document = parseDocumentBytes(source, path: 'OEBPS/text/ch.xhtml');
  final styled = styleDocument(
    BookStyleContext(resolve: (_) => null, bookKey: 'robustez'),
    document,
    StyleEnvironment(
      pageWidth: config.pageWidth,
      pageHeight: config.pageHeight,
    ),
    ReaderPreferences.none,
  );
  final measurer = CountingMeasurer();
  final p = BookPaginator(
    chapterCount: 1,
    provider: (_) async => ChapterInput(document: document, styled: styled),
    measurer: measurer,
    config: config,
    resources: (_) async => null,
    imageSizes: (paths, _) async => {for (final p in paths) p: sizes[p]},
    hyphenators: HyphenationCatalog.forLanguage,
    bookLanguage: 'pt',
  );
  var steps = 0;
  while (await p.step(
        target: const DocumentPosition(0, 0, 0),
        budgetMicros: 1 << 30,
      ) !=
      LayoutStep.complete) {
    steps++;
    if (sw.elapsedMilliseconds > _wallGuardMs) fail('travado: > 120 s');
  }
  return (
    document: document,
    paginator: p,
    measurer: measurer,
    steps: steps,
    ms: sw.elapsedMilliseconds,
  );
}

Uint8List _xhtml(String body) => Uint8List.fromList(
  utf8.encode(
    '<html xmlns="http://www.w3.org/1999/xhtml" lang="pt-BR"><head>'
    '<title>t</title></head><body>$body</body></html>',
  ),
);

void main() {
  final env = Platform.environment;
  group('robustez', () {
    test('Revisões 1/2/3 juntas: página 1 × 1 com URL de 300 caracteres, '
        'imagem 10000 × 10000 e tabela de 50 colunas termina', () async {
      final url = 'https://exemplo.com/${'a/b' * 99}'.substring(0, 300);
      final cols = List.generate(50, (i) => '<td>c$i</td>').join();
      final r = await _paginateSource(
        _xhtml(
          '<p>$url</p><p><img src="big.png" alt="grande"/></p>'
          '<table>${List.generate(5, (_) => '<tr>$cols</tr>').join()}</table>',
        ),
        config: const LayoutConfig(viewportWidth: 1, viewportHeight: 1),
        sizes: const {'OEBPS/text/big.png': ImageSize(10000, 10000)},
      );
      final p = r.paginator;
      expect(p.complete, isTrue);
      expect(p.hadInternalError(0), isFalse);
      expect(p.index.length, greaterThan(0));
      for (var i = 0; i < p.index.length && i < 20; i++) {
        expect(nonFinite(await p.page(i)), isEmpty, reason: 'página $i');
      }
    });

    test('10.000 div aninhados: sem estouro de pilha (nem erro interno '
        'que o esconda)', () async {
      const depth = 10000;
      final r = await _paginateSource(
        _xhtml(
          '${'<div style="margin-left:1px">' * depth}texto no fundo'
          '${'</div>' * depth}<p>depois</p>',
        ),
      );
      final p = r.paginator;
      expect(p.complete, isTrue);
      expect(p.hadInternalError(0), isFalse);
      // A árvore tem mesmo os 10.000 níveis (o SP3 não os corta).
      final tree = r.document.tree;
      var deepest = 0;
      for (var n = 0; n < tree.nodeCount; n++) {
        var d = 0;
        for (var a = tree.parentOf(n); a >= 0; a = tree.parentOf(a)) {
          d++;
        }
        if (d > deepest) deepest = d;
        if (deepest > depth) break;
      }
      expect(deepest, greaterThan(depth));
      final page = await p.page(0);
      expect(nonFinite(page), isEmpty);
      expect(page.items.whereType<TextLinesItem>(), isNotEmpty);
    });

    test('capítulo de 5 MiB: termina e o trabalho é linear (5 MiB <= 6× '
        '1 MiB, pelo contador determinístico)', () async {
      final small = await _paginateSource(syntheticXhtml(1024 * 1024));
      final large = await _paginateSource(syntheticXhtml(5 * 1024 * 1024));
      for (final r in [small, large]) {
        expect(r.paginator.complete, isTrue);
        expect(r.paginator.hadInternalError(0), isFalse);
      }
      int work(_Run r) => r.measurer.chars + r.steps + r.paginator.index.length;
      print(
        '1 MiB: ${small.ms} ms, trabalho ${work(small)}; '
        '5 MiB: ${large.ms} ms, trabalho ${work(large)}',
      );
      expect(work(large), lessThanOrEqualTo(6 * work(small)));
      // Guarda frouxa do tempo de parede (o contador é a medida).
      expect(large.ms, lessThanOrEqualTo(12 * small.ms + 2000));
    }, timeout: const Timeout(Duration(minutes: 10)));
  });

  // Fuzz: o padrão (100 documentos) roda em toda execução, numa passada só
  // para os dois testes; os 1.000 do brief, no job `heavy` do CI.
  final seed = int.parse(env['FUZZ_SEED'] ?? '42');
  final docs = int.parse(env['FUZZ_DOCS'] ?? '100');
  Future<_Summary>? run;
  Future<_Summary> summary() => run ??= _fuzz(seed: seed, docs: docs);
  test('fuzz de estilos extremos, Random($seed), $docs documentos: sem '
      'exceção nem erro interno, termina, trabalho no teto e coordenadas '
      'finitas', () async {
    final s = await summary();
    expect(s.failures, isEmpty, reason: s.failures.take(5).join('\n'));
    // A invariante de geometria (`positionAtPoint` no centro do caractere)
    // conferiu caracteres de fato.
    expect(_geometryChecked, greaterThan(docs));
  }, timeout: const Timeout(Duration(minutes: 45)));
  test('fuzz de estilos extremos, $docs documentos: conservação de '
      'elementos', () async {
    final s = await summary();
    final all = [...s.conservation, ...s.all21b];
    expect(all, isEmpty, reason: all.take(5).join('\n'));
  }, timeout: const Timeout(Duration(minutes: 45)));

  // Job `heavy`: os 1.000 documentos em [_heavySlices] testes de 250, cada
  // um com as duas conferências. O CI reparte os testes de cada arquivo
  // entre as fatias (`--total-shards 4`): a fatia `k` roda só o `k`-ésimo
  // quarto, sem refazer os 1.000. O tempo limite é o da tag `heavy`.
  for (var k = 0; k < _heavySlices; k++) {
    final from = _heavyDocs * k ~/ _heavySlices;
    final to = _heavyDocs * (k + 1) ~/ _heavySlices;
    test('fuzz de estilos extremos, Random($seed), documentos $from..${to - 1} '
        'de $_heavyDocs: sem exceção nem erro interno, termina, trabalho no '
        'teto, coordenadas finitas e conservação de elementos', () async {
      final s = await _fuzz(seed: seed, docs: _heavyDocs, from: from, to: to);
      expect(s.failures, isEmpty, reason: s.failures.take(5).join('\n'));
      final all = [...s.conservation, ...s.all21b];
      expect(all, isEmpty, reason: all.take(5).join('\n'));
    }, tags: ['heavy']);
  }
}
