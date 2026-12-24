// O fluxo sem páginas com limite de subida: até que altura nada mais muda
// (`FlowLayouter.settledY`) e o que está em montagem (`pendingStart`).
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/strip_cutter.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/strip_matcher.dart';

const double _screen = 600;

/// Faixas baixas: a altura assentada é conferida de 20 em 20 px.
const double _strip = 20;

final class _Run {
  final List<PageContent> strips = [];

  /// (altura alcançada, altura assentada) depois de cada unidade.
  final List<(double, double)> settled = [];
  final CollectingDiagnosticSink sink = CollectingDiagnosticSink();

  int get limited => sink.diagnostics
      .where((d) => d.code == DiagnosticCodes.layoutContentLimited)
      .length;

  /// Topos, na faixa contínua, das linhas de cada item de texto com [text].
  double topOf(String text) {
    for (final (k, s) in strips.indexed) {
      for (final item in s.items) {
        if (item is! TextLinesItem) continue;
        final p = s.paragraphs[item.paragraph];
        if (!(fakeParagraphText(p) ?? '').contains(text)) continue;
        return k * _strip + item.dy + p.lineAt(item.firstLine).top;
      }
    }
    fail('"$text" não está em nenhuma faixa');
  }
}

/// O capítulo [body] em faixas; com [publish], cada uma sai assim que a
/// altura assentada passa dela. O cortador recusa (assert) o que cair numa
/// faixa que já saiu.
_Run _run(
  String body, {
  double limit = _screen,
  bool publish = true,
  int chunkChars = 6000,
  double width = 400,
  String css = 'body{margin:0} p{margin:0}',
}) {
  final c = chapter(body, css: css);
  final boxes = c.boxes();
  final run = _Run();
  final flow = FlowLayouter(
    boxes,
    c.document,
    c.styled,
    LayoutContext(
      measurer: FakeTextMeasurer(),
      fonts: const FontContext(),
      imageSizes: {
        for (final p in boxes.imagePaths) p: const ImageSize(50, 50),
      },
      viewportWidth: width,
      viewportHeight: _screen,
      sink: run.sink,
      chunkChars: chunkChars,
    ),
    spineIndex: 0,
    contentWidth: width,
    fragmentainerHeight: double.infinity,
    riseLimit: limit,
    toStrips: true,
  );
  final cutter = StripCutter(
    stripHeight: _strip,
    clip: LayoutRect(0, 0, width, 0),
    styleEpoch: 0,
    markers: flow.hasMarkers,
  );
  while (flow.unit() is! FlowEnd) {
    final settled = flow.settledY;
    run.settled.add((flow.reachedY, settled));
    if (!publish || settled < _strip) continue;
    final count = (settled / _strip).floor();
    if (count <= cutter.published) continue;
    flow
      ..drainTo(cutter)
      ..drainOpenBoxes(cutter, count - 1);
    run.strips.addAll(cutter.takeUntil(count, settled, flow.contentStart));
  }
  flow.drainTo(cutter);
  final bottom = flow.contentBottom;
  run.strips.addAll(cutter.finish(bottom, bottom, flow.contentStart));
  return run;
}

/// Em partes = de uma vez, com qualquer pedaço de parágrafo; devolve a
/// corrida em partes.
_Run _check(String body, {double width = 400}) {
  late _Run parts;
  for (final chunk in [1, 7, 200, 6000]) {
    parts = _run(body, chunkChars: chunk, width: width);
    final once = _run(body, chunkChars: chunk, width: width, publish: false);
    expectSameStrips(parts.strips, once.strips, reason: 'chunk $chunk');
  }
  // Controle: a altura assentada anda antes do fim.
  expect(parts.settled.last.$2, greaterThan(0));
  return parts;
}

String _p(int lines, [String text = '']) =>
    '<p>$text ${wordsForLines(lines)}</p>';

String _ps(int n) => List.filled(n, _p(3)).join();

