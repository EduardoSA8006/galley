// Fuzz do revisor da Task 11 (adotado no Fix round 1): geração, conferência
// e laço, usados pelo teste curto (`fragmentation_review_fuzz_test.dart`) e
// pelos 4 arquivos `heavy` (`fragmentation_review_fuzz_heavy_s*_test.dart`,
// uma semente cada). Fora do pacote publicado (`.pubignore`).
//
// Documentos aleatórios com títulos de todos os níveis, parágrafos com orphans/widows, hífens
// suaves e `hyphens:auto`, `break-*` (inclusive avoid), imagens maiores que
// a página (bloco, em linha, dentro de padding), tabelas com rowspan/colspan,
// tabelas aninhadas, células gigantes e linhas altas, floats altos e páginas
// de 5 a 1000 px.
//
// Invariantes duras (a contagem `hard` tem de ser 0): termina (e em menos de
// 20 s por documento); sem exceção nem erro interno; nenhuma página sem
// conteúdo (o Galley não gera página em branco nem por quebra forçada da
// editora: a quebra numa página vazia não corta) — sem texto nem imagem,
// a página tem de pintar algo visível (fundo ou borda de uma caixa, também
// o meio ou o fim dela: Task 21b, I1); toda caixa
// decorada que começa no capítulo aparece em alguma página (caixas com
// borda de cima contadas contra o layout de altura infinita); início da
// página antes do
// primeiro texto dela; imagem do fluxo principal nunca cortada e nunca
// maior que a página; linha do fluxo principal dentro da página (salvo a
// primeira, mais alta que a página, no topo); texto sem repetição nem
// buraco. Heurísticas (`soft`, só relatadas): títulos no pé, órfãs/viúvas,
// cortes em células e floats.
//
// ignore_for_file: avoid_print

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/node_location.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import 'conservation.dart';
import 'layout_fixture.dart';

/// Folha do capítulo dos documentos do fuzz.
const String reviewFuzzCss = 'body{margin:0} p{margin:0}';

/// Tamanhos das imagens dos documentos do fuzz.
const Map<String, ImageSize?> reviewFuzzSizes = {
  'OEBPS/text/a.png': ImageSize(100, 100),
  'OEBPS/text/t.png': ImageSize(800, 1600),
  'OEBPS/text/w.png': ImageSize(1600, 200),
  'OEBPS/text/g.png': ImageSize(150, 50),
  'OEBPS/text/i.png': ImageSize(30, 20),
};

const _realWords = [
  'internationalization',
  'responsibility',
  'characteristically',
  'incomprehensibility',
  'extraordinarily',
  'the',
  'and',
  'paragraph',
  'fragmentation',
  'hyphenation',
  'a',
  'of',
];

int _pid = 0;
final Map<String, (int, int)> _ow = {};

String _words(math.Random rnd, int n, {bool atoms = true}) {
  final b = <String>[];
  for (var i = 0; i < n; i++) {
    final k = rnd.nextInt(12);
    if (k < 6) {
      b.add(_realWords[rnd.nextInt(_realWords.length)]);
    } else if (k < 8) {
      b.add('aaaa');
    } else if (k < 10) {
      b.add('bbbb&#173;cccc&#173;dddd&#173;eeee');
    } else {
      b.add('x' * (6 + rnd.nextInt(30)));
    }
    if (atoms && rnd.nextInt(80) == 0) b.add('<img src="i.png"/>');
    if (atoms && rnd.nextInt(300) == 0) b.add('<img src="t.png"/>');
  }
  return b.join(' ');
}

String _para(math.Random rnd, {String extra = '', bool check = true}) {
  final style = StringBuffer(extra);
  var o = 2;
  var w = 2;
  if (rnd.nextInt(3) == 0) {
    o = 1 + rnd.nextInt(4);
    w = 1 + rnd.nextInt(4);
    style.write('orphans:$o;widows:$w;');
  }
  if (rnd.nextInt(3) == 0) style.write('margin:${rnd.nextInt(40)}px 0;');
  if (rnd.nextInt(3) == 0) style.write('hyphens:auto;');
  if (rnd.nextInt(25) == 0) style.write('white-space:nowrap;');
  if (rnd.nextInt(40) == 0) {
    style.write('font-size:${100 + rnd.nextInt(1900)}px;');
  }
  var float = '';
  final fk = rnd.nextInt(14);
  if (fk == 0) {
    float =
        '<img style="float:${rnd.nextBool() ? 'left' : 'right'}" src="g.png"/>';
  } else if (fk == 1) {
    float =
        '<span style="float:${rnd.nextBool() ? 'left' : 'right'};'
        'width:${20 + rnd.nextInt(150)}px;display:block">'
        '${_words(rnd, 5 + rnd.nextInt(200), atoms: false)}</span>';
  } else if (fk == 2) {
    float =
        '<img style="float:left;height:${300 + rnd.nextInt(2000)}px" src="g.png"/>';
  }
  final n = switch (rnd.nextInt(6)) {
    0 => 1 + rnd.nextInt(3),
    1 => 60 + rnd.nextInt(300),
    _ => 3 + rnd.nextInt(60),
  };
  final id = 'p${_pid++}';
  if (check && float.isEmpty) _ow[id] = (o, w);
  return '<p id="$id" style="$style">$float${_words(rnd, n)}</p>';
}

