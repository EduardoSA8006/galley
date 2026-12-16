// Tetos de memória do layout (Task 17, spec §8.9 "Contadores
// determinísticos"): bytes do índice de páginas por página (modelo de
// faixas de posições, Ruling T12), parágrafos vivos na janela de memória
// navegando 200 páginas (paginado e lado a lado, para a frente e para trás;
// rolagem com o capítulo atual preso, Ruling T13), os bytes dos `SourceMap`
// que as páginas da janela retêm (SP7 §8.2a; na rolagem, estimados com o
// custo fixo dos objetos, F2) e caixas por KiB de XHTML
// no XHTML sintético de 1 MiB. Os tetos são o medido × 1,25 (arredondado para cima), com o valor
// medido no comentário; um aumento de mais de 25% reprova.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/box_builder.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../support/layout_fixture.dart';
import '../../support/synthetic_xhtml.dart';

/// Teto de `PageIndex.bytesPerPage` (8 da posição de leitura + 12 por
/// faixa + a parte fixa por capítulo, rateada) no livro de floats e
/// células lado a lado (várias faixas por página).
///
/// Medido (2026-11-27): 32 (144 páginas); teto = 32 × 1,25 = 40.
const int kMaxPageIndexBytesPerPage = 40;

/// O mesmo teto no livro variado (uma faixa por página no texto corrido),
/// para a guarda não aceitar +60% nele sem reprovar.
///
/// Medido (2026-11-27): 25 (216 páginas); teto = 25 × 1,25 = 31,25 → 32.
const int kMaxPageIndexBytesPerPagePlain = 32;

/// Teto de `MemoryWindow.paragraphCount` navegando 200 páginas no modo
/// paginado.
///
/// Medido (2026-11-27): 51; teto = 51 × 1,25 = 63,75 → 64.
const int kMaxWindowParagraphs = 64;

/// O mesmo teto no lado a lado, navegando por vista (foco na primeira
/// página, as duas pedidas), cuja janela guarda a vista anterior inteira
/// (`kSpreadWindowPagesBehind` = 2: 5 páginas em vez de 4; Revisão final
/// B-I1).
///
/// Medido (2026-11-28, por vista): 81 (página a página dava 73; com
/// 1 página atrás, 72); teto = 81 × 1,25 = 101,25 → 102.
const int kMaxSpreadWindowParagraphs = 102;

/// Teto de `MemoryWindow.paragraphCount` navegando 200 páginas para trás
/// (do fim para o início), nos modos paginado e lado a lado: a janela mais
/// a reserva do refazer (`kReplayReserveMaxParagraphs` = 2000; Revisão
/// final B-I1).
///
/// Medido (2026-11-28): 104 nos dois modos (capítulos de ~9 páginas: a reserva
/// não chega ao teto dela); teto = 104 × 1,25 = 130. Medido de novo com o
/// teto da reserva em 2.000 (2026-12-15, D1a): 104, igual.
const int kMaxBackwardParagraphs = 130;

/// Teto de `MemoryWindow.paragraphCount` num capítulo longo (4.000
/// parágrafos, 400 páginas): salto para o meio, 100 páginas para trás, salto
/// adiante e 50 para a frente, nos modos paginado e lado a lado. Pega o pico
/// da reserva (metade do caminho refeito, até `kReplayReserveMaxParagraphs`
/// = 2000, mais a janela; Rodada 2, I-1).
///
/// Medido (2026-12-15, D1a: teto da reserva de 512 para 2.000 parágrafos):
/// 1.010 no paginado e 1.020 no lado a lado (o salto para a página 200
/// guarda as 100 de trás); teto = 1.020 × 1,25 = 1.275. Antes, com 512:
/// 550 e 560 (teto 688).
const int kMaxLongChapterParagraphs = 1275;

/// Teto de `MemoryWindow.paragraphCount` no fim do mesmo roteiro, depois de
/// ler para a frente: a reserva já saiu e só a janela fica.
///
/// Medido (2026-11-28): 20 no paginado e 40 no lado a lado (antes da
/// Rodada 2, ~530: a reserva do salto ficava); teto = 40 × 1,25 = 50.
const int kMaxAfterForwardParagraphs = 50;

