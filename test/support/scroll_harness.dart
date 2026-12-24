// Rolagem em partes contra a de uma vez só: capítulos ao acaso e a
// comparação dos dois caminhos.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import 'layout_fixture.dart';
import 'strip_matcher.dart';
import 'strip_reference.dart';

/// Rolagem numa tela de 448 × 624 (conteúdo de 400).
const LayoutConfig kScrollTestConfig = LayoutConfig(
  viewportWidth: 448,
  viewportHeight: 624,
  mode: ReadingMode.scroll,
);

const ImageSize _imageSize = ImageSize(120, 80);

/// Paginador de rolagem de [book].
BookPaginator scrollPaginator(
  List<TestChapter> book, {
  bool cutOnce = false,
  LayoutConfig config = kScrollTestConfig,
  TextMeasurer? measurer,
  DiagnosticSink? sink,
  LayoutClock? clock,
}) => BookPaginator(
  chapterCount: book.length,
  provider: (s) async =>
      ChapterInput(document: book[s].document, styled: book[s].styled),
  measurer: measurer ?? FakeTextMeasurer(),
  config: config,
  resources: (_) async => null,
  imageSizes: (paths, _) async => {for (final p in paths) p: _imageSize},
  sink: sink,
  clock: clock ?? FakeClock(),
)..debugCutOnce = cutOnce;

/// Completa o capítulo 0 de [p] uma unidade por vez (a fatia de medição é a
/// mesma em qualquer paginador), chamando [onPublished] a cada publicação.
Future<void> finishChapterByUnits(
  BookPaginator p, {
  void Function(int before, int now)? onPublished,
  int budgetMicros = 1,
}) async {
  var known = 0;
  for (var guard = 0; guard < 1000000; guard++) {
    final r = await p.stepChapter(0, budgetMicros: budgetMicros);
    final now = p.index.pageCountOf(0);
    if (now != known) {
      onPublished?.call(known, now);
      known = now;
    }
    if (r == LayoutStep.complete) return;
  }
  fail('a paginação não termina');
}

/// As faixas do capítulo 0 de [p], que está completo.
Future<List<PageContent>> stripsOf(BookPaginator p) async => [
  for (var k = 0; k < p.index.pageCountOf(0); k++) await p.page(k),
];

/// Rolagem numa tela de 200 × 150: quase tudo é mais alto que ela.
const LayoutConfig kTinyScrollConfig = LayoutConfig(
  viewportWidth: 200,
  viewportHeight: 150,
  mode: ReadingMode.scroll,
);

/// As faixas de [c] pelo caminho antigo: a página única, cortada no fim. Com
/// [riseLimit], o conteúdo sobe no máximo isso ([FlowLayouter.riseLimit]).
List<PageContent> referenceStripsOf(
  TestChapter c, {
  LayoutConfig config = kScrollTestConfig,
  double riseLimit = double.infinity,
}) {
  final boxes = c.boxes();
  final area = config.contentAreaFor(config.margins);
  final flow = FlowLayouter(
    boxes,
    c.document,
    c.styled,
    LayoutContext(
      measurer: FakeTextMeasurer(),
      fonts: config.fonts,
      imageSizes: {for (final p in boxes.imagePaths) p: _imageSize},
      viewportWidth: config.pageWidth,
      viewportHeight: config.pageHeight,
      sink: const NullDiagnosticSink(),
      chunkChars: kMaxChunkChars,
    ),
    spineIndex: 0,
    contentWidth: area.width,
    fragmentainerHeight: double.infinity,
    originLeft: area.left,
    originTop: area.top,
    unpagedBreakGap: 32,
    riseLimit: riseLimit,
  );
  final pages = <PageContent>[];
  for (var guard = 0; guard < 1000000; guard++) {
    final step = flow.step();
    if (step is FlowPage) pages.add(step.page);
    if (step is FlowEnd) break;
  }
  if (pages.isEmpty) return const [];
  return referenceStrips(
    pages.single,
    stripHeight: config.pageHeight,
    after: math.max(0, config.pageHeight - area.bottom),
  );
}