String _table(math.Random rnd, int depth) {
  final rows = 1 + rnd.nextInt(25);
  final cols = 1 + rnd.nextInt(4);
  final style = StringBuffer();
  if (rnd.nextBool()) style.write('border-collapse:collapse;');
  if (rnd.nextBool()) style.write('border:${1 + rnd.nextInt(3)}px solid;');
  if (rnd.nextInt(4) == 0) style.write('border-spacing:${rnd.nextInt(30)}px;');
  if (rnd.nextInt(4) == 0) style.write('margin-left:${rnd.nextInt(60)}px;');
  final b = StringBuffer('<table style="$style">');
  if (rnd.nextInt(3) == 0) {
    b.write('<caption>${_words(rnd, 3, atoms: false)}</caption>');
  }
  for (var r = 0; r < rows; r++) {
    final tall = rnd.nextInt(20) == 0
        ? ' style="height:${300 + rnd.nextInt(3000)}px"'
        : '';
    b.write('<tr$tall>');
    var c = 0;
    while (c < cols) {
      final rs = rnd.nextInt(6) == 0 ? 2 + rnd.nextInt(5) : 1;
      final cs = rnd.nextInt(8) == 0 ? 2 : 1;
      final k = rnd.nextInt(14);
      String content;
      if (k == 0) {
        content = _words(rnd, 100 + rnd.nextInt(800), atoms: false);
      } else if (k == 1) {
        content = '<img src="t.png"/>';
      } else if (k == 2 && depth < 2) {
        content = _table(rnd, depth + 1);
      } else if (k == 3) {
        content =
            '<p>${_words(rnd, 20, atoms: false)}</p><p>${_words(rnd, 20, atoms: false)}</p>';
      } else {
        content = _words(rnd, rnd.nextInt(8), atoms: false);
      }
      b.write(
        '<td rowspan="$rs" colspan="$cs" style="border:1px solid;'
        'vertical-align:${['top', 'middle', 'bottom'][rnd.nextInt(3)]}">$content</td>',
      );
      c += cs;
    }
    b.write('</tr>');
  }
  b.write('</table>');
  return b.toString();
}

String _generate(math.Random rnd, int depth) {
  final b = StringBuffer();
  final count = 3 + rnd.nextInt(12);
  for (var k = 0; k < count; k++) {
    switch (rnd.nextInt(17)) {
      case 0:
      case 1:
        final lvl = 1 + rnd.nextInt(6);
        b.write(
          '<h$lvl style="margin:${rnd.nextInt(30)}px 0;font-size:${12 + rnd.nextInt(20)}px">'
          '${_words(rnd, 1 + rnd.nextInt(12), atoms: false)}</h$lvl>',
        );
      case 2:
        b.write(
          _para(
            rnd,
            extra: [
              'break-before:page;',
              'page-break-after:always;',
              'break-after:avoid;',
              'break-before:avoid;',
              'break-before:right;',
              'break-after:left;',
              'page-break-before:avoid;',
              'break-inside:avoid;',
            ][rnd.nextInt(8)],
          ),
        );
      case 3:
        b.write(
          '<div style="break-inside:avoid;${rnd.nextBool() ? 'border:2px solid;' : ''}'
          'margin-top:${rnd.nextInt(30)}px">',
        );
        for (var i = 0, n = 1 + rnd.nextInt(4); i < n; i++) {
          if (rnd.nextInt(4) == 0 && depth < 2) {
            b.write('<div style="break-inside:avoid">${_para(rnd)}</div>');
          } else {
            b.write(_para(rnd));
          }
        }
        b.write('</div>');
      case 4:
        b.write(
          '<img style="display:block;width:${60 + rnd.nextInt(300)}px;'
          'margin:${rnd.nextInt(40)}px 0" src="a.png"/>',
        );
      case 5:
        b.write(switch (rnd.nextInt(4)) {
          0 => '<img style="display:block" src="t.png"/>',
          1 =>
            '<p style="margin:${rnd.nextInt(30)}px 0"><img src="t.png"/></p>',
          2 =>
            '<img style="display:block;margin-top:${rnd.nextInt(50)}px" src="w.png"/>',
          _ => '<div style="margin-top:20px;padding:10px"><img style="display:block" src="t.png"/></div>',
        });
      case 6:
      case 7:
        b.write(_table(rnd, 0));
      case 8:
        if (depth < 3) {
          b.write(
            '<div style="border:${rnd.nextInt(4)}px solid;'
            'padding:${rnd.nextInt(15)}px;margin:${rnd.nextInt(20)}px 0;'
            'background-color:#eee">'
            '${_generate(rnd, depth + 1)}</div>',
          );
        } else {
          b.write(_para(rnd));
        }
      case 9:
        b.write('<div style="page-break-before:always"></div>');
      case 10:
        b.write(
          '<div style="float:${rnd.nextBool() ? 'left' : 'right'};width:${30 + rnd.nextInt(200)}px;'
          '${rnd.nextBool() ? 'height:${200 + rnd.nextInt(2500)}px;' : ''}">'
          '${_words(rnd, 10 + rnd.nextInt(300), atoms: false)}</div>',
        );
      case 11:
        b.write('<div style="clear:both"></div>');
      case 12:
        b.write(
          '<p style="white-space:nowrap">http://example.com/${'x' * (100 + rnd.nextInt(300))}</p>',
        );
      default:
        b.write(_para(rnd));
    }
    if (depth == 0) b.write('<!--§-->');
  }
  return b.toString();
}