/// Teto de caixas da árvore de caixas por KiB de XHTML (sintético de
/// 1 MiB).
///
/// Medido (2026-11-27): 41.432 caixas em 1.061 KiB = 39,03 por KiB; teto
/// = 39,03 × 1,25 = 48,79 → 48,8.
const double kMaxChapterBoxesPerKiB = 48.8;

/// Teto de `MemoryWindow.paragraphCount` na rolagem (capítulo atual preso
/// até `kScrollHoldMaxParagraphs` e os vizinhos descartados).
///
/// Medido (2026-11-27): 238; teto = 238 × 1,25 = 297,5 → 298.
const int kMaxScrollParagraphs = 298;

/// Teto dos bytes dos `SourceMap` que as páginas da janela de memória
/// retêm (`PageContent.sources`, spec SP7 §8.2a), navegando 200 páginas no
/// modo paginado.
///
/// Medido (2026-12-02): 8.823; teto = 8.823 × 1,25 = 11.028,75 → 11.029.
const int kMaxWindowSourceMapBytes = 11029;

/// O mesmo teto no lado a lado, navegando por vista.
///
/// Medido (2026-12-02): 9.231; teto = 9.231 × 1,25 = 11.538,75 → 11.539.
const int kMaxSpreadWindowSourceMapBytes = 11539;

/// Custo fixo estimado de um `SourceMap` além dos arranjos (objeto + 6
/// cabeçalhos de `TypedData`), medido por RSS em x64 JIT (F2, 2026-12-14):
/// ~318 B por mapa de 1 trecho, dos quais `retainedBytes` conta 17.
const int kSourceMapOverheadBytes = 300;

/// Custo estimado de um `ParagraphSource` (objeto) mais a vaga dele na
/// lista `sources` de cada página.
const int kParagraphSourceBytes = 56;

/// Teto dos bytes estimados (mapas com o custo fixo, `ParagraphSource` e
/// vagas das listas `sources`) retidos na rolagem: capítulos presos perto
/// de `kScrollHoldMaxParagraphs`, ou a faixa de um capítulo acima dele.
/// `retainedBytes` sozinho via ~19× menos (67.660 B).
///
/// Medido (2026-12-14, F2): 1.549.196 (3.980 mapas, 2 capítulos presos);
/// teto = 1.549.196 × 1,25 = 1.936.495. O roteiro prende 2 capítulos por
/// vez; a janela permite 3 (`atual ± 1`), o que daria ~1,5× esses bytes
/// (~2,3 MB), acima deste teto: ele vale para o roteiro, não é o pior caso.
const int kMaxScrollSourceBytes = 1936495;

const LayoutConfig _page = LayoutConfig(
  viewportWidth: 448,
  viewportHeight: 624,
);

/// Livro de [chapters] capítulos variados: texto corrido, parágrafos
/// curtos, uma tabela, um float e uma imagem por capítulo.
List<ChapterInput> _book(int chapters) => [
  for (var c = 0; c < chapters; c++)
    () {
      final t = chapter(
        '<h1>Capítulo $c</h1>'
        '${List.generate(40, (i) => '<p>${wordsForLines(1 + (i * 7 + c) % 6)}</p>').join()}'
        '<div style="float:left;width:120px">${wordsForLines(4)}</div>'
        '<p>${wordsForLines(30)}</p>'
        '<table>${List.generate(20, (i) => '<tr><td>célula $i</td><td>${wordsForLines(1)}</td></tr>').join()}</table>'
        '<p><img src="a.png"/></p>'
        '${List.generate(30, (i) => '<p>curto $i</p>').join()}',
      );
      return ChapterInput(document: t.document, styled: t.styled);
    }(),
];

