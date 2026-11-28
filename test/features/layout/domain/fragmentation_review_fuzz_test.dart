// Fuzz do revisor da Task 11 (adotado no Fix round 1): documentos aleatórios
// com títulos de todos os níveis, parágrafos com orphans/widows, hífens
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
// Modos (variáveis de ambiente): SEEDS/ROUNDS/SEED0 (tamanho), FUZZ_DIR
// (grava os casos e o resumo), DUMP=<caso> (despeja as páginas),
// CASE=<caso> PRED=<regex> (reduz o caso).
// Os modos DUMP e CASE imprimem o despejo e o caso reduzido.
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

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

const String _css = 'body{margin:0} p{margin:0}';
const Map<String, ImageSize?> _sizes = {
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

final class _Res {
  /// Trabalho determinístico do layout paginado ([layoutWork]).
  int work = 0;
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

_Res _check(String src, double width, double h, bool hyph) {
  final res = _Res();
  final c = chapter(src, css: _css);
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
        imageSizes: _sizes,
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
            (d.background != null ||
                d.sides[1].width > 0 ||
                d.sides[3].width > 0)) {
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
              d.background != null ||
              d.sides[1].width > 0 ||
              d.sides[2].width > 0 ||
              d.sides[3].width > 0;
          if (d.sides[0].width > 0 && box && d.rect.top >= -eps) n++;
        }
      }
      return n;
    }

    final whole = <PageContent>[];
    final flow = FlowLayouter(
      c.boxes(),
      c.document,
      c.styled,
      LayoutContext(
        measurer: FakeTextMeasurer(),
        fonts: const FontContext(),
        imageSizes: _sizes,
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
  bool inCut(int node, int k) =>
      cutRanges.any((r) => rangeContains(r, node, k));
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

void dumpMain() {
  final raw = File(Platform.environment['DUMP']!).readAsStringSync();
  final nl = raw.indexOf('\n');
  final header = raw.substring(0, nl);
  final w = double.parse(RegExp(r'w=([\d.]+)').firstMatch(header)![1]!);
  final h = double.parse(RegExp(r'h=([\d.]+)').firstMatch(header)![1]!);
  final hyph = header.contains('hyph=true');
  final src = raw
      .substring(nl + 1)
      .split('\n')
      .first
      .replaceAll('<!--§-->', '');
  final c = chapter(src, css: _css);
  final sink = CollectingDiagnosticSink();
  final flow = FlowLayouter(
    c.boxes(),
    c.document,
    c.styled,
    LayoutContext(
      measurer: FakeTextMeasurer(),
      fonts: const FontContext(),
      imageSizes: _sizes,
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
    contentWidth: w,
    fragmentainerHeight: h,
  );
  final tree = c.document.tree;
  var i = 0;
  for (;;) {
    final st = flow.step();
    if (st is FlowPage) {
      final pg = st.page;
      print('=== página ${i++} start=${pg.start}');
      for (final it in pg.items) {
        if (it is TextLinesItem) {
          final m = pg.paragraphs[it.paragraph];
          final a = m.lineAt(it.firstLine);
          final b = m.lineAt(it.firstLine + it.lineCount - 1);
          print(
            '  text lines ${it.firstLine}+${it.lineCount} y ${it.dy + a.top}..${it.dy + b.top + b.height}',
          );
        } else if (it is ImageItem) {
          print('  img ${it.path} ${it.rect}');
        } else if (it is BoxDecorationItem) {
          print('  deco ${it.rect}');
        } else {
          print('  $it');
        }
      }
      for (final ps in pg.positions) {
        final k = tree.kindOf(ps.node);
        final txt = k == NodeKind.text
            ? tree.textOf(ps.node).substring(ps.start, ps.end)
            : tree.localNameOf(ps.node);
        print(
          '  pos n${ps.node} ${ps.start}..${ps.end} ${ps.rect} "${txt.length > 30 ? txt.substring(0, 30) : txt}"',
        );
      }
    }
    if (st is FlowEnd) break;
  }
  for (final d in sink.diagnostics) {
    print('diag ${d.code} ${d.message}');
  }
}

void main() {
  if (Platform.environment['DUMP'] != null) {
    test('dump', dumpMain);
    return;
  }
  if (Platform.environment['CASE'] != null) {
    test('reduz', reduceMain, timeout: const Timeout(Duration(minutes: 30)));
    return;
  }
  final env = Platform.environment;
  test(
    'fuzz do revisor da Task 11: hard = 0',
    () => _fuzz(
      seed0: int.parse(env['SEED0'] ?? '100'),
      seeds: int.parse(env['SEEDS'] ?? '2'),
      rounds: int.parse(env['ROUNDS'] ?? '10'),
    ),
    timeout: const Timeout(Duration(minutes: 10)),
  );
  // O tamanho da revisão (4 sementes × 150), no job `heavy` do CI.
  test(
    'fuzz do revisor da Task 11, 4 × 150: hard = 0',
    () => _fuzz(seed0: 100, seeds: 4, rounds: 150),
    tags: ['heavy'],
    timeout: const Timeout(Duration(minutes: 60)),
  );
}

List<String> _all(_Res r) => [...r.problems, ...r.soft];

void reduceMain() {
  final file = Platform.environment['CASE']!;
  final pred = RegExp(Platform.environment['PRED']!);
  final raw = File(file).readAsStringSync();
  final nl = raw.indexOf('\n');
  final header = raw.substring(0, nl);
  final w = double.parse(RegExp(r'w=([\d.]+)').firstMatch(header)![1]!);
  final h = double.parse(RegExp(r'h=([\d.]+)').firstMatch(header)![1]!);
  final hyph = header.contains('hyph=true');
  var pieces = raw
      .substring(nl + 1)
      .split('<!--§-->')
      .where((s) => s.isNotEmpty)
      .toList();
  bool bad(List<String> ps) =>
      _all(_check(ps.join(), w, h, hyph)).any(pred.hasMatch);
  if (!bad(pieces)) {
    print('não reproduz');
    return;
  }
  var n = 2;
  while (pieces.length >= 2) {
    final size = (pieces.length / n).ceil();
    var reduced = false;
    for (var i = 0; i < pieces.length; i += size) {
      final cand = [
        ...pieces.sublist(0, i),
        ...pieces.sublist(math.min(pieces.length, i + size)),
      ];
      if (cand.isNotEmpty && bad(cand)) {
        pieces = cand;
        n = math.max(n - 1, 2);
        reduced = true;
        break;
      }
    }
    if (!reduced) {
      if (n >= pieces.length) break;
      n = math.min(pieces.length, n * 2);
    }
  }
  final r = _check(pieces.join(), w, h, hyph);
  final out =
      '<!-- $header -->\n${pieces.join('<!--§-->')}\n<!-- ${_all(r).where(pred.hasMatch).take(4).join(' ;; ')} -->\n';
  File('$file.min').writeAsStringSync(out);
  print(out.length > 3000 ? '${out.substring(0, 3000)}...' : out);
}

/// Guarda de travamento por documento (layout e conferências), em ms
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

void _fuzz({required int seed0, required int seeds, required int rounds}) {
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
      if (dir != null) {
        File('$dir/progress.txt')
          ..createSync(recursive: true)
          ..writeAsStringSync('$seed/$round w=$w h=$h hyph=$hyph\n');
        File('$dir/cases/current.html')
          ..createSync(recursive: true)
          ..writeAsStringSync('<!-- w=$w h=$h hyph=$hyph -->\n$src');
      }
      final sw = Stopwatch()..start();
      final r = _check(src, w, h, hyph);
      final ms = sw.elapsedMilliseconds;
      // Guardas: trabalho determinístico acima do teto reprova (custo
      // superlinear); tempo de parede acima do limite também (travamento) —
      // o fuzz nunca trava em silêncio.
      if (r.work > _workLimit) {
        r.problems.add('trabalho ${r.work} > teto $_workLimit');
      }
      if (r.work > maxWork) {
        maxWork = r.work;
        maxWorkAt = '$seed/$round';
      }
      if (ms > _docLimitMs) {
        r.problems.add('lento: documento inteiro em $ms ms (> $_docLimitMs)');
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
  expect(hard, 0, reason: out.toString().split('\n').take(5).join('\n'));
}
