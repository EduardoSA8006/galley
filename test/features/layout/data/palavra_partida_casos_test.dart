// Palavra que não cabe na linha (issue 112): os casos de borda, com o
// medidor real. O que não é palavra de texto corrido (endereço, código,
// número) não ganha hífen; o corte respeita grafemas, estilos, direção e
// alinhamento; o hífen inserido não é texto do livro; a linha não depende do
// pedaço medido nem do modo de leitura.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reading/domain/page_semantics.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/real_fonts.dart';

const FontContext _fonts = FontContext(fallbackFamilies: [kArabic, kCjk]);

/// Capítulo com [html] num `div` de [width] px, corpo 29 px.
TestChapter _chapter(
  String html, {
  double width = 125,
  String lang = 'pt',
  String css = '',
}) => chapter(
  '<div class="w" lang="$lang">$html</div>',
  css:
      'body{margin:0;font-family:"Serif";font-size:29px} '
      '.w{width:${width}px} p,pre{margin:0;font-family:"Serif"} $css',
);

/// Páginas de [c] pelo `FlowLayouter`, com pedaços de [chunk] caracteres.
List<PageContent> _flow(
  TestChapter c, {
  int chunk = 6000,
  double height = kTestContentHeight,
  DiagnosticSink sink = const NullDiagnosticSink(),
  TextMeasurer measurer = const FlutterTextMeasurer(),
}) {
  final flow = FlowLayouter(
    c.boxes(),
    c.document,
    c.styled,
    LayoutContext(
      measurer: measurer,
      fonts: _fonts,
      imageSizes: const {'OEBPS/text/a.png': ImageSize(60, 50)},
      viewportWidth: 448,
      viewportHeight: 624,
      sink: sink,
      chunkChars: chunk,
      hyphenation: HyphenationContext(HyphenationCatalog.forLanguage),
    ),
    spineIndex: 0,
    contentWidth: kTestContentWidth,
    fragmentainerHeight: height,
  );
  final pages = <PageContent>[];
  for (var guard = 0; ; guard++) {
    if (guard > 100000) throw StateError('o fluxo não termina');
    final s = flow.unit();
    if (s is FlowPage) pages.add(s.page);
    if (s is FlowEnd) break;
  }
  return pages;
}

/// O medidor real, contando os caracteres medidos.
final class _CountingMeasurer implements TextMeasurer {
  int chars = 0;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    chars += spec.text.length;
    return const FlutterTextMeasurer().layout(spec, width);
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      const FlutterTextMeasurer().relayout(previous, width);
}

/// Uma linha pintada: o texto (sem U+00AD nem branco final), a caixa e o
/// parágrafo com o índice da linha nele.
typedef _Line = ({
  String text,
  double left,
  double right,
  double height,
  int paragraph,
  int line,
});

final RegExp _invisible = RegExp('[\u00AD\u200E\u200F\uFFFC]');

List<_Line> _lines(PageContent page) => [
  for (final item in page.items.whereType<TextLinesItem>())
    for (var l = item.firstLine; l < item.firstLine + item.lineCount; l++)
      () {
        final m = page.paragraphs[item.paragraph];
        final info = m.lineAt(l);
        return (
          text: m.spec.text
              .substring(info.start, info.end)
              .replaceAll(_invisible, '')
              .trimRight(),
          left: item.dx + info.left,
          right: item.dx + info.left + info.width,
          height: info.height,
          paragraph: item.paragraph,
          line: l,
        );
      }(),
];

List<String> _texts(List<PageContent> pages) => [
  for (final page in pages)
    for (final l in _lines(page)) l.text,
];

List<String> _of(
  String html, {
  double width = 125,
  String lang = 'pt',
  String css = '',
}) => [
  // Sem as linhas que só têm uma caixa (`inline-block`, recuo).
  for (final l in _texts(
    _flow(_chapter(html, width: width, lang: lang, css: css)),
  ))
    if (l.isNotEmpty) l,
];

final RegExp _alnum = RegExp(r'[\p{L}\p{N}]', unicode: true);