/// [strips] de [c] com as posições de leitura do índice de [p].
List<PageContent> _indexed(
  TestChapter c,
  BookPaginator p,
  List<PageContent> strips,
) => [
  for (final (k, s) in strips.indexed)
    PageContent(
      paragraphs: s.paragraphs,
      sources: s.sources,
      items: s.items,
      positions: s.positions,
      clip: s.clip,
      start: k < p.index.length ? p.index.startOf(k) : s.start,
      styleEpoch: ChapterInput(
        document: c.document,
        styled: c.styled,
      ).styleEpoch,
    ),
];

/// O que [compareScroll] viu.
typedef ScrollComparison = ({int strips, int early, int publications});

/// Confere, no capítulo [c]:
/// - em partes, são as de uma vez só (com o mesmo limite de subida), nenhuma
///   muda depois de publicada, e a altura nunca fica a menos de uma tela
///   abaixo delas;
/// - a cada publicação, toda posição (elementos e textos) dada como pronta já
///   está na faixa final;
/// - refeitas depois de soltas, são as do caminho antigo com o mesmo limite.
Future<ScrollComparison> compareScroll(
  TestChapter c, {
  LayoutConfig config = kScrollTestConfig,
  String reason = '',
}) async {
  // Medido em pedaços do tamanho dos do refazer, para o resto ter de ser
  // igual. A referência não passa pelo cortador nem pelo refazer.
  final whole = scrollPaginator([c], config: config);
  await finishChapterByUnits(whole, budgetMicros: 1 << 40);
  final simple = _indexed(
    c,
    whole,
    referenceStripsOf(c, config: config, riseLimit: config.pageHeight),
  );
  for (final redone in [false, true]) {
    if (redone) whole.memory.dropChapter(0);
    expectSameStrips(
      await stripsOf(whole),
      simple,
      reason: '$reason whole${redone ? ', redone' : ''}',
      // A região de tabela no fim do capítulo é recortada por outra conta.
      tolerance: kStripTolerance,
    );
  }

  final once = scrollPaginator([c], cutOnce: true, config: config);
  await finishChapterByUnits(once);
  final parts = scrollPaginator([c], config: config);
  final nodes = c.document.tree.nodeCount;
  final ready = <int, int>{};
  // `null`: acima do teto de parágrafos só a janela fica na memória.
  final shown = <PageContent?>[];
  var publications = 0;
  await finishChapterByUnits(
    parts,
    onPublished: (before, now) {
      if (parts.index.isComplete(0)) return;
      publications++;
      expect(parts.scrollExtentOf(0), isNull);
      expect(parts.partialScrollOf(0), (
        strips: now,
        extent: now * config.pageHeight,
      ));
      for (var k = before; k < now; k++) {
        shown.add(parts.memory.lookup(0, k));
      }
      for (var n = 0; n < nodes; n++) {
        final at = DocumentPosition(0, n, 0);
        if (!parts.index.isDetermined(0, at)) continue;
        final page = parts.index.localPageOf(0, at);
        expect(ready[n] ??= page, page, reason: '$reason node $n moved');
      }
    },
  );
  expect(parts.hadInternalError(0), isFalse, reason: reason);
  expect(parts.partialScrollOf(0), isNull);
  final held = parts.memory.heldChapters.contains(0);
  final all = await stripsOf(parts);
  expectSameStrips(all, await stripsOf(once), reason: '$reason parts');
  expect(
    parts.scrollExtentOf(0),
    closeTo(once.scrollExtentOf(0)!, 1e-6),
    reason: reason,
  );
  for (var k = 0; held && k < shown.length; k++) {
    expect(all[k], same(shown[k]), reason: '$reason strip $k replaced');
  }
  if (shown.isNotEmpty) {
    expect(
      parts.scrollExtentOf(0),
      greaterThanOrEqualTo((shown.length + 1) * config.pageHeight),
      reason: reason,
    );
  }
  for (final MapEntry(key: n, value: page) in ready.entries) {
    expect(
      parts.index.localPageOf(0, DocumentPosition(0, n, 0)),
      page,
      reason: '$reason node $n was ready on another strip',
    );
  }
  return (strips: all.length, early: shown.length, publications: publications);
}

const ReaderTheme _light = ReaderTheme(
  background: 0xFFFFFFF0,
  text: 0xFF101010,
  link: 0xFF0000AA,
);
const ReaderTheme _dark = ReaderTheme(
  background: 0xFF101010,
  text: 0xFFEEEEEE,
  link: 0xFF88AAFF,
);