/// Livro de [chapters] capítulos com floats altos ao lado de parágrafos e
/// células altas lado a lado (várias faixas de posições por página, Ruling
/// T12).
List<ChapterInput> _floatBook(int chapters) => [
  for (var c = 0; c < chapters; c++)
    () {
      final t = chapter(
        '${List.generate(10, (i) => '<p>a$i ${wordsForLines(3)}</p>').join()}'
        '<div style="float:right;width:140px">${wordsForLines(60)}</div>'
        '${List.generate(20, (i) => '<p>b$i ${wordsForLines(4)}</p>').join()}'
        '<table><tr>'
        '<td>${List.generate(90, (i) => 'x$i').join('<br/>')}</td>'
        '<td>${List.generate(40, (i) => 'y$i').join('<br/>')}</td>'
        '<td>${List.generate(120, (i) => 'z$i').join('<br/>')}</td>'
        '</tr></table>'
        '<div style="float:left;width:100px">${wordsForLines(40)}</div>'
        '<p>${wordsForLines(20)}</p>',
      );
      return ChapterInput(document: t.document, styled: t.styled);
    }(),
];

BookPaginator _paginator(
  List<ChapterInput> book, {
  LayoutConfig config = _page,
}) => BookPaginator(
  chapterCount: book.length,
  provider: (s) async => book[s],
  measurer: FakeTextMeasurer(),
  config: config,
  resources: (_) async => null,
  imageSizes: (paths, _) async => {
    for (final path in paths) path: const ImageSize(120, 80),
  },
);

Future<void> _finish(BookPaginator p) async {
  for (var i = 0; i < 1000000; i++) {
    if (await p.step(
          target: const DocumentPosition(0, 0, 0),
          budgetMicros: 1 << 30,
        ) ==
        LayoutStep.complete) {
      return;
    }
  }
  fail('não terminou');
}

/// Maior `paragraphCount` navegando as primeiras 200 páginas de [p], uma a
/// uma (foco e página) ou, com [spread], vista a vista (foco na primeira
/// página, as duas pedidas); com [backward], da 199 para a 0.
Future<int> _navigate(
  BookPaginator p, {
  bool backward = false,
  bool spread = false,
}) async {
  expect(p.index.length, greaterThanOrEqualTo(200));
  final step = spread ? 2 : 1;
  final views = [for (var n = 0; n < 200; n += step) n];
  var most = 0;
  for (final n in backward ? views.reversed : views) {
    p.memory.focus(n);
    for (var j = n; j < n + step; j++) {
      await p.page(j);
    }
    if (p.memory.paragraphCount > most) most = p.memory.paragraphCount;
  }
  return most;
}

/// Bytes dos `SourceMap` distintos que as páginas da janela de [p] retêm.
int _sourceMapBytes(BookPaginator p) {
  final seen = Set<SourceMap>.identity();
  var bytes = 0;
  for (final page in p.memory.livePages) {
    for (final source in page.sources) {
      if (source != null && seen.add(source.map)) {
        bytes += source.map.retainedBytes;
      }
    }
  }
  return bytes;
}

/// Bytes estimados (mapas com o custo fixo, `ParagraphSource` e vagas das
/// listas `sources`) que as páginas da janela de [p] retêm.
({int maps, int bytes}) _sourceBytes(BookPaginator p) {
  final maps = Set<SourceMap>.identity();
  final sources = Set<Object>.identity();
  var bytes = 0;
  for (final page in p.memory.livePages) {
    bytes += page.sources.length * 8;
    for (final s in page.sources) {
      if (s == null) continue;
      if (sources.add(s)) bytes += kParagraphSourceBytes;
      if (maps.add(s.map)) {
        bytes += s.map.retainedBytes + kSourceMapOverheadBytes;
      }
    }
  }
  return (maps: maps.length, bytes: bytes);
}

/// Capítulo de [paragraphs] parágrafos de uma linha.
ChapterInput _oneLiners(int paragraphs) {
  final t = chapter(
    List.filled(paragraphs, '<p>${wordsForLines(1)}</p>').join(),
    css: 'body{margin:0} p{margin:0}',
  );
  return ChapterInput(document: t.document, styled: t.styled);
}

/// Capítulo de 4.000 parágrafos de 3 linhas (400 páginas de 448×624).
List<ChapterInput> _longChapter() {
  final t = chapter(
    List.filled(4000, '<p>${wordsForLines(3)}</p>').join(),
    css: 'body{margin:0} p{margin:0}',
  );
  return [ChapterInput(document: t.document, styled: t.styled)];
}