bool _space(int c) =>
    c == 0x20 || c == 0x0A || c == 0x09 || c == 0x0D || c == 0xAD;

/// Resultado de [reviewCheck] para um documento.
final class ReviewResult {
  /// Trabalho determinístico do layout paginado ([layoutWork]).
  int work = 0;

  /// Tempo de relógio só do layout (o laço `flow.step()` paginado mais o
  /// relayout de altura infinita), em ms: as conferências ficam de fora.
  int layoutMs = 0;
  final problems = <String>[];
  final soft = <String>[]; // heurísticos: investigar
}

String _where(DocumentTree t, int n) {
  var p = n;
  var out = 'main';
  while (p >= 0) {
    if (t.kindOf(p) == NodeKind.element) {
      final st = t.attribute(p, Namespaces.none, 'style') ?? '';
      if (st.contains('float')) return 'float';
      if (t.localNameOf(p) == 'td' && out == 'main') out = 'td';
    }
    p = t.parentOf(p);
  }
  return out;
}

int _ancestorHeading(DocumentTree t, int n) {
  var p = n;
  while (p >= 0) {
    if (t.kindOf(p) == NodeKind.element) {
      final name = t.localNameOf(p);
      if (name.length == 2 && name[0] == 'h' && '123456'.contains(name[1])) {
        return p;
      }
      if (name == 'body') return -1;
    }
    p = t.parentOf(p);
  }
  return -1;
}

int _ancestorP(DocumentTree t, int n) {
  final p = t.parentOf(n);
  if (p >= 0 && t.kindOf(p) == NodeKind.element && t.localNameOf(p) == 'p') {
    return p;
  }
  return -1;
}