/// Nenhum tema, o claro e o escuro.
const List<ReaderPreferences> kScrollThemes = [
  ReaderPreferences.none,
  ReaderPreferences(theme: Preference(_light)),
  ReaderPreferences(theme: Preference(_dark)),
];

/// Confere que o tema não muda faixa nenhuma do capítulo de [body] e [css]:
/// montado em partes com o tema [from] e trocado para [to] (índices de
/// [kScrollThemes]) na publicação [at], ele tem as faixas de uma vez só sem
/// tema; as publicadas antes da troca continuam as mesmas; e as refeitas
/// depois, com as cores novas, também são iguais. Devolve quantas faixas
/// estavam publicadas na troca (0: o capítulo não publicou antes do fim).
Future<int> compareThemes(
  String body, {
  required String css,
  required int from,
  required int to,
  int at = 0,
  LayoutConfig config = kScrollTestConfig,
  String reason = '',
}) async {
  TestChapter of(int theme) =>
      chapter(body, css: css, prefs: kScrollThemes[theme]);
  // Sem a época, que é das cores.
  List<List<String>> drawn(List<PageContent> strips) => [
    for (final s in strips)
      [
        for (final (i, l) in describeStrip(s).indexed)
          i == 0 ? l.substring(0, l.indexOf(' epoch ')) : l,
      ],
  ];
  void same(List<List<String>> got, List<List<String>> want, String what) {
    for (var k = 0; k < got.length && k < want.length; k++) {
      final i = firstDifference(got[k], want[k]);
      if (i < 0) continue;
      fail(
        '$reason $what, faixa $k: ${got[k].elementAtOrNull(i)} x '
        '${want[k].elementAtOrNull(i)}',
      );
    }
  }

  final once = scrollPaginator([of(0)], cutOnce: true, config: config);
  await finishChapterByUnits(once);
  final whole = drawn(await stripsOf(once));

  final parts = scrollPaginator([of(from)], config: config);
  final next = of(to);
  final before = <PageContent>[];
  var publications = 0;
  for (var known = 0, guard = 0; ; guard++) {
    if (guard > 1000000) fail('a paginação não termina');
    final step = await parts.stepChapter(0, budgetMicros: 1);
    if (step == LayoutStep.complete) break;
    final now = parts.index.pageCountOf(0);
    if (now == known) continue;
    known = now;
    if (publications++ != at) continue;
    for (var k = 0; k < now; k++) {
      if (parts.memory.lookup(0, k) case final s?) before.add(s);
    }
    expect(
      await parts.recolor(
        provider: (_) async => ChapterInput(
          document: next.document,
          styled: next.styled,
          styleEpoch: 1,
        ),
      ),
      isTrue,
      reason: '$reason: só cor',
    );
    expect(parts.index.pageCountOf(0), now, reason: '$reason: nada recomeça');
    for (var k = 0; k < before.length; k++) {
      final kept = parts.memory.lookup(0, now - before.length + k);
      if (kept == null) continue;
      same(drawn([kept]), drawn([before[k]]), 'na troca (${now - k})');
    }
  }
  expect(parts.recolorMismatches, 0, reason: reason);
  expect(parts.hadInternalError(0), isFalse, reason: reason);
  expect(parts.index.pageCountOf(0), whole.length, reason: reason);
  expect(
    parts.scrollExtentOf(0),
    closeTo(once.scrollExtentOf(0)!, 1e-6),
    reason: reason,
  );
  same(drawn(await stripsOf(parts)), whole, 'depois da troca');
  once.memory.dropChapter(0);
  parts.memory.dropChapter(0);
  same(drawn(await stripsOf(parts)), drawn(await stripsOf(once)), 'refeita');
  return before.length;
}