int _letters(String s) => _alnum.allMatches(s).length;

void main() {
  setUpAll(loadRealFonts);

  group('sem hífen inserido, por caractere, sem letra sozinha', () {
    const texts = {
      'endereço e travessão': 'www.exemplo.com–desenvolvimento',
      'endereço e reticências': 'https://a.com/abc…desenvolvimento',
      'reticências e endereço': 'desenvolvimento…www.exemplo.com',
      'e-mail e travessão': 'ana@exemplo.com—desenvolvimento',
      'caminho e reticências': 'textos/capitulo...desenvolvimento',
      'camelCase curto': 'minhaFuncaoDemorada',
      'PascalCase': 'MinhaClasseDemorada',
      'chamada': 'desenvolvimento(programadores)',
      'chamada sem argumento': 'desenvolvimento()',
      'chamada com uma letra': 'desenvolvimento(x)',
      'índice': 'desenvolvimento[programadores]',
      'índice zero': 'desenvolvimento[0]',
      'extensão': '.desenvolvimento',
      'seletor': ':desenvolvimento',
      '_ de um lado só': '_desenvolvimento',
      '_ dobrado': '__desenvolvimento__',
      'nota em identificador': 'minhaFuncaoDemorada[1]',
      'endereço': 'https://exemplo.com/desenvolvimento/programadores',
      'endereço sem esquema': 'www.desenvolvimento.com.br',
      'domínio': 'desenvolvimento.exemplo',
      'e-mail': 'desenvolvimento@programadores.com',
      'identificador com _': 'desenvolvimento_programadores',
      'identificador camelCase': 'desenvolvimentoProgramadores',
      'barra': 'desenvolvimento/programadores',
      'barra invertida': r'desenvolvimento\programadores',
      'número': '123456789012345678901',
      'letras e dígitos': 'desenvolvimento2programadores',
      'igual': 'desenvolvimento=programadores',
    };
    for (final MapEntry(:key, :value) in texts.entries) {
      for (final width in [90.0, 125.0, 141.0]) {
        test('$key, ${width.toInt()} px', () {
          for (final tag in ['p', 'h1']) {
            final lines = _of(
              '<$tag>$value</$tag>',
              width: width,
              css: 'h1{margin:0;font-size:29px;font-weight:400}',
            );
            expect(lines.join(), value);
            expect(lines.length, greaterThan(1));
            expect(_letters(lines.last), greaterThan(1), reason: '$lines');
          }
        });
      }
    }

    test('palavra dentro de <code>', () {
      final lines = _of(
        '<p><code>desenvolvimento</code></p>',
        css: 'code{font-family:"Serif"}',
      );
      expect(lines.join(), 'desenvolvimento');
      expect(_letters(lines.last), greaterThan(1));
    });

    test('família monoespaçada', () {
      final lines = _of(
        '<p><span class="c">desenvolvimento</span></p>',
        css: '.c{font-family:"Serif",monospace}',
      );
      expect(lines.join(), 'desenvolvimento');
    });
  });

  group('fica como o motor corta', () {
    test('pre e nowrap', () {
      expect(_of('<pre>Correntes</pre>'), ['Corrente', 's']);
      expect(_of('<p style="white-space:nowrap">Correntes</p>'), [
        'Corrente',
        's',
      ]);
    });

    test('hangul e tailandês', () {
      for (final (text, lang) in [
        ('한국어문장입니다한국어', 'ko'),
        ('ภาษาไทยภาษาไทยภาษาไทย', 'th'),
      ]) {
        final lines = _of('<p>$text</p>', lang: lang);
        expect(lines.length, greaterThan(1));
        expect(lines.join(), text);
      }
    });
  });

  group('pontuação e apóstrofo', () {
    test('a pontuação do fim acompanha a sílaba', () {
      expect(_of('<p>Correntes.</p>'), ['Corren-', 'tes.']);
      expect(_of('<p>“Correntes”!</p>'), ['“Corren-', 'tes”!']);
      // `Correntes` cabe em 137 px; só o ponto passaria.
      expect(_of('<p>Correntes.</p>', width: 137), ['Corren-', 'tes.']);
    });

    test('sem padrões, a pontuação não vai sozinha nem com uma letra', () {
      expect(_of('<p>Correntes.</p>', lang: 'eo', width: 137), [
        'Corrent',
        'es.',
      ]);
      expect(_of('<p>Correntes.</p>', lang: 'eo'), ['Corrent', 'es.']);
    });

    test('apóstrofo', () {
      final lines = _of('<p>l’extraordinaire</p>', lang: 'fr');
      expect(lines.first, endsWith('-'));
      expect(lines.join().replaceAll('-', ''), 'l’extraordinaire');
    });

    test('travessão colado: a quebra depois dele vale antes da sílaba', () {
      final lines = _of('<p>—Correntes—disse</p>');
      expect(lines, contains('Corren-'));
      expect(lines.join().replaceAll('-', ''), '—Correntes—disse');
    });
  });

  group('texto comum com notação em volta ganha hífen', () {
    // As linhas sem o `-` do fim devolvem o texto; todas as que partem uma
    // palavra terminam nele.
    void expectSyllables(String html, List<String> lines, {double? width}) =>
        test(html, () {
          expect(_of('<p>$html</p>', width: width ?? 125), lines);
        });

    expectSyllables('Capítulo&#160;Quebradas', ['Capítulo', 'Quebra-', 'das']);
    expectSyllables('Sr.&#160;Correntes', ['Sr.\u00A0Cor-', 'rentes']);
    expectSyllables('Sr.&#8239;Correntes', ['Sr.\u202FCor-', 'rentes']);
    expectSyllables('...Correntes', ['...Cor-', 'rentes']);
    expectSyllables('disse...Correntes', ['disse...', 'Corren-', 'tes']);
    expectSyllables('desenvolvimento[1]', ['desen-', 'volvi-', 'mento', '[1]']);
    expectSyllables('desenvolvimento.[12][13]', [
      'desen-',
      'volvi-',
      'mento.',
      '[12][13]',
    ]);
    expectSyllables('desenvolvimento¹', ['desen-', 'volvi-', 'mento¹']);
    expectSyllables('programador(es)', ['progra-', 'ma-', 'dor(es)']);
    expectSyllables('_Correntes_', ['_Corren-', 'tes_']);
    expectSyllables('“_Correntes_”,', ['“_Cor-', 'rentes_”,']);
    expectSyllables('--Correntes', ['--', 'Corren-', 'tes']);
    // Na dúvida, a prosa vence o código: `...` e `--` são reticências e
    // travessão em muitos livros.
    expectSyllables('--desenvolvimento', ['--desen-', 'volvi-', 'mento']);
    expectSyllables('casa--desenvolvimento', [
      'casa--de-',
      'senvolvi-',
      'mento',
    ]);
    expectSyllables('pois...desenvolvimento', [
      'pois...de-',
      'senvolvi-',
      'mento',
    ]);
    expectSyllables('Pois...Desenvolvimento', [
      'Pois...De-',
      'senvolvi-',
      'mento',
    ]);
    expectSyllables('1990–Correntes', ['1990–', 'Corren-', 'tes']);
    expectSyllables('S.A.—Correntes', ['S.A.—', 'Corren-', 'tes']);
    expectSyllables('MacGregorson', ['MacGre-', 'gorson']);
    expectSyllables('dell’«Indipendenza»', ['dell’«In-', 'dipen-', 'denza»']);
  });

  group('a pontuação que abre a palavra não fica sozinha na linha', () {
    for (final open in ['…', '...', '“', '«…']) {
      for (final lang in ['pt', 'eo']) {
        test('$open ($lang)', () {
          // Mais estreito, em pt, nem a primeira sílaba cabe com ela.
          for (var width = lang == 'pt' ? 110.0 : 75.0; width < 170; width++) {
            for (final before in ['', 'de ', 'de&#160;']) {
              final lines = _of(
                '<p>$before${open}Correntes</p>',
                lang: lang,
                width: width,
              );
              for (final l in lines) {
                expect(_letters(l), greaterThan(0), reason: '$width: $lines');
              }
            }
          }
        });
      }
    }
  });

  group('palavra que já traz hífen', () {
    test('hífen do livro: quebra nele, sem duplicar', () {
      expect(_of('<p>guarda-roupas</p>'), ['guarda-', 'roupas']);
    });

    test('parte maior que a linha: sílaba', () {
      expect(_of('<p>pós-desenvolvimento</p>'), [
        'pós-de-',
        'senvolvi-',
        'mento',
      ]);
    });

    test('U+00AD do livro que só não cabe pelo -: a linha refeita usa a '
        'sílaba', () {
      // `Corrente` cabe em 125 px, mas não com o `-`.
      expect(_of('<p>Corrente&#173;zinhas</p>').first, 'Corren-');
    });

    test('U+00AD do livro: a parte que não cabe usa a sílaba', () {
      final lines = _of('<p>desenvolvi&#173;mento</p>');
      expect(lines, ['desen-', 'volvi-', 'mento']);
    });
  });

  group('linha muito estreita', () {
    for (final css in ['', 'p{hyphens:auto}', 'p{text-align:justify}']) {
      for (final width in [0.0, 1.0, 17.0, 20.0, 35.0, 50.0]) {
        test('${width.toInt()} px "$css": termina e conserva o texto', () {
          final lines = _of(
            '<p>Correntes Quebradas</p>',
            width: width,
            css: css,
          );
          expect(lines, everyElement(isNotEmpty));
          expect(lines, isNot(contains('-')));
          expect(
            lines.join().replaceAll('-', '').replaceAll(' ', ''),
            'CorrentesQuebradas',
          );
        });
      }
    }

    test('sílaba mais larga que a linha: por caractere, sem uma letra só no '
        'fim', () {
      // `strengths` tem uma sílaba só.
      for (final css in ['', 'p{hyphens:auto}']) {
        final lines = _of('<p>strengths</p>', lang: 'en', width: 80, css: css);
        expect(lines.join(), 'strengths');
        expect(_letters(lines.last), greaterThan(1), reason: '$lines');
      }
    });

    test('grafemas compostos não se partem', () {
      const word = 'co\u0301rre\u0301nte\u0301s\u0327';
      for (final lang in ['eo', 'pt']) {
        for (var width = 1.0; width < 150; width += 7) {
          final lines = _of('<p>$word$word</p>', lang: lang, width: width);
          expect(lines.join().replaceAll('-', ''), '$word$word');
          for (final l in lines) {
            expect(
              l,
              isNot(matches(RegExp('^[\u0300-\u036F]'))),
              reason: '$width px: $lines',
            );
          }
        }
      }
    });

    test('emoji composto não se parte', () {
      const family = '\u{1F468}\u200D\u{1F469}\u200D\u{1F467}';
      const thumb = '\u{1F44D}\u{1F3FD}';
      const flag = '\u{1F1E7}\u{1F1F7}';
      const text = 'abc${family}de${thumb}f${flag}g';
      for (var width = 1.0; width < 200; width += 7) {
        final lines = _of('<p>$text</p>', lang: 'eo', width: width);
        expect(lines.join(), text);
        for (final l in lines) {
          expect(
            RegExp('^[\u200D\u{1F3FD}\u{1F1F7}]', unicode: true).hasMatch(l) ||
                l.endsWith('\u200D'),
            isFalse,
            reason: '$width px: $lines',
          );
        }
      }
    });

    test('letras fora do plano básico', () {
      const word = '\u{10400}\u{10401}\u{10402}\u{10403}\u{10404}\u{10405}';
      for (var width = 1.0; width < 200; width += 13) {
        final lines = _of('<p>$word</p>', lang: 'eo', width: width);
        expect(lines.join(), word);
        for (final l in lines) {
          expect(l.length.isEven, isTrue, reason: 'par partido: $width px');
        }
      }
    });
  });

  group('direção e alinhamento', () {
    test('palavra latina num parágrafo rtl: o - fica depois da última letra, '
        'dentro da caixa', () {
      final page = _flow(
        _chapter('<p dir="rtl">Correntes مرحبا</p>', width: 125),
      ).single;
      final first = _lines(page).first;
      expect(first.text, 'Corren-');
      expect(first.right, closeTo(125, 0.5));
      final m = page.paragraphs[first.paragraph];
      final dash = m.spec.text.indexOf('-');
      final hyphen = m.boxesFor(dash, dash + 1).single;
      final letter = m.boxesFor(dash - 1, dash).single;
      expect(hyphen.left, closeTo(letter.right, 0.5));
    });

    test('árabe: por caractere, alinhado à direita, sem letra sozinha', () {
      for (var width = 60.0; width < 120; width += 5) {
        final page = _flow(
          _chapter('<p dir="rtl">والاستقلالية</p>', width: width, lang: 'ar'),
        ).single;
        final lines = _lines(page);
        expect(lines.map((l) => l.text).join(), 'والاستقلالية');
        expect(_letters(lines.last.text), greaterThan(1));
        for (final l in lines) {
          expect(l.right, closeTo(width, 0.5));
        }
      }
    });

    test('justify: a linha com hífen chega à borda', () {
      final page = _flow(
        _chapter('<p style="text-align:justify">sim quebradas sim</p>'),
      ).single;
      final lines = _lines(page);
      expect(lines.first.text, 'sim que-');
      expect(lines.first.left, closeTo(0, 0.01));
      expect(lines.first.right, closeTo(125, 0.5));
    });

    test('centralizado: o - conta na largura', () {
      final lines = _lines(
        _flow(_chapter('<p style="text-align:center">Correntes</p>')).single,
      );
      expect(lines.first.text, 'Corren-');
      for (final l in lines) {
        expect(l.left, closeTo(125 - l.right, 0.5));
      }
    });

    test('text-indent e ::first-line', () {
      expect(_of('<p style="text-indent:25px">Correntes</p>', width: 131), [
        'Corren-',
        'tes',
      ]);
      expect(_of('<p style="text-indent:-10px">Correntes</p>'), [
        'Corren-',
        'tes',
      ]);
      expect(
        _of(
          '<p>Correntes Quebradas</p>',
          css: 'p::first-line{font-size:22px}',
          width: 100,
        ),
        ['Corren-', 'tes', 'Que-', 'bradas'],
      );
    });
  });

  group('caixas', () {
    test('ao lado de float: a palavra que cabe abaixo dele desce inteira', () {
      expect(
        _of(
          '<img src="a.png" style="float:left"/><p>Correntes</p>',
          width: 160,
        ),
        ['Correntes'],
      );
    });

    test('ao lado de float: a que não cabe em lugar nenhum usa a sílaba', () {
      expect(
        _of(
          '<img src="a.png" style="float:left"/>'
          '<p>Correntes Quebradas</p>',
        ),
        ['Corren-', 'tes Que-', 'bradas'],
      );
    });

    test('inline-block', () {
      expect(
        _of(
          '<p><span style="display:inline-block;width:125px">Correntes</span>'
          '</p>',
          width: 200,
        ),
        ['Corren-', 'tes'],
      );
    });

    test('célula de tabela', () {
      expect(
        _of(
          '<table style="width:125px;border-spacing:0"><tr>'
          '<td style="padding:0">Correntes</td></tr></table>',
          css: 'table{table-layout:fixed}',
        ),
        isNot(contains('s')),
      );
    });

    test('a largura mínima das colunas não muda', () {
      // Duas colunas numa tabela que cabe: cada uma do tamanho da palavra.
      final page = _flow(
        _chapter(
          '<table style="border-spacing:0"><tr>'
          '<td style="padding:0">Correntes</td>'
          '<td style="padding:0">Quebradas</td></tr></table>',
          width: 200,
        ),
      ).single;
      final lines = _lines(page);
      final m = page.paragraphs[lines.first.paragraph];
      expect(m.spec.text, isNot(contains('\u00AD')));
      expect(m.minIntrinsicWidth, closeTo(m.maxIntrinsicWidth, 1));
    });

    test('letra capitular em float', () {
      final lines = _of(
        '<p>Correntes Quebradas</p>',
        css: 'p::first-letter{float:left;font-size:58px;line-height:1}',
        width: 150,
      );
      expect(lines.join().replaceAll('-', ''), contains('orrentes'));
      expect(lines.where((l) => l != 'C' && _letters(l) < 2), isEmpty);
    });
  });

  group('palavra que atravessa estilos', () {
    test('a sílaba conta a palavra inteira', () {
      expect(_of('<p>Cor<em>ren</em>tes</p>'), ['Corren-', 'tes']);
      expect(_of('<p>Corr<em>entes</em></p>'), ['Corren-', 'tes']);
    });

    test('o - tem o estilo da última letra, não o da seguinte', () {
      final page = _flow(
        _chapter('<p>Corren<b class="g">tes</b></p>', css: '.g{font-size:9px}'),
      ).single;
      // 9 px: a palavra cabe; com 40 px, não.
      expect(_lines(page).map((l) => l.text), [
        'Corrente'
            's',
      ]);
      final big = _flow(
        _chapter(
          '<p>Corren<b class="g">tes</b></p>',
          css: '.g{font-size:40px}',
        ),
      ).single;
      final first = _lines(big).first;
      expect(first.text, 'Corren-');
      final m = big.paragraphs[first.paragraph];
      final dash = m.spec.text.indexOf('-');
      final run = m.spec.runs.firstWhere((r) => r.end > dash);
      expect(run.style.fontSize, 29);
      // A linha tem a altura do que ficou nela.
      expect(m.lineAt(0).height, lessThan(50));
      final spans = big.positions;
      expect(spans.first.rect.height, closeTo(m.lineAt(0).height, 0.5));
    });
  });

  group('leitor de tela: um parágrafo é uma leitura só', () {
    String read(List<PageContent> pages) =>
        [for (final p in pages) semanticsText(pageSemanticsParts(p))].join('|');

    const texts = {
      'pt': [
        'super-desenvolvimento',
        '…Correntes',
        '—Correntes—disse',
        'guarda-roupas de desenvolvimento',
        'o desenvolvimento extraordinariamente-longo dos programadores',
        'https://exemplo.com/desenvolvimento/programadores',
      ],
      'eo': [
        'desenvolvimentos',
        'super-desenvolvimentos',
        '…Correntes',
        'desenvolvimentos extraordinariamente longos',
        'https://exemplo.com/desenvolvimento/programadores',
      ],
      'ko': ['한국어문장입니다한국어 desenvolvimentos'],
    };
    for (final MapEntry(key: lang, value: list) in texts.entries) {
      for (final text in list) {
        test('$text ($lang)', () {
          for (final css in [
            '',
            'p{hyphens:auto}',
            'p{hyphens:none}',
            'p{text-align:justify}',
          ]) {
            for (var width = 45.0; width < 300; width += 8) {
              final pages = _flow(
                _chapter(
                  '<p>$text</p><p>$text</p>',
                  lang: lang,
                  width: width,
                  css: css,
                ),
                height: 1e5,
              );
              expect(read(pages), '$text\n$text', reason: '$width px "$css"');
            }
          }
        });
      }
    }

    test('as linhas de um parágrafo não se misturam com o que está nas '
        'caixas delas', () {
      for (final css in ['', 'p{hyphens:auto}']) {
        for (var width = 90.0; width < 300; width += 11) {
          final text = read(
            _flow(
              _chapter(
                '<p>Correntes<sup>1</sup> desenvolvimento '
                '<img src="a.png" alt="Mapa"/> quebradas</p><p>fim</p>',
                width: width,
                css: css,
              ),
              height: 1e5,
            ),
          );
          expect(
            text.split('\n').first,
            startsWith('Correntes1 desenvolvimento  quebradas'),
            reason: '$width px "$css"',
          );
          expect(text, contains('1'));
          expect(text, endsWith('\nfim'));
        }
      }
    });

    test('ao lado de float, e em pedaços', () {
      final text = List.filled(40, 'super-desenvolvimento é').join(' ');
      for (final chunk in [40, 200, 6000]) {
        final pages = _flow(
          _chapter(
            '<img src="a.png" style="float:left"/><p>$text</p>',
            width: 200,
          ),
          chunk: chunk,
        );
        for (final p in pages) {
          expect(
            semanticsText(pageSemanticsParts(p)),
            isNot(contains('\n')),
            reason: '$chunk',
          );
        }
      }
    });
  });

  group('o hífen inserido não é texto do livro', () {
    PageContent page() => _flow(_chapter('<p>Correntes Quebradas</p>')).single;

    /// Centro do `-` da primeira linha, na página.
    (double, double) dashOf(PageContent page) {
      final first = _lines(page).first;
      final item = page.items.whereType<TextLinesItem>().first;
      final m = page.paragraphs[first.paragraph];
      final dash = m.spec.text.indexOf('-');
      expect(dash, 6);
      final LayoutRect box = m.boxesFor(dash, dash + 1).single;
      return (
        item.dx + box.left + box.width / 2,
        item.dy + box.top + box.height / 2,
      );
    }

    test('toque no - pega a palavra da letra anterior', () {
      final p = page();
      final (x, y) = dashOf(p);
      final word = wordRangeAtPoint(p, x, y)!;
      expect((word.start.offset, word.end.offset), (0, 6));
      expect(positionAtPoint(p, x, y)!.offset, 6);
    });

    test('destaque da palavra: duas caixas, nenhuma sobre o -', () {
      final p = page();
      final node = p.positions.first.node;
      final rects = rectsForRange(
        p,
        DocumentPosition(0, node, 0),
        DocumentPosition(0, node, 9),
      );
      expect(rects, hasLength(2));
      expect(rects.first.right, lessThanOrEqualTo(dashOf(p).$1));
    });

    test('leitor de tela', () {
      expect(semanticsText(pageSemanticsParts(page())), 'Correntes Quebradas');
    });

    test('os trechos cobrem o texto sem buraco nem repetição', () {
      var at = 0;
      for (final s in page().positions) {
        expect(s.start, at);
        at = s.end;
      }
      expect(at, 'Correntes Quebradas'.length);
    });
  });

  test('idioma sem padrões não emite diagnóstico sem hyphens: auto', () {
    final sink = CollectingDiagnosticSink();
    _flow(_chapter('<p>Correntes</p>', lang: 'eo'), sink: sink);
    expect(
      sink.diagnostics.where(
        (d) => d.code == DiagnosticCodes.layoutHyphenationUnavailable,
      ),
      isEmpty,
    );
  });

  test('as linhas não dependem do tamanho do pedaço', () {
    final words = [
      for (var i = 0; i < 400; i++)
        const [
          'Correntes',
          'o',
          'desenvolvimento',
          'de',
          'a/b/desenvolvimento',
          'quebradas,',
          'é',
          'extraordinariamente',
        ][(i * 5 + i ~/ 7) % 8],
    ].join(' ');
    for (final style in ['', 'widows:4', 'text-align:justify']) {
      final c = _chapter('<p style="$style">$words</p>');
      List<Object> sig(int chunk) => [
        for (final p in _flow(c, chunk: chunk))
          [
            for (final s in p.positions)
              '${s.start}-${s.end}@${s.rect.top.toStringAsFixed(1)}',
          ].join(' '),
      ];
      final whole = sig(1 << 20);
      for (final chunk in [40, 200, 700, 1500]) {
        expect(sig(chunk), whole, reason: '$style, pedaço $chunk');
      }
    }
  });

  test('as linhas não dependem do pedaço: palavras de mais de 16 letras e '
      'endereço longo', () {
    const words = [
      'desenvolvimentistas',
      'o',
      'extraordinariamente',
      'de',
      'inconstitucionalissimamente',
      'é',
      'https://exemplo.com/desenvolvimento/programadores/extraordinarios?a=1',
      'anticonstitucionalmente,',
    ];
    final text = [
      for (var i = 0; i < 400; i++) words[(i * 5 + i ~/ 7) % words.length],
    ].join(' ');
    for (final lang in ['pt', 'eo']) {
      for (final width in [125.0, 210.0]) {
        final c = _chapter('<p>$text</p>', lang: lang, width: width);
        List<String> sig(int chunk) => [
          for (final p in _flow(c, chunk: chunk))
            for (final s in p.positions)
              '${s.start}-${s.end}@${s.rect.top.toStringAsFixed(1)}',
        ];
        final whole = sig(1 << 20);
        for (final chunk in [200, 347, 500, 811, 1300, 2500, 4000, 6000]) {
          final part = sig(chunk);
          for (var i = 0; i < whole.length; i++) {
            expect(
              i < part.length ? part[i] : null,
              whole[i],
              reason: '$lang, $width px, pedaço $chunk, linha $i',
            );
          }
          expect(part.length, whole.length);
        }
      }
    }
  });

  test('as linhas não dependem do pedaço: base64 e palavras que passam da '
      'linha por pouco', () {
    const alphabet =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    var seed = 7;
    int next(int n) => (seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF) % n;
    final base64 = [
      for (var i = 0; i < 9000; i++) alphabet[(next(1 << 20) >> 6) & 63],
    ].join();
    final words = [
      for (var i = 0; i < 500; i++)
        const [
          'é',
          'anticonstitucionalmente',
          'o',
          'Correntes,',
          'de',
        ][next(1 << 20) % 5],
    ].join(' ');
    for (final text in [base64, 'dados $base64', words]) {
      for (final width in [125.0, 160.0, 210.0]) {
        final c = _chapter('<p>$text</p>', lang: 'eo', width: width);
        List<int> ends(int chunk) => [
          for (final p in _flow(c, chunk: chunk))
            for (final s in p.positions) s.end,
        ];
        final whole = ends(1 << 20);
        for (final chunk in [200, 211, 223, 260, 347, 500, 900, 2500, 6000]) {
          expect(ends(chunk), whole, reason: '$width px, pedaço $chunk');
        }
      }
    }
  });

  test('parágrafo longo com toda palavra partida: o texto medido fica perto '
      'do tamanho dele', () {
    final text = List.filled(1000, 'desenvolvimento').join(' ');
    for (final css in ['', 'p{hyphens:auto}', 'p{widows:4}']) {
      final m = _CountingMeasurer();
      _flow(_chapter('<p>$text</p>', css: css), measurer: m);
      expect(m.chars, lessThan(20 * text.length), reason: css);
    }
  });

  test('páginas e rolagem: as mesmas linhas', () async {
    final c = _chapter(
      [
        for (var i = 0; i < 30; i++)
          '<h2>Correntes Quebradas</h2><p>O desenvolvimento '
              'extraordinariamente longo.</p>',
      ].join(),
    );
    Future<List<String>> run(ReadingMode mode) async {
      final p = BookPaginator(
        chapterCount: 1,
        provider: (_) async =>
            ChapterInput(document: c.document, styled: c.styled),
        measurer: const FlutterTextMeasurer(),
        config: LayoutConfig(
          viewportWidth: 448,
          viewportHeight: 624,
          mode: mode,
          fonts: _fonts,
        ),
        resources: (_) async => null,
        imageSizes: (_, _) async => const {},
        hyphenators: HyphenationCatalog.forLanguage,
      );
      while (await p.step(
            target: const DocumentPosition(0, 0, 0),
            budgetMicros: 1 << 30,
          ) !=
          LayoutStep.complete) {}
      // Uma linha na emenda de duas faixas da rolagem está nas duas.
      return {
        for (var i = 0; i < p.index.length; i++)
          for (final s in (await p.page(i)).positions)
            '${s.node}:${s.start}-${s.end}',
      }.toList();
    }

    final paged = await run(ReadingMode.singlePage);
    expect(paged.length, greaterThan(180), reason: 'nada foi partido');
    expect(await run(ReadingMode.scroll), paged);
  });
}