void main() {
  test('texto: a altura assentada fica uma tela acima da alcançada', () {
    final r = _check(_ps(60));
    for (final (reached, settled) in r.settled) {
      expect(settled, closeTo(reached - _screen, 1e-9));
    }
  });

  test('margem negativa menor que a tela: igual a sem limite', () {
    final body = '${_ps(40)}<p style="margin-top:-300px">zzz</p>${_ps(20)}';
    final r = _check(body);
    final free = _run(body, limit: double.infinity, publish: false);
    expectSameStrips(r.strips, free.strips);
    expect(r.limited, 0);
  });

  test('margem negativa maior que a tela: sobe uma tela, com um aviso', () {
    final body = '${_ps(120)}<p style="margin-top:-5000px">zzz</p>${_ps(3)}';
    final r = _check(body);
    // 120 × 3 linhas de 19,2 px.
    expect(r.topOf('zzz'), closeTo(120 * 3 * 19.2 - _screen, 0.01));
    expect(r.limited, 1);
    // Controle: sem limite sobe os 5.000 px.
    final free = _run(body, limit: double.infinity, publish: false);
    expect(free.topOf('zzz'), closeTo(120 * 3 * 19.2 - 5000, 0.01));
  });

  test('margens negativas somadas respeitam o limite', () {
    const lift = '<div style="overflow:hidden;margin-top:-100px"></div>';
    final r = _check('${_ps(120)}${lift * 50}<p>zzz</p>${_ps(5)}');
    expect(
      r.topOf('zzz'),
      greaterThanOrEqualTo(120 * 3 * 19.2 - _screen - 0.01),
    );
  });

  test('`clear` de um float antigo não leva o bloco acima do limite', () {
    final r = _check(
      '<div style="float:left;width:50px;height:50px"></div>${_ps(120)}'
      '<div style="clear:both;margin-top:-6900px">zzz</div>${_ps(3)}',
    );
    // O primeiro parágrafo, ao lado do float, tem uma linha a mais.
    expect(r.topOf('zzz'), closeTo((120 * 3 + 1) * 19.2 - _screen, 0.01));
  });

  for (final (name, html) in [
    (
      'float',
      '<div style="float:left;width:100px"><p style="margin-top:-3000px">'
          'zzz</p></div>${_p(2)}',
    ),
    (
      'célula',
      '<table><tr><td><p style="margin-top:-3000px">zzz</p></td></tr></table>',
    ),
    (
      'inline-block',
      '<p>aaaa <span style="display:inline-block"><span style="display:block;'
          'margin-top:-3000px">zzz</span></span> aaaa</p>',
    ),
    (
      'os três aninhados',
      '<div style="float:left;width:200px"><table><tr><td><p>aaaa '
          '<span style="display:inline-block"><span style="display:block;'
          'margin-top:-3000px">zzz</span></span></p></td></tr></table></div>'
          '${_p(2)}',
    ),
  ]) {
    test('conteúdo que sobe para fora de um $name não passa do limite', () {
      final r = _check('${_ps(120)}$html${_ps(30)}');
      expect(
        r.topOf('zzz'),
        greaterThanOrEqualTo(120 * 3 * 19.2 - _screen - 0.01),
      );
    });
  }

  /// Alturas assentadas enquanto o que segura (a partir de [top]) está
  /// aberto: as vistas com mais de [after] px alcançados.
  Iterable<double> held(_Run r, double after, double until) => [
    for (final (reached, settled) in r.settled)
      if (reached > after && reached < until) settled,
  ];

  test('marcador por pôr segura no topo do item', () {
    // Sem linha, imagem nem tabela, o marcador só sai quando o item fecha.
    const block = '<div style="height:300px;border:1px solid #000"></div>';
    final r = _check(
      '${_ps(20)}<ul style="margin:0"><li>${block * 10}</li></ul>'
      '${_ps(40)}',
    );
    const top = 20 * 3 * 19.2;
    final during = held(r, top + 700, top + 2900);
    expect(during, isNotEmpty);
    expect(during, everyElement(lessThanOrEqualTo(top + 0.01)));
    expect(r.settled.last.$2, greaterThan(top + 1000));
  });

  test('canto arredondado segura até a altura garantir a forma', () {
    final r = _check(
      '${_ps(20)}<div style="border:1px solid #000;border-radius:9999px">'
      '${_ps(60)}</div>${_ps(20)}',
    );
    const top = 20 * 3 * 19.2;
    // Altura garantida (alcançada − tela) < 2 × largura: segura no topo.
    final early = held(r, top + 700, top + _screen + 800);
    expect(early, isNotEmpty);
    expect(early, everyElement(lessThanOrEqualTo(top + 0.01)));
    // Depois, a menos do raio (preso à largura) da borda de baixo.
    for (final (reached, settled) in r.settled) {
      if (reached <= top + _screen + 810 || reached > top + 60 * 3 * 19.2) {
        continue;
      }
      expect(settled, closeTo(reached - _screen - 400, 0.01));
    }
  });

  test('raio grande em tela deitada: nenhuma curva do pé em faixa pronta', () {
    final r = _check(
      '<div style="border:1px solid #000;border-radius:390px">${_ps(120)}'
      '</div>${_ps(20)}',
      width: 780,
    );
    for (final (reached, settled) in r.settled.take(r.settled.length ~/ 2)) {
      expect(
        settled,
        lessThanOrEqualTo(math.max(0, reached - _screen - 390) + 0.01),
      );
    }
  });

  for (final (css, holds) in [
    ('border-left:2px dashed #000', true),
    ('border-left:2px dotted #000', true),
    ('border-left:2px solid #000', false),
    ('border-top:2px dashed #000', false),
    ('border-right:2px dashed #000', false),
  ]) {
    test('$css ${holds ? 'segura até a caixa fechar' : 'não segura'}', () {
      final r = _check(
        '${_ps(20)}<div style="$css">${_ps(60)}</div>${_ps(20)}',
      );
      const top = 20 * 3 * 19.2;
      final during = held(r, top + 1500, top + 3000);
      expect(during, isNotEmpty);
      expect(
        during,
        everyElement(
          holds ? lessThanOrEqualTo(top + 0.01) : greaterThan(top + 800),
        ),
      );
    });
  }

  test('texto ao lado de um float alto: a altura segue o texto', () {
    final r = _check(
      '<div style="float:left;width:100px;height:6000px">a</div>${_ps(40)}',
    );
    // O float já está posto; a altura alcançada é a do texto.
    expect(r.settled.first.$1, lessThan(100));
    expect(r.settled.last.$1, lessThan(6000));
  });
}