/// Corpo de capítulo ao acaso: floats, tabelas, listas, `inline-block`,
/// margens negativas, raios e bordas de todo tipo.
String randomScrollBody(math.Random rnd, {int blocks = 15}) {
  T pick<T>(List<T> of) => of[rnd.nextInt(of.length)];
  String words(int n) => List.filled(n, 'aaaa').join(' ');
  String box() => [
    if (rnd.nextInt(3) == 0)
      'margin-top:${pick(['-20px', '-150px', '-700px', '-3000px', '30px'])}',
    if (rnd.nextInt(4) == 0) 'margin-bottom:${pick(['-60px', '40px'])}',
    if (rnd.nextInt(4) == 0) 'padding:${pick(['5px', '40px'])}',
    if (rnd.nextInt(16) == 0) 'padding-top:700px',
    if (rnd.nextInt(16) == 0) 'height:200px',
    if (rnd.nextInt(3) == 0)
      'border${pick(['', '-left', '-top', '-bottom'])}:'
          '${pick(['1px', '6px'])} '
          '${pick(['solid', 'solid', 'dashed', 'dotted', 'double'])} #333',
    if (rnd.nextInt(4) == 0) 'background:#eee',
    if (rnd.nextInt(5) == 0) 'border-radius:${pick(['8px', '9999px'])}',
    if (rnd.nextInt(8) == 0) 'overflow:hidden',
    if (rnd.nextInt(12) == 0) 'position:relative;top:-30px',
    if (rnd.nextInt(12) == 0) 'page-break-before:always',
    if (rnd.nextInt(8) == 0) 'clear:both',
  ].join(';');
  late String Function(int depth) block;
  String inline(int depth) {
    final out = StringBuffer(words(1 + rnd.nextInt(60)));
    if (rnd.nextInt(6) == 0) {
      out.write(' <img src="i.png" alt="x"/> ');
    }
    // Elementos sem texto muito acima do que mostram: o limite de subida
    // tem de contá-los.
    if (rnd.nextInt(16) == 0) {
      out.write(
        ' <img style="margin-top:${pick(['-900px', '-9000px'])};'
        'padding-top:${pick(['10px', '700px'])}" src="i.png" alt="x"/> ',
      );
    }
    if (depth > 0 && rnd.nextInt(16) == 0) {
      out.write(
        ' <span style="display:inline-block;'
        'margin-top:${pick(['-900px', '-9000px'])}"><table>'
        '<caption style="margin-top:${pick(['0', '1500px'])}">aaaa</caption>'
        '<tr><td>${words(1 + rnd.nextInt(20))}</td><td>b</td></tr>'
        '<tr><td>aaaa</td><td>c</td></tr></table></span> ',
      );
    }
    if (depth > 0 && rnd.nextInt(8) == 0) {
      out.write(
        ' <span style="display:inline-block;width:${pick([60, 180])}px;'
        '${box()}">${words(1 + rnd.nextInt(pick([10, 400])))}</span> '
        '${words(rnd.nextInt(30))}',
      );
    }
    if (depth > 0 && rnd.nextInt(8) == 0) {
      out.write(
        '<span style="float:${pick(['left', 'right'])};'
        'width:${pick([80, 150])}px;${box()}">'
        '${words(1 + rnd.nextInt(pick([20, 300])))}</span>'
        '${words(rnd.nextInt(200))}',
      );
    }
    return out.toString();
  }

  block = (depth) {
    final kind = depth <= 0 ? 0 : rnd.nextInt(12);
    String many(int most) =>
        [for (var i = rnd.nextInt(most); i >= 0; i--) block(depth - 1)].join();
    return switch (kind) {
      1 => '<div style="${box()}">${many(8)}</div>',
      2 =>
        '<ul style="${box()}">${[for (var i = rnd.nextInt(6); i >= 0; i--) '<li style="${box()}">${rnd.nextInt(5) == 0
              ? '<img style="display:block;height:900px;width:50px" src="b.png" alt=""/>'
              : rnd.nextBool()
              ? inline(depth - 1)
              : block(depth - 1)}</li>'].join()}</ul>',
      3 =>
        '<div style="float:${pick(['left', 'right'])};'
            'width:${pick([100, 180, 400])}px;${box()}">${many(4)}</div>',
      4 =>
        '<table style="${box()}">${[
          for (var r = rnd.nextInt(6); r >= 0; r--) '<tr>${[for (var i = rnd.nextInt(3); i >= 0; i--) '<td style="${box()}">${block(depth - 1)}</td>'].join()}</tr>',
        ].join()}</table>',
      5 => '<div style="height:${pick([0, 20, 900])}px;${box()}"></div>',
      6 =>
        '<img style="display:block;height:${pick([40, 700, 1500])}px;'
            'width:80px;${box()}" src="c.png" alt=""/>',
      _ => '<p style="${box()}">${inline(depth)}</p>',
    };
  };
  return [for (var i = 0; i < blocks; i++) block(3)].join();
}