/// Pagina [src] em [width] × [h] (com hifenização se [hyph]) e confere as
/// invariantes duras (`problems`) e as heurísticas (`soft`).
ReviewResult reviewCheck(String src, double width, double h, bool hyph) {
  final res = ReviewResult();
  final c = chapter(src, css: reviewFuzzCss);
  final sink = CollectingDiagnosticSink();
  final pages = <PageContent>[];
  final sw = Stopwatch()..start();
  try {
    final flow = FlowLayouter(
      c.boxes(),
      c.document,
      c.styled,
      LayoutContext(
        measurer: FakeTextMeasurer(),
        fonts: const FontContext(),
        imageSizes: reviewFuzzSizes,
        viewportWidth: 448,
        viewportHeight: 624,
        sink: sink,
        chunkChars: 700,
        bookLanguage: hyph ? 'en' : null,
        hyphenation: hyph
            ? HyphenationContext(HyphenationCatalog.forLanguage)
            : null,
      ),
      spineIndex: 0,
      contentWidth: width,
      fragmentainerHeight: h,
    );
    for (var guard = 0; ; guard++) {
      if (guard > 300000) {
        res.problems.add('não termina (${pages.length} páginas)');
        return res;
      }
      if (sw.elapsedMilliseconds > _docLimitMs) {
        res.problems.add(
          'travado? layout > $_docLimitMs ms (${pages.length} páginas)',
        );
        return res;
      }
      final step = flow.step();
      if (step is FlowPage) pages.add(step.page);
      if (step is FlowEnd) break;
    }
    res.layoutMs = sw.elapsedMilliseconds;
    res.work = layoutWork(flow, pages);
  } on Object catch (e, st) {
    res.problems.add(
      'exceção $e ${st.toString().split('\n').take(6).join(' | ')}',
    );
    return res;
  }
  final oversized = sink.diagnostics
      .where((d) => d.code == DiagnosticCodes.layoutOversizedContent)
      .length;
  final internal = sink.diagnostics.where((d) => d.code.contains('internal'));
  if (internal.isNotEmpty) {
    res.problems.add('erro interno ${internal.first.message}');
  }
  final tree = c.document.tree;
  final seen = <int, List<(int, int, int)>>{};
  final seenEnd = <int, int>{};
  final seenExact = <int, Set<(int, int)>>{};
  final repeatedOnce = <int>{};
  const eps = 0.02;
  for (var i = 0; i < pages.length; i++) {
    final page = pages[i];
    if (page.items.isEmpty && page.positions.isEmpty) {
      res.problems.add('p$i página vazia');
    }
    // Página sem texto nem imagem: só vale se alguma caixa decorada pinta
    // algo visível nela — fundo, ou borda dentro do recorte (começo, meio
    // ou fim da caixa: Task 21b, I1). Página sem pintura visível nenhuma é
    // página em branco.
    if (!page.items.any((e) => e is TextLinesItem || e is ImageItem) &&
        !page.positions.any((p) => p.end > p.start)) {
      final clip = page.clip;
      final paints = page.items.whereType<BoxDecorationItem>().any((d) {
        final r = d.rect;
        final a = math.max(r.top, clip.top);
        final b = math.min(r.bottom, clip.bottom);
        if (b - a > eps &&
            (d.hasBackground || d.sides[1].width > 0 || d.sides[3].width > 0)) {
          return true;
        }
        // A faixa da borda de cima (de baixo) cruza a página.
        bool band(double a0, double b0) =>
            math.min(b0, clip.bottom) - math.max(a0, clip.top) > eps;
        final wt = d.sides[0].width;
        final wb = d.sides[2].width;
        return (wt > 0 && band(r.top, r.top + wt)) ||
            (wb > 0 && band(r.bottom - wb, r.bottom));
      });
      if (!paints) res.problems.add('p$i página sem pintura visível');
    }
    final tallLine = page.positions.any((p) => p.rect.height > h + eps);
    {
      int? mn;
      int mo = 0;
      for (final p in page.positions) {
        if (tree.kindOf(p.node) != NodeKind.text ||
            p.end <= p.start ||
            _where(tree, p.node) != 'main') {
          continue;
        }
        if (mn == null || p.node < mn || (p.node == mn && p.start < mo)) {
          mn = p.node;
          mo = p.start;
        }
      }
      final st = page.start;
      if (mn != null && (st.node > mn || (st.node == mn && st.offset > mo))) {
        res.problems.add(
          'p$i início da página ${st.node}:${st.offset} depois do 1º texto $mn:$mo',
        );
      }
    }
    var firstTop = double.infinity;
    for (final p in page.positions) {
      if (p.end > p.start &&
          _where(tree, p.node) == 'main' &&
          p.rect.top < firstTop) {
        firstTop = p.rect.top;
      }
    }
    for (final im in page.items.whereType<ImageItem>()) {
      final r = im.rect;
      if (r.height <= h + eps && (r.top < -eps || r.bottom > h + eps)) {
        var where = '?';
        for (final ps in page.positions) {
          if ((ps.rect.top - r.top).abs() < 1 &&
              (ps.rect.left - r.left).abs() < 40) {
            where = _where(tree, ps.node);
            break;
          }
        }
        if (tallLine) where = '$where+linhaAlta';
        (where == 'main' ? res.problems : res.soft).add(
          'p$i imagem cortada[$where] $r (h=$h)',
        );
      }
      if (r.height > h + eps) {
        res.problems.add('p$i imagem maior que a página $r');
      }
    }
    for (final l in page.positions) {
      if (l.end <= l.start) continue;
      final r = l.rect;
      if (r.height <= h + eps && (r.top < -eps || r.bottom > h + eps)) {
        // Linha cortada: legítima só se for a primeira na página (nem uma
        // cabe) — topo em 0.
        if (!(r.top.abs() <= eps && r.height > h - eps)) {
          var where = _where(tree, l.node);
          if (tallLine) where = '$where+linhaAlta';
          if (where == 'main' && (r.top - firstTop).abs() <= eps) {
            where = 'main+primeira';
          }
          // Fora da página inteira (fatia de float ou célula posta toda e
          // recortada) não é linha cortada, e sim não mostrada — a
          // conservação confere; como `soft`, só infla o relatório.
          final out = r.bottom <= eps || r.top >= h - eps;
          if (where == 'main' || !out) {
            (where == 'main' ? res.problems : res.soft).add(
              'p$i linha cortada[$where] $r ${tree.kindOf(l.node).name}',
            );
          }
        }
      }
      if (tree.kindOf(l.node) != NodeKind.text) continue;
      final spans = seen.putIfAbsent(l.node, () => []);
      // As linhas de um nó vêm em ordem: só um começo antes do maior fim já
      // visto pode repetir (a varredura da lista fica para esse caso raro —
      // milhares de linhas de um nó numa coluna estreita não ficam
      // quadráticas).
      final maxEnd = seenEnd[l.node] ?? -1;
      final exact = (seenExact[l.node] ??= <(int, int)>{});
      if (!exact.add((l.start, l.end))) {
        // O mesmo trecho de novo (float cortado posto inteiro em cada
        // página): relatado uma vez por nó, sem varrer a lista.
        if (repeatedOnce.add(l.node)) {
          final wh = _where(tree, l.node);
          (wh == 'float' ? res.soft : res.problems).add(
            '[$wh] p$i texto repetido nó ${l.node} ${l.start}..${l.end}',
          );
        }
      } else if (l.start < maxEnd) {
        final wh = _where(tree, l.node);
        for (final (s, e, pg) in spans) {
          if (l.start < e && s < l.end) {
            (wh == 'float' ? res.soft : res.problems).add(
              '[$wh] '
              'p$i texto repetido nó ${l.node} $s..$e (p$pg) e '
              '${l.start}..${l.end}',
            );
          }
        }
      }
      if (l.end > maxEnd) seenEnd[l.node] = l.end;
      spans.add((l.start, l.end, i));
    }
    // Título no pé.
    if (i < pages.length - 1 && page.positions.isNotEmpty) {
      final texts = page.positions
          .where((p) => tree.kindOf(p.node) == NodeKind.text && p.end > p.start)
          .toList();
      if (texts.isNotEmpty) {
        var last = texts.first;
        for (final p in texts) {
          if (p.rect.bottom > last.rect.bottom + eps) last = p;
        }
        final hd = _ancestorHeading(tree, last.node);
        if (hd >= 0) {
          final before = texts.any(
            (p) =>
                _ancestorHeading(tree, p.node) != hd &&
                p.rect.top < last.rect.top - eps,
          );
          final images = page.items.whereType<ImageItem>().isNotEmpty;
          final next = pages[i + 1];
          final nextFirst = next.positions.where(
            (p) => tree.kindOf(p.node) == NodeKind.text,
          );
          final nh = nextFirst.isEmpty ? 0.0 : nextFirst.first.rect.height;
          if ((before || images) && last.rect.bottom + nh < h) {
            res.soft.add(
              'p$i título ${tree.localNameOf(hd)} é o último (bottom=${last.rect.bottom}, próx. linha $nh)',
            );
          } else if (before || images) {
            res.soft.add(
              'p$i título no pé (sem espaço p/ próxima linha? bottom=${last.rect.bottom})',
            );
          }
        }
      }
    }
  }
  // Toda caixa decorada que começa no capítulo aparece em alguma página:
  // as bordas de cima (topo na página ou abaixo — átomos maiores que a
  // página são recortados) somam ao menos as do mesmo capítulo numa página
  // só (altura infinita). Continuações de float podem contar a mais.
  // Capítulo com mais de 2000 páginas (tabelas aninhadas encolhidas numa
  // página estreita): o relayout de altura infinita mede tudo sem os tetos
  // do paginado e domina o tempo; ali vale só a conservação, que confere a
  // borda de cima visível de cada caixa decorada, nó a nó (Task 21b).
  if (pages.length <= 2000) {
    // Começos de bloco abaixo do fim da página (corte além dela, relatados
    // com o nó como último recurso) não aparecem: a página só com eles não
    // sai (não pinta nada visível). Ficam de fora dos dois lados, nó a nó.
    final cutStarts = {
      for (final d in sink.diagnostics)
        if (d.code == DiagnosticCodes.layoutOversizedContent &&
            d.message.startsWith('começo de bloco abaixo'))
          ?nodeOfLocation(d.location),
    };
    int tops(Iterable<PageContent> ps) {
      var n = 0;
      for (final p in ps) {
        for (final d in p.items.whereType<BoxDecorationItem>()) {
          if (cutStarts.contains(d.node)) continue;
          // Só caixas (fundo/bordas de um bloco, célula ou tabela): os
          // trechos finos das bordas colapsadas usam o lado de cima também
          // para a linha de baixo da tabela, que é fim (continuação), não
          // começo.
          final box =
              d.hasBackground ||
              d.sides[1].width > 0 ||
              d.sides[2].width > 0 ||
              d.sides[3].width > 0;
          if (d.sides[0].width > 0 && box && d.rect.top >= -eps) n++;
        }
      }
      return n;
    }

    final whole = <PageContent>[];
    final wholeSw = Stopwatch()..start();
    final flow = FlowLayouter(
      c.boxes(),
      c.document,
      c.styled,
      LayoutContext(
        measurer: FakeTextMeasurer(),
        fonts: const FontContext(),
        imageSizes: reviewFuzzSizes,
        viewportWidth: 448,
        viewportHeight: 624,
        sink: CollectingDiagnosticSink(),
        chunkChars: 700,
        bookLanguage: hyph ? 'en' : null,
        hyphenation: hyph
            ? HyphenationContext(HyphenationCatalog.forLanguage)
            : null,
      ),
      spineIndex: 0,
      contentWidth: width,
      fragmentainerHeight: double.infinity,
    );
    for (var guard = 0; guard < 1000; guard++) {
      final step = flow.step();
      if (step is FlowPage) whole.add(step.page);
      if (step is FlowEnd) break;
    }
    res.layoutMs += wholeSw.elapsedMilliseconds;
    final want = tops(whole);
    final got = tops(pages);
    if (got < want) {
      res.problems.add(
        'caixa decorada sumiu: $got bordas de cima de $want '
        '(${cutStarts.length} começos cortados fora da conta)',
      );
    }
  }
  // Cobertura (texto sob um nó cortado como último recurso, com o nó no
  // `layout.oversizedContent`, pode não ter posição: o que não aparece nem
  // é posto — a conservação abaixo confere o visível).
  // Com faixa (Ruling r7), só o que está nela; sem faixa, a subárvore.
  final cutNodes = <int>{
    for (final d in sink.diagnostics)
      if (d.code == DiagnosticCodes.layoutOversizedContent &&
          rangeOfLocation(d.location) == null)
        ?nodeOfLocation(d.location),
  };
  final cutRanges = [
    for (final d in sink.diagnostics)
      if (d.code == DiagnosticCodes.layoutOversizedContent)
        ?rangeOfLocation(d.location),
  ];
  final cutIndex = NodeRangeIndex(cutRanges);
  bool inCut(int node, int k) => cutIndex.contains(node, k);
  for (var n = 0; n < tree.nodeCount; n++) {
    if (tree.kindOf(n) != NodeKind.text) continue;
    final text = tree.textOf(n);
    var parent = tree.parentOf(n);
    var inBody = false;
    var cut = false;
    while (parent >= 0) {
      if (cutNodes.contains(parent)) cut = true;
      if (tree.kindOf(parent) == NodeKind.element &&
          tree.localNameOf(parent) == 'body') {
        inBody = true;
        break;
      }
      parent = tree.parentOf(parent);
    }
    if (!inBody || cut) continue;
    final spans = [...?seen[n]]..sort((a, b) => a.$1.compareTo(b.$1));
    var at = 0;
    for (final (s, e, _) in spans) {
      for (var k = at; k < s && k < text.length; k++) {
        if (!_space(text.codeUnitAt(k)) && !inCut(n, k)) {
          res.problems.add(
            'buraco no nó $n em $k ($at..$s) len ${text.length}',
          );
          break;
        }
      }
      if (e > at) at = e;
    }
    for (var k = at; k < text.length; k++) {
      if (!_space(text.codeUnitAt(k)) && !inCut(n, k)) {
        res.problems.add(
          'fim do nó $n faltando a partir de $k (len ${text.length})',
        );
        break;
      }
    }
  }
  // Órfãs/viúvas: parágrafos de fluxo principal marcados.
  // Por parágrafo, as linhas de cada página em que ele aparece (esparso:
  // uma lista densa por página seria quadrática com milhares de páginas).
  final perP = <int, Map<int, Set<double>>>{};
  for (var i = 0; i < pages.length; i++) {
    for (final l in pages[i].positions) {
      if (tree.kindOf(l.node) != NodeKind.text || l.end <= l.start) continue;
      final p = _ancestorP(tree, l.node);
      if (p < 0) continue;
      final byPage = perP.putIfAbsent(p, () => <int, Set<double>>{});
      (byPage[i] ??= <double>{}).add((l.rect.top * 100).roundToDouble());
    }
  }
  perP.forEach((p, list) {
    final id = tree.idOf(p);
    final st = tree.attribute(p, Namespaces.none, 'style') ?? '';
    if (st.contains('font-size') ||
        st.contains('nowrap') ||
        st.contains('break-inside')) {
      return;
    }
    for (var q = tree.parentOf(p); q >= 0; q = tree.parentOf(q)) {
      if (tree.kindOf(q) != NodeKind.element) continue;
      final qs = tree.attribute(q, Namespaces.none, 'style') ?? '';
      final qn = tree.localNameOf(q);
      if (qs.contains('break-inside') || qs.contains('float') || qn == 'td') {
        return;
      }
    }
    for (var ch = tree.firstChildOf(p); ch >= 0; ch = tree.nextSiblingOf(ch)) {
      if (tree.kindOf(ch) == NodeKind.element) return; // float/imagem
    }
    final om = RegExp(r'orphans:(\d+)').firstMatch(st);
    final wm = RegExp(r'widows:(\d+)').firstMatch(st);
    final ow = (
      om == null ? 2 : int.parse(om[1]!),
      wm == null ? 2 : int.parse(wm[1]!),
    );
    final counts = [
      for (final i in list.keys.toList()..sort())
        if (list[i]!.isNotEmpty) list[i]!.length,
    ];
    if (counts.length < 2) return;
    final total = counts.fold(0, (a, b) => a + b);
    final (o, w) = ow;
    if (total < o + w) return;
    if (counts.first < o) res.soft.add('órfãs $id ${counts.join('/')} o=$o');
    if (counts.last < w) res.soft.add('viúvas $id ${counts.join('/')} w=$w');
  });
  // Conservação de elementos (Task 21): nada visível some.
  final kept = checkConservation(
    tree: tree,
    styled: c.styled,
    pages: pages,
    diagnostics: sink.diagnostics,
    documentPath: c.document.path,
  );
  for (final v in kept.violations.take(3)) {
    res.problems.add('conservação: $v');
  }
  if (oversized < 0) res.problems.add('');
  return res;
}

