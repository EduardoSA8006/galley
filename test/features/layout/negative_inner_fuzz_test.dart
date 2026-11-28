// Fuzz das margens negativas internas (onda A2 do SP5): os padrões que o
// gerador do fuzz de estilos (fuzz_test.dart) não produz — "átomo com
// margem negativa interna" (inline-block, imagem em linha, legenda) e
// "borda + margem negativa no primeiro filho" (float, flow-root,
// inline-block, célula, bloco) — em contêineres variados (raiz, float,
// célula, float em célula, float em float), no topo e no meio da página.
// Gerador próprio: os documentos do fuzz de estilos, por semente, não
// mudam. Invariantes: sem exceção nem `layout.internalError`, o fluxo
// termina e nada some sem diagnóstico (conservação).
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';

import '../../support/conservation.dart';
import '../../support/layout_fixture.dart';

const Map<String, ImageSize?> _sizes = {
  'OEBPS/text/a.png': ImageSize(100, 100),
  'OEBPS/text/w.png': ImageSize(4000, 20),
};

const List<(double, double)> _pages = [
  (250, 320),
  (400, 576),
  (200, 100),
  (30, 40),
];

String _words(math.Random rnd, int n) =>
    List.generate(n, (i) => 'palavra${rnd.nextInt(100)}').join(' ');

/// Margem negativa: pequena, da ordem da página, ou enorme.
String _margin(math.Random rnd, double h) => switch (rnd.nextInt(4)) {
  0 => '-${1 + rnd.nextInt(20)}px',
  1 => '-${(h * (0.1 + rnd.nextDouble())).toStringAsFixed(1)}px',
  2 => '-${(h * (1 + 2 * rnd.nextDouble())).toStringAsFixed(1)}px',
  _ => '-1e6px',
};

/// Um átomo (ou legenda) com margem negativa interna.
String _atom(math.Random rnd, double h) {
  final m = _margin(rnd, h);
  final n = 1 + rnd.nextInt(90);
  final w = 40 + rnd.nextInt(260);
  return switch (rnd.nextInt(4)) {
    0 =>
      '<p>${rnd.nextBool() ? '${_words(rnd, rnd.nextInt(10))} ' : ''}'
          '<span style="display:inline-block;width:${w}px">'
          '<span style="display:block;margin-top:$m">${_words(rnd, n)}'
          '</span></span> fim</p>',
    1 =>
      '<p>${_words(rnd, rnd.nextInt(6))}<img src="a.png" '
          'style="margin-top:$m"/> fim</p>',
    2 =>
      '<table style="width:${w}px"><caption><div style="margin-top:$m">'
          '${_words(rnd, n)}</div></caption><tr><td>celula</td></tr></table>',
    _ =>
      '<p><span style="display:inline-block;width:${w}px;border:1px solid">'
          '<span style="display:block;margin-top:$m">${_words(rnd, n)}'
          '</span></span></p>',
  };
}

/// Uma caixa com borda cujo primeiro filho tem margem negativa.
String _bordered(math.Random rnd, double h) {
  final m = _margin(rnd, h);
  final inner = '<p style="margin-top:$m">${_words(rnd, rnd.nextInt(40))}</p>';
  final b = 'border:${1 + rnd.nextInt(3)}px solid';
  return switch (rnd.nextInt(5)) {
    0 =>
      '<div style="float:left;width:${20 + rnd.nextInt(80)}%;$b">$inner</div>',
    1 => '<div style="display:flow-root;$b">$inner</div>',
    2 =>
      '<p><span style="display:inline-block;width:100px;$b">'
          '<span style="display:block;margin-top:$m">'
          '${_words(rnd, rnd.nextInt(20))}</span></span></p>',
    3 => '<table><tr><td style="$b">$inner</td></tr></table>',
    _ => '<div style="$b">$inner</div>',
  };
}

/// [content] num contêiner sorteado.
String _contained(math.Random rnd, String content) => switch (rnd.nextInt(6)) {
  0 || 1 => content,
  2 => '<div style="float:left;width:${30 + rnd.nextInt(70)}%">$content</div>',
  3 => '<table><tr><td>$content</td></tr></table>',
  4 =>
    '<table><tr><td>x<div style="float:left;width:80%">$content</div>'
        '</td></tr></table>',
  _ =>
    '<div style="float:left;width:90%">x<div style="float:right;width:90%">'
        '$content</div></div>',
};

({String body, double width, double height}) _generate(math.Random rnd) {
  final (w, h) = _pages[rnd.nextInt(_pages.length)];
  final b = StringBuffer();
  final parts = 1 + rnd.nextInt(4);
  for (var i = 0; i < parts; i++) {
    // No meio da página, às vezes.
    if (rnd.nextInt(3) == 0) b.write('<p>${_words(rnd, rnd.nextInt(60))}</p>');
    final content = rnd.nextBool() ? _atom(rnd, h) : _bordered(rnd, h);
    b.write(_contained(rnd, content));
  }
  b.write('<p>depois</p>');
  return (body: b.toString(), width: w, height: h);
}

List<String> _fuzz(int seed, int docs) {
  final rnd = math.Random(seed);
  final bad = <String>[];
  for (var i = 0; i < docs; i++) {
    final doc = _generate(rnd);
    final tag = '[$i ${doc.width}×${doc.height}] ${doc.body}';
    try {
      final c = chapter(doc.body);
      final r = paginate(
        c.document,
        c.styled,
        width: doc.width,
        height: doc.height,
        imageSizes: _sizes,
      );
      if (r.diagnostics.any(
        (d) => d.code == DiagnosticCodes.layoutInternalError,
      )) {
        bad.add('$tag: erro interno');
      }
      final v = conservationOf(c, r.pages, r.diagnostics);
      if (v.violations.isNotEmpty) bad.add('$tag: ${v.describe()}');
    } on Object catch (e) {
      bad.add('$tag: exceção $e');
    }
  }
  return bad;
}

void main() {
  test('fuzz de margens negativas internas, Random(5), 1000 documentos: sem '
      'exceção nem erro interno, termina e conserva os elementos', () {
    final bad = _fuzz(5, 1000);
    expect(bad, isEmpty, reason: bad.take(3).join('\n\n'));
  }, tags: ['heavy']);
}