void main() {
  test(
    'índice de páginas: bytes por página <= kMaxPageIndexBytesPerPage',
    () async {
      for (final (name, book, cap) in [
        ('variado', _book(24), kMaxPageIndexBytesPerPagePlain),
        ('floats e células', _floatBook(8), kMaxPageIndexBytesPerPage),
      ]) {
        final p = _paginator(book);
        await _finish(p);
        final measured = p.index.bytesPerPage;
        // ignore: avoid_print
        print('$name: bytesPerPage = $measured (${p.index.length} páginas)');
        expect(measured, lessThanOrEqualTo(cap), reason: name);
      }
    },
  );

  test('janela de memória: navegando 200 páginas, paragraphCount <= '
      'kMaxWindowParagraphs (paginado e lado a lado)', () async {
    for (final mode in [ReadingMode.singlePage, ReadingMode.spread]) {
      final p = _paginator(
        _book(24),
        config: LayoutConfig(
          viewportWidth: mode == ReadingMode.spread ? 896 : 448,
          viewportHeight: 624,
          mode: mode,
        ),
      );
      await _finish(p);
      final most = await _navigate(p, spread: mode == ReadingMode.spread);
      // ignore: avoid_print
      print('$mode: paragraphCount máximo = $most');
      expect(
        most,
        lessThanOrEqualTo(
          mode == ReadingMode.spread
              ? kMaxSpreadWindowParagraphs
              : kMaxWindowParagraphs,
        ),
        reason: '$mode',
      );
      expect(p.hadInternalError(0), isFalse);
    }
  });

  test(
    'janela de memória: os SourceMap retidos pelas páginas, navegando '
    '200 páginas, <= kMaxWindowSourceMapBytes (paginado e lado a lado)',
    () async {
      for (final mode in [ReadingMode.singlePage, ReadingMode.spread]) {
        final p = _paginator(
          _book(24),
          config: LayoutConfig(
            viewportWidth: mode == ReadingMode.spread ? 896 : 448,
            viewportHeight: 624,
            mode: mode,
          ),
        );
        await _finish(p);
        final step = mode == ReadingMode.spread ? 2 : 1;
        var most = 0;
        var maps = 0;
        for (var n = 0; n < 200; n += step) {
          p.memory.focus(n);
          for (var j = n; j < n + step; j++) {
            await p.page(j);
          }
          final bytes = _sourceMapBytes(p);
          if (bytes > most) most = bytes;
          for (final page in p.memory.livePages) {
            maps += page.sources.where((s) => s != null).length;
          }
        }
        // ignore: avoid_print
        print('$mode: bytes de SourceMap retidos, máximo = $most');
        expect(maps, greaterThan(0), reason: 'páginas sem mapa ($mode)');
        expect(
          most,
          lessThanOrEqualTo(
            mode == ReadingMode.spread
                ? kMaxSpreadWindowSourceMapBytes
                : kMaxWindowSourceMapBytes,
          ),
          reason: '$mode',
        );
      }
    },
  );

  test('janela de memória: navegando 200 páginas para trás, paragraphCount '
      '<= kMaxBackwardParagraphs (paginado e lado a lado)', () async {
    for (final mode in [ReadingMode.singlePage, ReadingMode.spread]) {
      final p = _paginator(
        _book(24),
        config: LayoutConfig(
          viewportWidth: mode == ReadingMode.spread ? 896 : 448,
          viewportHeight: 624,
          mode: mode,
        ),
      );
      await _finish(p);
      final most = await _navigate(
        p,
        backward: true,
        spread: mode == ReadingMode.spread,
      );
      // ignore: avoid_print
      print('$mode para trás: paragraphCount máximo = $most');
      expect(most, lessThanOrEqualTo(kMaxBackwardParagraphs), reason: '$mode');
      expect(p.hadInternalError(0), isFalse);
    }
  });

  test('janela de memória num capítulo longo: salto, para trás, salto e para '
      'a frente <= kMaxLongChapterParagraphs; no fim <= '
      'kMaxAfterForwardParagraphs', () async {
    for (final mode in [ReadingMode.singlePage, ReadingMode.spread]) {
      final p = _paginator(
        _longChapter(),
        config: LayoutConfig(
          viewportWidth: mode == ReadingMode.spread ? 896 : 448,
          viewportHeight: 624,
          mode: mode,
        ),
      );
      await _finish(p);
      expect(p.index.length, greaterThanOrEqualTo(380));
      final step = mode == ReadingMode.spread ? 2 : 1;
      var most = 0;
      Future<void> visit(int n) async {
        p.memory.focus(n);
        for (var j = n; j < n + step; j++) {
          await p.page(j);
        }
        if (p.memory.paragraphCount > most) most = p.memory.paragraphCount;
      }

      for (var n = 200; n > 100; n -= step) {
        await visit(n);
      }
      for (var n = 300; n < 350; n += step) {
        await visit(n);
      }
      final end = p.memory.paragraphCount;
      // ignore: avoid_print
      print('$mode capítulo longo: máximo = $most, no fim = $end');
      expect(
        most,
        lessThanOrEqualTo(kMaxLongChapterParagraphs),
        reason: '$mode',
      );
      expect(
        end,
        lessThanOrEqualTo(kMaxAfterForwardParagraphs),
        reason: '$mode',
      );
      expect(p.hadInternalError(0), isFalse);
    }
  });

  test('janela de memória na rolagem: navegando 200 faixas, paragraphCount '
      '<= kMaxScrollParagraphs', () async {
    final p = _paginator(
      _book(24),
      config: const LayoutConfig(
        viewportWidth: 448,
        viewportHeight: 624,
        mode: ReadingMode.scroll,
      ),
    );
    await _finish(p);
    final most = await _navigate(p);
    // ignore: avoid_print
    print('rolagem: paragraphCount máximo = $most');
    expect(most, lessThanOrEqualTo(kMaxScrollParagraphs));
  });

  // F2: na rolagem o capítulo preso retém os mapas de todos os parágrafos;
  // `retainedBytes` só conta os arranjos tipados.
  test('rolagem: bytes estimados de SourceMap, ParagraphSource e sources '
      '(capítulos presos de 1.990 parágrafos; faixa de um capítulo de '
      '4.000) <= kMaxScrollSourceBytes', () async {
    final held = _oneLiners(1990);
    for (final (name, book) in [
      ('presos', [held, held, held]),
      ('faixa', [_oneLiners(4000)]),
    ]) {
      final p = _paginator(
        book,
        config: const LayoutConfig(
          viewportWidth: 448,
          viewportHeight: 624,
          mode: ReadingMode.scroll,
        ),
      );
      await _finish(p);
      var most = (maps: 0, bytes: 0);
      for (var n = 0; n < p.index.length; n++) {
        p.memory.focus(n);
        await p.page(n);
        final c = _sourceBytes(p);
        if (c.bytes > most.bytes) most = c;
      }
      // ignore: avoid_print
      print(
        'rolagem ($name): SourceMap ${most.maps}, bytes estimados '
        '${most.bytes}',
      );
      // Controle: o capítulo preso ou a faixa retêm mais que a janela.
      expect(most.maps, greaterThan(kScrollHoldMaxParagraphs ~/ 2));
      expect(most.maps, lessThanOrEqualTo(2 * kScrollHoldMaxParagraphs));
      expect(most.bytes, lessThanOrEqualTo(kMaxScrollSourceBytes));
      expect(p.hadInternalError(0), isFalse);
    }
  });

  test('árvore de caixas: caixas por KiB do XHTML sintético de 1 MiB <= '
      'kMaxChapterBoxesPerKiB', () {
    final Uint8List bytes = syntheticXhtml(1024 * 1024);
    final document = parseDocumentBytes(bytes, path: 'OEBPS/sintetico.xhtml');
    final styled = styleDocument(
      BookStyleContext(resolve: (_) => null, bookKey: 'livro'),
      document,
      kLayoutTestEnvironment,
      ReaderPreferences.none,
    );
    final boxes = buildBoxTree(
      document,
      styled,
      sink: const NullDiagnosticSink(),
    );
    final perKiB = boxes.boxCount / (bytes.length / 1024);
    // ignore: avoid_print
    print('caixas = ${boxes.boxCount}, por KiB = $perKiB');
    expect(perKiB, lessThanOrEqualTo(kMaxChapterBoxesPerKiB));
  });
}