/// Guarda de travamento do layout por documento (o laço `flow.step()` e o
/// relayout de altura infinita; as conferências do teste ficam fora do
/// relógio, ou a carga da máquina as faria estourar), em ms
/// (`DOC_LIMIT_MS`): só pega laço que não termina — o custo é conferido
/// pelo contador determinístico ([_workLimit]).
final int _docLimitMs = int.parse(
  Platform.environment['DOC_LIMIT_MS'] ?? '120000',
);

/// Teto do trabalho determinístico por documento ([layoutWork]: unidades
/// de layout + linhas pintadas + páginas), ~3× o maior medido nos 4 × 150
/// documentos do job pesado (`WORK_LIMIT`). Invariante dura: um caso
/// superlinear estoura o contador em qualquer máquina.
final int _workLimit = int.parse(
  Platform.environment['WORK_LIMIT'] ?? '$_kWorkLimit',
);

/// Medido (2026-11-28, T17d, contador com cortes e fragmentador de
/// tabela): o maior é 385 521 (documento 100/119).
const int _kWorkLimit = 1200000;

/// Roda o fuzz: [seeds] sementes a partir de [seed0] (cada uma com o próprio
/// `Random(semente)`), [rounds] documentos por semente; só confere os
/// documentos de índice em `[from, to)` (os anteriores são gerados e
/// descartados, então cada documento é o mesmo rodando a semente inteira ou
/// em fatias). Reprova se algum documento conferido viola uma invariante
/// dura.
void reviewFuzz({
  required int seed0,
  required int seeds,
  required int rounds,
  int from = 0,
  int? to,
}) {
  final end = to ?? rounds;
  final dir = Platform.environment['FUZZ_DIR'];
  final out = StringBuffer();
  var hard = 0;
  var maxWork = 0;
  var maxWorkAt = '';
  final softKinds = <String, int>{};
  for (var seed = seed0; seed < seed0 + seeds; seed++) {
    final rnd = math.Random(seed);
    for (var round = 0; round < rounds; round++) {
      _ow.clear();
      _pid = 0;
      final src = _generate(rnd, 0);
      final h = const [
        5.0,
        20.0,
        50.0,
        100.0,
        300.0,
        576.0,
        576.0,
        1000.0,
      ][rnd.nextInt(8)];
      final w = const [30.0, 100.0, 250.0, 400.0, 400.0][rnd.nextInt(5)];
      final hyph = rnd.nextBool();
      if (round < from || round >= end) continue;
      if (dir != null) {
        File('$dir/progress.txt')
          ..createSync(recursive: true)
          ..writeAsStringSync('$seed/$round w=$w h=$h hyph=$hyph\n');
        File('$dir/cases/current.html')
          ..createSync(recursive: true)
          ..writeAsStringSync('<!-- w=$w h=$h hyph=$hyph -->\n$src');
      }
      final sw = Stopwatch()..start();
      final r = reviewCheck(src, w, h, hyph);
      final ms = sw.elapsedMilliseconds;
      // Guardas: trabalho determinístico acima do teto reprova (custo
      // superlinear); tempo de parede do layout acima do limite também
      // (travamento) — o fuzz nunca trava em silêncio.
      if (r.work > _workLimit) {
        r.problems.add('trabalho ${r.work} > teto $_workLimit');
      }
      if (r.work > maxWork) {
        maxWork = r.work;
        maxWorkAt = '$seed/$round';
      }
      if (r.layoutMs > _docLimitMs) {
        r.problems.add('lento: layout em ${r.layoutMs} ms (> $_docLimitMs)');
      }
      if (dir != null && ms > 2000) {
        File('$dir/slow.txt').writeAsStringSync(
          '$seed/$round w=$w h=$h hyph=$hyph ${ms}ms\n',
          mode: FileMode.append,
        );
        File('$dir/cases/slow_${seed}_$round.html')
          ..createSync(recursive: true)
          ..writeAsStringSync('<!-- w=$w h=$h hyph=$hyph -->\n$src');
      }
      if (r.problems.isNotEmpty) {
        hard++;
        out.writeln(
          'HARD [$seed/$round w=$w h=$h hyph=$hyph] ${r.problems.take(3).join(' ;; ')}',
        );
        if (dir != null) {
          File('$dir/cases/hard_${seed}_$round.html')
            ..createSync(recursive: true)
            ..writeAsStringSync('<!-- w=$w h=$h hyph=$hyph -->\n$src');
        }
      }
      for (final s in r.soft) {
        final kind = s
            .replaceAll(RegExp(r'^p\d+ '), '')
            .split(' ')
            .take(2)
            .join('_')
            .replaceAll(RegExp(r'[^a-zA-Zçãéúí_\[\]]'), '');
        softKinds[kind] = (softKinds[kind] ?? 0) + 1;
        if ((softKinds[kind] ?? 0) <= 6) {
          out.writeln('SOFT [$seed/$round w=$w h=$h hyph=$hyph] $s');
          if (dir != null) {
            File('$dir/cases/soft_${kind}_${seed}_$round.html')
              ..createSync(recursive: true)
              ..writeAsStringSync('<!-- w=$w h=$h hyph=$hyph -->\n$src');
          }
        }
      }
    }
  }
  out.writeln('hard=$hard maxWork=$maxWork ($maxWorkAt) soft=$softKinds');
  if (dir != null) {
    File('$dir/fuzz_out.txt').writeAsStringSync(out.toString());
  }
  // O motivo traz as linhas HARD primeiro (a ordem de `out` é a dos
  // documentos: um HARD tardio ficaria atrás de 5 SOFT), depois o resumo e
  // as SOFT até completar 5 linhas.
  final lines = out.toString().split('\n').where((l) => l.isNotEmpty);
  final hardLines = lines.where((l) => l.startsWith('HARD '));
  final summary = lines.where((l) => l.startsWith('hard='));
  final softLines = lines.where((l) => l.startsWith('SOFT '));
  final room = math.max(0, 5 - hardLines.length - summary.length);
  expect(
    hard,
    0,
    reason: [...hardLines, ...summary, ...softLines.take(room)].join('\n'),
  );
}

