// Texto de leitura de uma página para a semântica (SP6 §8.10, Task 21):
// na ordem dos itens, sem o que não se vê (U+00AD da hifenização e do livro,
// U+FFFC do recuo e das caixas em linha), a palavra partida remontada e as
// imagens com `alt`; a origem de cada parte pelo `SourceMap` (SP7 §8.2a).
import 'dart:math' show min;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reading/domain/page_semantics.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/paint_fixture.dart' show realPages;
import '../../../support/real_fonts.dart';

const double _margin = 24;

/// Páginas de [body] com o medidor falso, área de conteúdo 400 × 576 com a
/// origem em (24, 24).
List<PageContent> _layout(
  String body, {
  String css = 'body{margin:0} p{margin:0}',
  bool hyphenate = false,
}) {
  final c = chapter(body, css: css);
  final boxes = c.boxes();
  final flow = FlowLayouter(
    boxes,
    c.document,
    c.styled,
    LayoutContext(
      measurer: FakeTextMeasurer(),
      fonts: const FontContext(),
      imageSizes: {
        for (final p in boxes.imagePaths) p: const ImageSize(120, 80),
      },
      viewportWidth: 448,
      viewportHeight: 624,
      sink: const NullDiagnosticSink(),
      bookLanguage: hyphenate ? 'pt' : null,
      hyphenation: hyphenate
          ? HyphenationContext(HyphenationCatalog.forLanguage)
          : null,
    ),
    spineIndex: 0,
    contentWidth: kTestContentWidth,
    fragmentainerHeight: kTestContentHeight,
    originLeft: _margin,
    originTop: _margin,
  );
  final pages = <PageContent>[];
  for (var guard = 0; ; guard++) {
    expect(guard, lessThan(100000), reason: 'o fluxo não termina');
    final step = flow.step();
    if (step is FlowPage) pages.add(step.page);
    if (step is FlowEnd) break;
  }
  return pages;
}

String _text(List<SemanticsPart> parts) =>
    parts.whereType<TextPart>().map((p) => p.text).join('\n');

