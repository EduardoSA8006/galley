// Task 16b: as larguras intrínsecas medidas em unidades antes de abrir um
// bloco ([FlowLayouter.warmIntrinsics]) mantêm a geometria e o mesmo
// multiconjunto de diagnósticos do caminho antigo (medidas no lugar); só a
// ordem pode mudar.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import '../../../support/layout_fixture.dart';

typedef _Result = ({
  List<Diagnostic> diagnostics,
  List<(int, int, int, double, double)> lines,
  List<(int, LayoutRect)> images,
  int pages,
});

_Result _layout(String body, String css, {required bool warm}) {
  final c = chapter(body, css: css);
  final sink = CollectingDiagnosticSink();
  final flow = FlowLayouter(
    c.boxes(),
    c.document,
    c.styled,
    LayoutContext(
      measurer: FakeTextMeasurer(),
      fonts: const FontContext(),
      imageSizes: const {'OEBPS/text/larga.png': ImageSize(1200, 600)},
      viewportWidth: 448,
      viewportHeight: 624,
      sink: sink,
      // Sem padrões para nenhum idioma: `hyphens:auto` com `lang` relata
      // `layout.hyphenationUnavailable`.
      hyphenation: HyphenationContext((_) => null),
    ),
    spineIndex: 0,
    contentWidth: kTestContentWidth,
    fragmentainerHeight: kTestContentHeight,
    warmIntrinsics: warm,
  );
  final pages = <PageContent>[];
  for (var guard = 0; ; guard++) {
    expect(guard, lessThan(100000), reason: 'o fluxo não termina');
    final step = flow.step();
    if (step is FlowPage) pages.add(step.page);
    if (step is FlowEnd) break;
  }
  return (
    diagnostics: List.of(sink.diagnostics),
    lines: [
      for (var i = 0; i < pages.length; i++)
        for (final t in pages[i].items.whereType<TextLinesItem>())
          (i, t.firstLine, t.lineCount, t.dx, t.dy),
    ],
    images: [
      for (var i = 0; i < pages.length; i++)
        for (final t in pages[i].items.whereType<ImageItem>()) (i, t.rect),
    ],
    pages: pages.length,
  );
}

/// Multiconjunto (código, local) de [ds], ordenado.
List<String> _bag(List<Diagnostic> ds) =>
    [for (final d in ds) '${d.code} @ ${d.location}']..sort();

/// Multiconjunto (código, local, mensagem) de [ds], ordenado.
List<String> _fullBag(List<Diagnostic> ds) =>
    [for (final d in ds) '${d.code} @ ${d.location}: ${d.message}']..sort();

String _words(int n) => List.filled(n, 'palavra').join(' ');

void main() {
  final cases = <(String, String, String, Set<String>)>[
    (
      'espaçamento negativo + imagem ilegível em linha, body com margem',
      'body{margin:1em} p{margin:0}',
      '<p style="letter-spacing:-5em">${_words(40)}</p>'
          '<p>${_words(20)} <img src="sumida.png" alt="x"/> ${_words(20)}</p>',
      {
        DiagnosticCodes.layoutContentLimited,
        DiagnosticCodes.layoutImageUnreadable,
      },
    ),
    (
      'hifenização indisponível, body com margem',
      'body{margin:1em} p{margin:0}',
      '<p lang="it" style="hyphens:auto">${_words(40)}</p>'
          '<p lang="de" style="hyphens:auto">${_words(40)}</p>'
          '<p lang="it" style="hyphens:auto">${_words(10)}</p>',
      {DiagnosticCodes.layoutHyphenationUnavailable},
    ),
    (
      'div com margem envolvendo tudo: espaçamento, imagem e hifenização',
      'body{margin:0} p{margin:0} div{margin:0 2em}',
      '<div><p style="word-spacing:-50em">${_words(30)}</p>'
          '<p lang="fr" style="hyphens:auto">${_words(30)} '
          '<img src="a.png"/> ${_words(5)}</p>'
          '<p style="letter-spacing:-3em">${_words(30)}</p></div>',
      {
        DiagnosticCodes.layoutContentLimited,
        DiagnosticCodes.layoutImageUnreadable,
        DiagnosticCodes.layoutHyphenationUnavailable,
      },
    ),
    (
      // `layout.contentLimited` guarda a primeira mensagem por nó: a da
      // margem (em `_keepInside`), não a do espaçamento.
      'margem negativa e espaçamento negativo no mesmo nó',
      'body{margin:0} p{margin:0}',
      '<p style="letter-spacing:-5em;margin-left:-100px;padding-left:10px">${_words(40)}</p>'
          '<p>${_words(20)} <img src="b.png"/></p>',
      {
        DiagnosticCodes.layoutContentLimited,
        DiagnosticCodes.layoutImageUnreadable,
      },
    ),
    (
      'imagem mais larga que a coluna, body e blockquote com margem',
      'body{margin:0 10%} p{margin:0} blockquote{margin:0 20px}',
      '<p>${_words(200)}</p><p><img src="larga.png"/></p>'
          '<blockquote><p>${_words(200)} <img src="larga.png"/></p>'
          '<img style="display:block" src="larga.png"/></blockquote>'
          '<p>${_words(200)}</p>',
      {},
    ),
    (
      // A palavra fica para a medida no lugar, e ainda assim tira a margem.
      'imagem larga e palavra larga num parágrafo de espaçamento limitado',
      'body{margin:0 10%} p{margin:0}',
      '<p><span style="letter-spacing:-5em">xx</span> ${'a' * 45}</p>'
          '<p><img src="larga.png"/></p>',
      {DiagnosticCodes.layoutContentLimited},
    ),
    (
      'imagem larga com espaçamento negativo e imagem ilegível',
      'body{margin:0 10%} p{margin:0}',
      '<p style="letter-spacing:-5em">${_words(40)} '
          '<img src="larga.png"/></p>'
          '<p>${_words(20)} <img src="sumida.png" alt="x"/></p>',
      {
        DiagnosticCodes.layoutContentLimited,
        DiagnosticCodes.layoutImageUnreadable,
      },
    ),
  ];
  for (final (name, css, body, codes) in cases) {
    test('$name: a mesma geometria e o mesmo multiconjunto de '
        'diagnósticos com e sem aquecimento', () {
      final old = _layout(body, css, warm: false);
      final now = _layout(body, css, warm: true);
      // O caso exercita os diagnósticos que o aquecimento pode antecipar.
      expect({for (final d in old.diagnostics) d.code}, containsAll(codes));
      expect(now.pages, old.pages);
      expect(now.lines, old.lines);
      expect(now.images, old.images);
      // Nada perdido nem duplicado: o mesmo multiconjunto.
      expect(_bag(now.diagnostics), _bag(old.diagnostics));
      expect(_fullBag(now.diagnostics), _fullBag(old.diagnostics));
      // Sem duplicata de (código, local) que o caminho antigo não tenha.
      expect(
        _bag(now.diagnostics).toSet().length,
        _bag(old.diagnostics).toSet().length,
      );
      // Ordem determinística: duas execuções iguais.
      final again = _layout(body, css, warm: true);
      expect(
        [for (final d in again.diagnostics) '${d.code} ${d.location}'],
        [for (final d in now.diagnostics) '${d.code} ${d.location}'],
      );
    });
  }
}
