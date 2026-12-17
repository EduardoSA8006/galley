// `inline-block` mais alto que a página (análise do `wide`, 2026-12-17):
// o padrão do Project Gutenberg para centralizar poesia — um contêiner com
// `text-align: center` e o poema (ou o índice, ou as colunas) em
// `inline-block` — passava da página e o layout mostrava só a primeira
// página dele; o resto sumia, isento pelo `layout.oversizedContent`. Agora
// a linha é partida entre páginas pelas linhas internas dos átomos, como a
// linha de tabela maior que a página; o que cabe continua indivisível.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

/// [n] versos, um parágrafo cada.
String _verses(int n, [String tag = 'verso']) =>
    [for (var i = 0; i < n; i++) '<p>$tag $i do poema</p>'].join();

/// Poema do PG (49326, 41827): contêiner centralizado com o poema em
/// `inline-block`.
String _poem(int n) =>
    '<p>antes</p><div style="text-align:center"><div '
    'style="display:inline-block;text-align:left">${_verses(n)}</div></div>'
    '<p>depois</p>';

/// Índice do PG (60990): `ul.plain` em `inline-block`.
String _index(int n) =>
    '<h2>Índice</h2><ul style="display:inline-block;list-style:none;'
    'text-align:justify">'
    '${[for (var i = 0; i < n; i++) '<li>Entrada $i, página ${i + 3}</li>'].join()}'
    '</ul><p>depois</p>';

/// Colunas lado a lado do PG (71280, 57936): dois `inline-block` de 42%.
String _columns(int n) =>
    '<div><div style="display:inline-block;width:42%">${_verses(n, 'esq')}'
    '</div> <div style="display:inline-block;width:42%;border-left:1px '
    'solid">${_verses(n, 'dir')}</div></div><p>depois</p>';

/// Pagina [body] e confere a conservação; devolve o capítulo e o
/// resultado.
({TestChapter c, PaginatedChapter r, ConservationReport report}) _run(
  String body, {
  String css = 'body{margin:0}',
  double w = kTestContentWidth,
  double h = kTestContentHeight,
}) {
  final c = chapter(body, css: css);
  final r = paginate(c.document, c.styled, width: w, height: h);
  final report = conservationOf(c, r.pages, r.diagnostics);
  expectConserved(report, context: body);
  return (c: c, r: r, report: report);
}

/// Os `layout.oversizedContent` de [r].
List<String> _oversized(PaginatedChapter r) => [
  for (final d in r.diagnostics)
    if (d.code == DiagnosticCodes.layoutOversizedContent) d.message,
];

/// Índices das páginas com algum trecho de texto do nó cujo texto começa
/// com [prefix].
List<int> _pagesWith(TestChapter c, PaginatedChapter r, String prefix) {
  final t = c.document.tree;
  return [
    for (var i = 0; i < r.pages.length; i++)
      if (r.pages[i].positions.any(
        (p) =>
            p.end > p.start &&
            t.kindOf(p.node) == NodeKind.text &&
            t.textOf(p.node).startsWith(prefix),
      ))
        i,
  ];
}

/// Trechos de texto que passam do recorte vertical da página (recortados
/// na borda): "página: texto".
List<String> _clipped(TestChapter c, PaginatedChapter r) {
  final t = c.document.tree;
  return [
    for (var i = 0; i < r.pages.length; i++)
      for (final p in r.pages[i].positions)
        if (p.end > p.start &&
            t.kindOf(p.node) == NodeKind.text &&
            t.textOf(p.node).substring(p.start, p.end).trim().isNotEmpty &&
            (p.rect.top < r.pages[i].clip.top - 0.5 ||
                p.rect.bottom > r.pages[i].clip.bottom + 0.5))
          '$i: ${t.textOf(p.node).substring(p.start, p.end)}',
  ];
}