void main() {
  test('hyphens:auto (pt): sem U+00AD e a palavra partida remontada', () {
    final words = List.generate(
      300,
      (i) => i.isEven ? 'extraordinariamente' : 'de',
    ).join(' ');
    final pages = _layout(
      '<p lang="pt">$words</p>',
      css: 'body{margin:0} p{margin:0; hyphens:auto}',
      hyphenate: true,
    );
    final page = pages.first;
    // A linha partida no hífen suave é remontada com um `-` que não está no
    // texto do nó (senão o teste não prova nada).
    var broken = 0;
    for (final m in page.paragraphs) {
      final t = m.spec.text;
      if (t.endsWith('-') && t.contains('\u00AD')) broken++;
    }
    expect(broken, greaterThan(3), reason: 'sem linha remontada com hífen');

    final parts = pageSemanticsParts(page);
    expect(parts, hasLength(1), reason: 'um parágrafo só: $parts');
    final text = _text(parts);
    expect(text, isNot(contains('\u00AD')));
    expect(text, isNot(contains('\uFFFC')));
    expect(text, isNot(contains('-')));
    // Só palavras inteiras (a última da página pode estar cortada).
    final tokens = text.split(RegExp(r'\s+'));
    for (final t in tokens.take(tokens.length - 1)) {
      expect(t, anyOf('extraordinariamente', 'de'));
    }
    expect(text, startsWith('extraordinariamente de extraordinariamente'));
    expect(parts.whereType<TextPart>().every((p) => !p.rtl), isTrue);
  });

  test('a página seguinte começa onde a anterior parou (sem repetir as '
      'linhas fora do recorte)', () {
    final words = List.generate(1200, (i) => 'p$i').join(' ');
    final pages = _layout('<p>$words</p>');
    expect(pages.length, greaterThan(1));
    final a = _text(pageSemanticsParts(pages[0])).split(RegExp(r'\s+'));
    final b = _text(pageSemanticsParts(pages[1])).split(RegExp(r'\s+'));
    expect(a.first, 'p0');
    final next = int.parse(a.last.substring(1)) + 1;
    expect(b.first, 'p$next');
  });

  test('<img alt="Mapa"> vira ImagePart no lugar certo; sem alt, omitida', () {
    final pages = _layout(
      '<p>Antes da figura.</p>'
      '<div><img src="a.png" alt="Mapa"/></div>'
      '<div><img src="b.png"/></div>'
      '<div><img src="c.png" alt=""/></div>'
      '<p>Depois da figura.</p>',
    );
    final parts = pageSemanticsParts(pages.first);
    expect(parts, hasLength(3));
    expect(parts[0], isA<TextPart>());
    expect((parts[0] as TextPart).text, 'Antes da figura.');
    expect(parts[1], isA<ImagePart>());
    final image = parts[1] as ImagePart;
    expect(image.alt, 'Mapa');
    expect(image.rect, isNotNull);
    expect(image.rect!.width, closeTo(120, 1e-6));
    expect((parts[2] as TextPart).text, 'Depois da figura.');
  });

  test('tabela que vale ampliar: as mesmas partes da que não vale', () {
    String table(String role) =>
        '<p>antes</p><table role="$role"><tr><td>${wordsForLines(6)}</td>'
        '<td>b</td></tr><tr><td>c</td><td>d <img src="m.png" alt="Mapa"/>'
        '</td></tr></table><p>depois</p>';
    final page = _layout(table('grid')).single;
    final plain = _layout(table('none')).single;
    expect(page.items.whereType<TableRegionItem>(), hasLength(1));
    expect(plain.items.whereType<TableRegionItem>(), isEmpty);
    String read(PageContent p) => pageSemanticsParts(p).join('\n');
    expect([
      for (final p in pageSemanticsParts(page)) p.runtimeType,
    ], contains(ImagePart));
    expect(_text(pageSemanticsParts(page)), _text(pageSemanticsParts(plain)));
    expect(read(page), read(plain));
  });

  test('dois parágrafos de várias linhas → duas partes; quebra em hífen '
      'de verdade fica', () {
    final pages = _layout(
      '<p>${List.filled(30, 'um').join(' ')}</p>'
      '<p>${List.filled(30, 'dois').join(' ')} bem-vindo</p>',
    );
    final parts = pageSemanticsParts(pages.first).cast<TextPart>().toList();
    expect(parts, hasLength(2), reason: '$parts');
    expect(parts[0].text, List.filled(30, 'um').join(' '));
    expect(parts[1].text, '${List.filled(30, 'dois').join(' ')} bem-vindo');
  });

  test('lista numerada: o marcador é lido antes das linhas do item, numa '
      'parte fora do documento', () {
    final pages = _layout(
      '<ol><li>primeiro item</li><li>segundo item</li>'
      '<li>${List.filled(20, 'terceiro').join(' ')}</li></ol>'
      '<ul><li>sem número</li></ul>',
      css: 'body{margin:0} p{margin:0} ol,ul{margin:0; padding-left:40px}',
    );
    final parts = pageSemanticsParts(pages.first).cast<TextPart>().toList();
    expect(parts.take(2), [
      const TextPart('1. ', fromDocument: false),
      const TextPart('primeiro item', continued: true),
    ]);
    expect(parts.where((p) => !p.fromDocument).map((p) => p.text), [
      '1. ',
      '2. ',
      '3. ',
      '• ',
    ]);
    expect(semanticsText(parts).split('\n'), [
      '1. primeiro item',
      '2. segundo item',
      '3. ${List.filled(20, 'terceiro').join(' ')}',
      '• sem número',
    ]);
  });

  test('hyphens:manual: o U+00AD do livro não entra no rótulo — inteiro ou '
      'partido na linha', () {
    for (final width in ['auto', '64px']) {
      final pages = _layout(
        '<p>extra\u00ADordinário</p>',
        css: 'body{margin:0} p{margin:0; width:$width; hyphens:manual}',
      );
      final parts = pageSemanticsParts(pages.single);
      expect(parts, [const TextPart('extraordinário')], reason: width);
      expect(semanticsText(parts), 'extraordinário', reason: width);
    }
  });

  test('rtl com palavra latina partida em U+00AD: a marca de direção da '
      'linha remontada não entra no rótulo, e a palavra fica inteira', () {
    const body = 'אבג דהו extra\u00ADordinário זחט';
    var remounted = 0;
    for (var w = 60; w <= 200; w += 4) {
      final pages = _layout(
        '<p dir="rtl">$body</p>',
        css: 'body{margin:0} p{margin:0; width:${w}px; hyphens:manual}',
      );
      for (final page in pages) {
        for (final m in page.paragraphs) {
          if (m.spec.text.contains('\u200E')) remounted++;
        }
      }
      final text = semanticsText([
        for (final page in pages) ...pageSemanticsParts(page),
      ]);
      expect(text, isNot(contains('\u200E')), reason: 'largura $w');
      expect(text, isNot(contains('\u200F')), reason: 'largura $w');
      expect(text, contains('extraordinário'), reason: 'largura $w');
      expect(text, isNot(contains('-')), reason: 'largura $w');
    }
    expect(remounted, greaterThan(0), reason: 'nenhuma linha com a marca');
  });

  test('text-transform:uppercase: "straße" → rótulo "STRASSE" (o texto '
      'pintado), do documento', () {
    final pages = _layout(
      '<p>straße</p>',
      css: 'body{margin:0} p{margin:0; text-transform:uppercase}',
    );
    expect(pageSemanticsParts(pages.single), [const TextPart('STRASSE')]);
  });

  test('texto gerado (::before) e anotação de ruby: partes fora do '
      'documento, coladas à leitura', () {
    final pages = _layout(
      '<p class="c">um</p><p><ruby>漢<rt>かん</rt></ruby>字</p>',
      css: 'body{margin:0} p{margin:0} .c::before{content:"Cap. "}',
    );
    final parts = pageSemanticsParts(pages.single).cast<TextPart>().toList();
    expect(parts.take(2), [
      const TextPart('Cap. ', fromDocument: false),
      const TextPart('um', continued: true),
    ]);
    expect(semanticsText(parts).split('\n').first, 'Cap. um');
    final annotation = parts.where((p) => p.text == 'かん').single;
    expect(annotation.fromDocument, isFalse);
    expect(
      parts.where((p) => p.fromDocument).map((p) => p.text).join(),
      allOf(contains('漢'), contains('字'), isNot(contains('か'))),
    );
  });

  group('sup e sub são lidos no lugar', () {
    for (final (name, body, expected) in [
      (
        'índice de fórmula',
        'a fórmula H<sub>2</sub>O agora',
        'a fórmula H2O agora',
      ),
      (
        'chamada de nota',
        'uma nota<sup>[39]</sup> e mais',
        'uma nota[39] e mais',
      ),
      (
        'os dois no mesmo parágrafo',
        'Veja a nota<sup>[39]</sup> e a fórmula H<sub>2</sub>O agora.',
        'Veja a nota[39] e a fórmula H2O agora.',
      ),
    ]) {
      test(name, () {
        final parts = pageSemanticsParts(_layout('<p>$body</p>').single);
        expect(semanticsText(parts), expected);
      });
    }

    test('na linha dele, num parágrafo de várias linhas', () {
      final filler = List.filled(30, 'um').join(' ');
      final parts = pageSemanticsParts(
        _layout('<p>$filler H<sub>2</sub>O $filler</p>').single,
      );
      expect(semanticsText(parts), '$filler H2O $filler');
    });

    for (final (name, body, expected) in [
      ('no começo do parágrafo', '<p><sup>1</sup> Nota</p>', '1 Nota'),
      (
        'no fim do parágrafo: o seguinte é outra leitura',
        '<p>fim<sup>1</sup></p><p>outro</p>',
        'fim1\noutro',
      ),
      (
        'com branco dentro, no fim do parágrafo',
        '<p>fim<sup>1&#160;</sup></p><p>outro</p>',
        'fim1\noutro',
      ),
      ('parágrafo só com sup', '<p><sup>1</sup></p><p>b</p>', '1\nb'),
      (
        'link em volta e link dentro',
        '<p>a<a href="#n"><sup>1</sup></a> b<sup><a href="#n">2</a></sup> c'
            '</p>',
        'a1 b2 c',
      ),
      (
        'sup dentro de sup',
        '<p>x<sup>a<sup>b</sup>c</sup> y<sup>d</sup></p>',
        'xabc yd',
      ),
      (
        'fração: sup e sub colados',
        '<p>3<sup>1</sup>⁄<sub>2</sub> kg</p>',
        '31⁄2 kg',
      ),
      (
        'células lado a lado, na mesma altura',
        '<table><tr><td>H<sub>2</sub>O</td><td>CO<sub>3</sub></td></tr>'
            '<tr><td>x<sup>4</sup></td><td>y<sup>5</sup></td></tr></table>',
        'H2O\nCO3\nx4\ny5',
      ),
      (
        'item de lista',
        '<ol><li>H<sub>2</sub>O</li><li><sup>3</sup>He</li></ol>',
        '1. H2O\n2. 3He',
      ),
      (
        'parágrafo rtl: a ordem é a do texto, não a da tela',
        '<p dir="rtl">אבג<sup>1</sup> דהו<sup>2</sup> זחט</p>',
        'אבג1 דהו2 זחט',
      ),
      (
        'capitular',
        '<p><span class="cap">E</span>ra H<sub>2</sub>O ali</p>',
        'E\nra H2O ali',
      ),
    ]) {
      test(name, () {
        final pages = _layout(
          body,
          css:
              'body{margin:0} p{margin:0} ol{margin:0; padding-left:40px} '
              '.cap{float:left; font-size:3em}',
        );
        expect(semanticsText(pageSemanticsParts(pages.single)), expected);
      });
    }

    test('float na mesma altura: cada sup fica com o texto dele', () {
      for (final side in ['left', 'right']) {
        final pages = _layout(
          '<p>um<span class="f">nota<sup>9</sup> fim</span> H<sub>2</sub>O'
          '</p>',
          css: 'body{margin:0} p{margin:0} .f{float:$side; width:120px}',
        );
        final text = semanticsText(pageSemanticsParts(pages.single));
        expect(text.split('\n'), hasLength(2), reason: '$side: $text');
        expect(text, contains('nota9 fim'), reason: side);
        expect(text, contains('um H2O'), reason: side);
      }
    });

    test('ruby e inline-block no mesmo parágrafo: todos ficam', () {
      final pages = _layout(
        '<p>a<sup>1</sup> <ruby>漢<rt>かん</rt></ruby> '
        '<span class="b">caixa<sub>7</sub></span> z<sup>2</sup></p>',
        css: 'body{margin:0} p{margin:0} .b{display:inline-block}',
      );
      final text = semanticsText(pageSemanticsParts(pages.single));
      expect(text, startsWith('a1 '));
      expect(text, contains('z2'));
      expect(text, contains('caixa7'));
      for (final once in ['1', '2', '7', '漢', 'かん', 'caixa']) {
        expect(once.allMatches(text), hasLength(1), reason: '$once em $text');
      }
    });

    test('sub de um inline-block na mesma altura, posto antes: cada um com o '
        'seu dono', () {
      final pages = _layout(
        '<p>H<sub>2</sub>O <span class="b">n<sub>9</sub> fim</span> '
        'e<sub>5</sub> k</p>',
        css: 'body{margin:0} p{margin:0} .b{display:inline-block}',
      );
      final text = semanticsText(pageSemanticsParts(pages.single));
      expect(text.split('\n'), [matches(RegExp(r'^H2O +e5 k$')), 'n9 fim']);
    });

    test(
      'medidor real, justificado e rtl: no lugar em todas as linhas',
      () async {
        await loadRealFonts();
        // Poucas páginas: o paginador descarta as que saem da janela dele.
        for (final (dir, word) in [('ltr', 'palavra'), ('rtl', 'كلمة')]) {
          final html = [
            for (var i = 0; i < 120; i++) '$word<sup>[$i]</sup> H<sub>2</sub>O',
          ].join(' ');
          final pages = await realPages(
            chapter(
              '<p dir="$dir">$html</p>',
              css: 'body{margin:0} p{margin:0; text-align:justify}',
            ),
          );
          expect(pages.length, greaterThan(1), reason: dir);
          expect(
            [for (final p in pages) semanticsText(pageSemanticsParts(p))]
                .join(' '),
            [for (var i = 0; i < 120; i++) '$word[$i] H2O'].join(' '),
            reason: dir,
          );
        }
      },
    );

    test('sup só com imagem e sup vazio: nada some nem muda de lugar', () {
      final image = pageSemanticsParts(
        _layout(
          '<p>a<sup><img src="a.png" alt="Mapa"/></sup> b<sup>1</sup></p>'
          '<p>c</p>',
        ).single,
      );
      expect(semanticsText(image), 'a b1\nc');
      expect(image.whereType<ImagePart>().map((p) => p.alt), ['Mapa']);
      final empty = pageSemanticsParts(
        _layout('<p>a<sup></sup> b<sup></sup>c<sup>1</sup></p><p>d</p>').single,
      );
      expect(semanticsText(empty), 'a bc1\nd');
    });

    test('ruby dentro de sup e sup dentro de ruby: tudo lido uma vez', () {
      for (final (body, start) in [
        ('a<sup>x<ruby>漢<rt>かん</rt></ruby>y</sup> b<sup>1</sup>', 'axy b1'),
        ('a<ruby>漢<sup>x</sup>字<rt>かん</rt></ruby> b<sup>1</sup>', 'a b1'),
      ]) {
        final text = semanticsText(
          pageSemanticsParts(_layout('<p>$body</p>').single),
        );
        expect(text.split('\n').first, start);
        for (final once in ['漢', 'かん', 'x', '1']) {
          expect(once.allMatches(text), hasLength(1), reason: '$once em $text');
        }
        if (body.contains('字')) expect(text, contains('漢x字'));
      }
    });

    for (final (name, open, close) in [
      ('célula', '<table><tr><td>', '</td><td>lado</td></tr></table>'),
      ('float', '<div class="f">', '</div><p>lado</p>'),
    ]) {
      test('$name partido entre páginas: cada sup uma vez, no lugar', () {
        final words = [for (var i = 0; i < 400; i++) 'p$i<sup>[$i]</sup>q'];
        final pages = _layout(
          '$open<p>${words.join(' ')}</p>$close',
          css: 'body{margin:0} p{margin:0} .f{float:left; width:200px}',
        );
        expect(pages.length, greaterThan(1));
        // A linha cortada na borda de um float aparece nas duas páginas: a
        // repetição (o fim de uma igual ao começo da outra) conta uma vez.
        var all = '';
        for (final page in pages) {
          final text = semanticsText(pageSemanticsParts(page))
              // Depois de um parágrafo que segue na outra página, um espaço.
              .replaceAll(RegExp(r'[\n ]lado'), '')
              .replaceAll(' ', '');
          var overlap = min(all.length, text.length);
          while (overlap >= 4 && !all.endsWith(text.substring(0, overlap))) {
            overlap--;
          }
          all += overlap >= 4 ? text.substring(overlap) : text;
        }
        expect(all, [for (var i = 0; i < 400; i++) 'p$i[$i]q'].join());
      });
    }

    test('origem: o sup é do documento; o gerado, não', () {
      final pages = _layout(
        '<p>a<sup class="g">1</sup> b</p>',
        css:
            'body{margin:0} p{margin:0} .g::before{content:"["} '
            '.g::after{content:"]"}',
      );
      final parts = pageSemanticsParts(pages.single);
      expect(semanticsText(parts), 'a[1] b');
      expect(parts.cast<TextPart>().map((p) => (p.text, p.fromDocument)), [
        ('a', true),
        ('[', false),
        ('1', true),
        (']', false),
        (' b', true),
      ]);
    });

    test('em qualquer linha ou página (também justificado e hifenizado): '
        'nem some nem se repete', () {
      final html = StringBuffer();
      final plain = StringBuffer();
      for (var i = 0; i < 500; i++) {
        html.write('extraordinariamente$i<sup>[$i]</sup> H<sub>2</sub>O ');
        plain.write('extraordinariamente$i[$i] H2O ');
      }
      final expected = plain.toString().trim();
      for (final align in ['left', 'justify']) {
        for (final width in [233, 317, 400]) {
          for (final hyphenate in [false, true]) {
            final pages = _layout(
              '<p lang="pt">$html</p>',
              css:
                  'body{margin:0} p{margin:0; width:${width}px; '
                  'text-align:$align; hyphens:${hyphenate ? 'auto' : 'none'}}',
              hyphenate: hyphenate,
            );
            final reason = '$align $width $hyphenate';
            expect(pages.length, greaterThan(1), reason: reason);
            final text = [
              for (final p in pages) semanticsText(pageSemanticsParts(p)),
            ];
            for (final t in text) {
              expect(t, isNot(contains('\n')), reason: reason);
            }
            // Só a palavra partida entre duas páginas não leva espaço.
            expect(
              text.join().replaceAll(' ', ''),
              expected.replaceAll(' ', ''),
              reason: reason,
            );
          }
        }
      }
    });
  });

  group('parágrafo partido em vários medidos, sem espaço na emenda: uma '
      'leitura só', () {
    test('ao lado de um float', () {
      final text = '漢字仮名' * 75;
      final page = _layout(
        '<div class="f">F</div><p>$text</p>',
        css:
            'body{margin:0} p{margin:0} '
            '.f{float:left; width:100px; height:60px}',
      ).single;
      expect(page.paragraphs.length, greaterThan(2), reason: 'sem emenda');
      expect(semanticsText(pageSemanticsParts(page)), 'F\n$text');
    });

    test('parágrafo longo', () {
      final text = '漢字仮名' * 2250;
      final page = _layout(
        '<p>$text</p>',
        css: 'body{margin:0} p{margin:0; font-size:4px}',
      ).single;
      expect(page.paragraphs.length, greaterThan(1), reason: 'sem emenda');
      expect(semanticsText(pageSemanticsParts(page)), text);
    });
  });

  test('parágrafo rtl: TextPart.rtl', () {
    final pages = _layout('<p dir="rtl">שלום עולם</p><p>olá</p>');
    final parts = pageSemanticsParts(pages.first).cast<TextPart>();
    expect(parts.map((p) => (p.text, p.rtl)), [
      ('שלום עולם', true),
      ('olá', false),
    ]);
    expect(dominantRtl(parts.toList()), isTrue);
  });

  test('página vazia → nenhuma parte', () {
    final page = PageContent(
      paragraphs: const [],
      items: const [],
      positions: const [],
      clip: _layout('<p>x</p>').first.clip,
      start: _layout('<p>x</p>').first.start,
    );
    expect(pageSemanticsParts(page), isEmpty);
  });
}