/// Fatias de cada semente no job `heavy`: o CI reparte os testes de cada
/// arquivo entre as 4 fatias (`--total-shards 4`), então a fatia `k` roda
/// o `k`-ésimo quarto de cada semente.
const int kReviewFuzzSlices = 4;

/// Documentos por semente no job `heavy` (o tamanho da revisão).
const int kReviewFuzzRounds = 150;

/// Os testes `heavy` da semente [seed] (um arquivo por semente, para rodarem
/// em paralelo localmente): [kReviewFuzzSlices] testes, um por quarto dos
/// [kReviewFuzzRounds] documentos. O tempo limite é o da tag `heavy`
/// (`dart_test.yaml`).
///
/// Com FUZZ_DIR, os quartos e as sementes (arquivos em paralelo) escrevem no
/// mesmo diretório e sobrescrevem `progress.txt` e `fuzz_out.txt`: para
/// depurar, rode um quarto só (`--plain-name`).
void reviewFuzzHeavy(int seed) {
  for (var k = 0; k < kReviewFuzzSlices; k++) {
    final from = kReviewFuzzRounds * k ~/ kReviewFuzzSlices;
    final to = kReviewFuzzRounds * (k + 1) ~/ kReviewFuzzSlices;
    test(
      'fuzz do revisor da Task 11, semente $seed, documentos $from..${to - 1}: '
      'hard = 0',
      () => reviewFuzz(
        seed0: seed,
        seeds: 1,
        rounds: kReviewFuzzRounds,
        from: from,
        to: to,
      ),
      tags: ['heavy'],
    );
  }
}