void main() {
  group('inline-block mais alto que a página é partido, não cortado', () {
    for (final (name, body, first, last) in [
      ('poema centralizado (49326)', _poem(80), 'verso 0 ', 'verso 79 '),
      (
        'índice em ul inline-block (60990)',
        _index(120),
        'Entrada 0,',
        'Entrada 119,',
      ),
      ('colunas lado a lado (71280)', _columns(50), 'dir 0 ', 'dir 49 '),
    ]) {
      test(name, () {
        final x = _run(body);
        expect(
          x.report.exceptions,
          isEmpty,
          reason: 'nada pode ser isento: o texto todo aparece',
        );
        expect(_oversized(x.r), isEmpty);
        expect(_clipped(x.c, x.r), isEmpty);
        final firstPages = _pagesWith(x.c, x.r, first);
        final lastPages = _pagesWith(x.c, x.r, last);
        expect(firstPages, hasLength(1));
        expect(lastPages, hasLength(1));
        expect(lastPages.single, greaterThan(firstPages.single + 1));
        expect(
          _pagesWith(x.c, x.r, 'depois').single,
          greaterThanOrEqualTo(lastPages.single),
        );
        // Começa na página do que vem antes (não deixa a página em branco).
        expect(firstPages.single, 0);
      });
    }

    test('com fonte grande (o mesmo livro no app) nada se perde', () {
      final x = _run(_poem(40), css: 'body{margin:0;font-size:40px}');
      expect(x.report.exceptions, isEmpty);
      expect(_oversized(x.r), isEmpty);
      expect(_clipped(x.c, x.r), isEmpty);
    });

    test('índice de 1.500 entradas a 32 px numa página de 360 × 640: o '
        'átomo partido não tem teto de páginas de conteúdo', () {
      final x = _run(
        _index(1500),
        css: 'body{margin:0;font-size:32px}',
        w: 360,
        h: 640,
      );
      expect(x.report.exceptions, isEmpty);
      expect(_oversized(x.r), isEmpty);
      expect(_pagesWith(x.c, x.r, 'Entrada 1499,'), hasLength(1));
    });

    test('página pequena (250 × 320)', () {
      final x = _run(_index(60), w: 250, h: 320);
      expect(x.report.exceptions, isEmpty);
      expect(_oversized(x.r), isEmpty);
    });

    test('posições: o início de cada página cresce e nenhum trecho é mais '
        'alto que a página (seleção e toque não acham a linha partida em '
        'outra página)', () {
      final x = _run(_poem(80));
      final t = x.c.document.tree;
      for (var i = 1; i < x.r.pages.length; i++) {
        expect(
          x.r.pages[i].start.node,
          greaterThan(x.r.pages[i - 1].start.node),
          reason: 'página $i',
        );
      }
      for (var i = 0; i < x.r.pages.length; i++) {
        final page = x.r.pages[i];
        for (final p in page.positions) {
          expect(
            p.rect.top >= page.clip.top - 0.5 &&
                p.rect.bottom <= page.clip.bottom + 0.5,
            isTrue,
            reason: 'página $i: ${p.rect} fora de ${page.clip}',
          );
        }
        // O início da página é o primeiro texto dela.
        final texts = [
          for (final p in page.positions)
            if (p.end > p.start && t.kindOf(p.node) == NodeKind.text) p.node,
        ];
        expect(page.start.node, lessThanOrEqualTo(texts.reduce(_min)));
      }
    });

    test('mais alto que 64 páginas: sem teto de conteúdo, tudo aparece', () {
      final x = _run(_poem(1100));
      expect(_oversized(x.r), isEmpty);
      expect(x.report.exceptions, isEmpty);
      expect(_pagesWith(x.c, x.r, 'verso 0 ').single, 0);
      expect(_pagesWith(x.c, x.r, 'verso 1099 '), hasLength(1));
    });
  });

  group('custo limitado (fuzz de estilos extremos, documento 640)', () {
    test('padding de baixo enorme no inline-block partido, dentro de bloco '
        'com fundo: no máximo 64 páginas seguidas só de fatias, e o '
        'conteúdo segue', () {
      final x = _run(
        '<div style="background:#eee"><span style="display:inline-block;'
        'padding-bottom:1e8px;border-bottom:2px solid">${_verses(30)}'
        '</span></div><p>depois</p>',
      );
      expect(x.r.pages.length, lessThan(3 * 64));
      expect(_pagesWith(x.c, x.r, 'verso 29 '), hasLength(1));
      expect(_pagesWith(x.c, x.r, 'depois'), hasLength(1));
      expect(_oversized(x.r), contains(contains('o resto é pulado')));
    });

    test('caixa com borda enorme dentro do átomo partido: a parte pulada '
        'do vão é relatada na própria caixa (fuzz, documento 371)', () {
      _run(
        '<div><span style="display:inline-block">${_verses(5)}<div '
        'style="border:1e6px solid black">dentro</div>${_verses(5, 'coda')}'
        '</span></div><p>depois</p>',
      );
    });

    test('lista num float além do teto de 64 páginas: os marcadores que '
        'faltam são dos itens não postos, isentos (fuzz, documento 705)', () {
      final x = _run(
        '<div style="float:left"><ul>'
        '${[for (var i = 0; i < 400; i++) '<li>item $i</li>'].join()}'
        '</ul></div>',
        h: 100,
      );
      expect(_oversized(x.r), [contains('mais alto que 64 páginas')]);
      expect(x.report.exceptions, isNotEmpty);
    });

    test('verificador: um marcador perdido de verdade não fica isento por '
        'outro item do mesmo estilo sob corte', () {
      final c = chapter(
        '<ul><li>solto</li></ul><div style="float:left"><ul>'
        '${[for (var i = 0; i < 400; i++) '<li>item $i</li>'].join()}'
        '</ul></div>',
        css: 'body{margin:0}',
      );
      final r = paginate(c.document, c.styled, height: 100);
      expect(conservationOf(c, r.pages, r.diagnostics).violations, isEmpty);
      // Some o marcador do item que foi posto (o primeiro da página 0).
      var dropped = false;
      final pages = [
        for (final p in r.pages)
          PageContent(
            paragraphs: p.paragraphs,
            sources: p.sources,
            items: [
              for (final i in p.items)
                if (dropped || i is! ListMarkerItem)
                  i
                else if (!(dropped = true))
                  i,
            ],
            positions: p.positions,
            clip: p.clip,
            start: p.start,
            styleEpoch: p.styleEpoch,
          ),
      ];
      expect(dropped, isTrue);
      final report = conservationOf(c, pages, r.diagnostics);
      expect(
        report.violations.map((v) => v.kind),
        contains(ConservationKind.markerMissing),
      );
    });

    test('vão de margem entre versos maior que a página: as páginas do vão '
        'saem com o fundo do átomo e o texto continua', () {
      final x = _run(
        '<div><span style="display:inline-block;background:#eee">'
        '${_verses(10)}<p style="margin-top:3000px">fim do poema</p>'
        '${_verses(10, 'coda')}</span></div>',
      );
      expect(x.report.exceptions, isEmpty);
      expect(_oversized(x.r), isEmpty);
      expect(_pagesWith(x.c, x.r, 'coda 9 '), hasLength(1));
    });
  });

  group('item interno mais alto que a página', () {
    test('inline-block aninhado recortado: a isenção é só a do item, não a '
        'do poema todo', () {
      final x = _run(
        '<div><div style="display:inline-block">${_verses(5)}<div><span '
        'style="display:inline-block;border:2px solid">${_verses(40, 'nota')}'
        '</span></div>${_verses(5, 'coda')}</div></div>',
      );
      final t = x.c.document.tree;
      int nodeOf(String prefix) {
        for (var n = 0; n < t.nodeCount; n++) {
          if (t.kindOf(n) == NodeKind.text && t.textOf(n).startsWith(prefix)) {
            return n;
          }
        }
        return -1;
      }

      final items = [
        for (final d in x.r.diagnostics)
          if (d.message.startsWith('item de caixa em linha')) d.location,
      ];
      expect(items, hasLength(1));
      final m = RegExp(r'range=(\d+):\d+-(\d+):').firstMatch(items.single!)!;
      final from = int.parse(m[1]!);
      final to = int.parse(m[2]!);
      // Os versos antes e a coda depois do item continuam cobrados.
      expect(nodeOf('verso 4 '), lessThan(from));
      expect(nodeOf('coda 0 '), greaterThan(to));
      // Só o que falta do átomo aninhado (caixa e conteúdo) é isento.
      expect(
        x.report.exceptions.where(
          (e) => e.node < from || e.node > nodeOf('nota 39 '),
        ),
        isEmpty,
      );
    });
  });

  group('vizinhos: o que cabe continua como antes', () {
    test('inline-block que cabe na página é indivisível: vai inteiro para a '
        'seguinte', () {
      final x = _run(
        '${_verses(10, 'texto')}<div><div style="display:inline-block">'
        '${_verses(12)}</div></div>',
      );
      final first = _pagesWith(x.c, x.r, 'verso 0 ');
      final last = _pagesWith(x.c, x.r, 'verso 11 ');
      expect(first, [1]);
      expect(last, [1]);
      expect(_oversized(x.r), isEmpty);
    });

    test('break-inside: avoid em volta de um inline-block que cabe continua '
        'respeitado', () {
      final x = _run(
        '${_verses(10, 'texto')}<div style="break-inside:avoid"><p>título'
        '</p><div style="display:inline-block">${_verses(8)}</div></div>',
      );
      expect(_pagesWith(x.c, x.r, 'título'), [1]);
      expect(_pagesWith(x.c, x.r, 'verso 7 '), [1]);
      expect(_oversized(x.r), isEmpty);
    });

    test('inline-block alto com break-inside: avoid é partido (não cabe em '
        'página nenhuma) sem perder texto', () {
      final x = _run(
        '<div style="text-align:center"><div style="display:inline-block;'
        'break-inside:avoid">${_verses(60)}</div></div>',
      );
      expect(x.report.exceptions, isEmpty);
      expect(_pagesWith(x.c, x.r, 'verso 59 ').single, greaterThan(1));
    });

    test('texto visível ao lado do átomo alto: a linha ainda é recortada '
        'como último recurso, relatada (pendência), sem falha', () {
      final x = _run(
        '<p>rótulo <span style="display:inline-block">${_verses(60)}'
        '</span></p>',
      );
      expect(
        _oversized(x.r),
        contains(contains('linha mais alta que a página')),
      );
    });
  });
}

int _min(int a, int b) => a < b ? a : b;
