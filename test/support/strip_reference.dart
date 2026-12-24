// O corte em faixas de antes do `StripCutter`: a página única de altura
// infinita do capítulo, cortada no fim. Cópia para comparar, com uma
// diferença: entre linhas de mesmo topo, a do marcador é a que veio antes (o
// `sort` de antes não era estável com 32 linhas ou mais).
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mergeSort;
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

/// As faixas de [stripHeight] px da página única [page], com [after] px
/// depois do conteúdo.
List<PageContent> referenceStrips(
  PageContent page, {
  required double stripHeight,
  double after = 0,
}) {
  final h = stripHeight;
  final clip = page.clip;
  var bottom = clip.top;
  if (clip.height.isFinite) {
    bottom = clip.bottom;
  } else {
    for (final s in page.positions) {
      if (s.rect.bottom.isFinite && s.rect.bottom > bottom) {
        bottom = s.rect.bottom;
      }
    }
  }
  final extent = bottom + after;
  final count = math.max(1, ((extent - 0.01) / h).ceil());
  final strips = [
    for (var k = 0; k < count; k++)
      _Strip(k * h, math.max(1.0, math.min(h, extent - k * h))),
  ];
  // Faixas cruzadas por [top, bottom) (folga de 0,01 px na de baixo).
  (int, int) range(double top, double bottom) {
    if (!top.isFinite) return (0, -1);
    final a = (top / h).floor().clamp(0, count - 1);
    var b = bottom.isFinite ? ((bottom - 0.01) / h).floor() : a;
    b = b.clamp(a, count - 1);
    return (a, b);
  }

  // Linhas (topo, fundo), em ordem de topo: o marcador de lista vai para
  // as faixas da linha que contém a linha de base dele (inteiro na faixa
  // da primeira linha do item, mesmo cortado na borda).
  final lines = <(double, double)>[];
  for (final item in page.items) {
    if (item is! TextLinesItem) continue;
    final para = page.paragraphs[item.paragraph];
    for (var l = item.firstLine; l < item.firstLine + item.lineCount; l++) {
      final info = para.lineAt(l);
      final top = item.dy + info.top;
      lines.add((top, top + info.height));
    }
  }
  mergeSort(lines, compare: (a, b) => a.$1.compareTo(b.$1));
  (double, double) lineAround(double y) {
    var lo = 0;
    var hi = lines.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].$1 <= y) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    for (var i = lo - 1; i >= 0 && i >= lo - 8; i--) {
      if (lines[i].$2 >= y) return lines[i];
    }
    return (y, y);
  }

  for (final item in page.items) {
    switch (item) {
      case TextLinesItem():
        final para = page.paragraphs[item.paragraph];
        // Por faixa, o trecho de linhas aberto (primeira, quantas).
        final open = <int, (int, int)>{};
        void close(int k, (int, int) run) {
          final s = strips[k];
          s.items.add(
            TextLinesItem(
              s.indexOf(para, page.sourceOf(item.paragraph)),
              run.$1,
              run.$2,
              item.dx,
              item.dy - s.top,
            ),
          );
        }

        for (var l = item.firstLine; l < item.firstLine + item.lineCount; l++) {
          final info = para.lineAt(l);
          final top = item.dy + info.top;
          final (a, b) = range(top, top + info.height);
          for (var k = a; k <= b; k++) {
            final run = open[k];
            if (run != null && run.$1 + run.$2 == l) {
              open[k] = (run.$1, run.$2 + 1);
            } else {
              if (run != null) close(k, run);
              open[k] = (l, 1);
            }
          }
        }
        final keys = open.keys.toList()..sort();
        for (final k in keys) {
          close(k, open[k]!);
        }
      case ImageItem(:final rect):
        final (a, b) = range(rect.top, rect.bottom);
        for (var k = a; k <= b; k++) {
          strips[k].items.add(
            ImageItem(
              item.path,
              rect.translate(0, -strips[k].top),
              item.objectFit,
              node: item.node,
              alt: item.alt,
            ),
          );
        }
      case TableRegionItem(:final rect):
        // Em cada faixa, só a parte dela.
        final (a, b) = range(rect.top, rect.bottom);
        for (var k = a; k <= b; k++) {
          final s = strips[k];
          final top = math.max(rect.top, s.top);
          final bottom = math.min(rect.bottom, s.top + s.height);
          if (bottom <= top) continue;
          s.items.add(
            item.withRect(
              LayoutRect(rect.left, top - s.top, rect.width, bottom - top),
            ),
          );
        }
      case BoxDecorationItem(:final rect):
        final (a, b) = range(rect.top, rect.bottom);
        for (var k = a; k <= b; k++) {
          strips[k].items.add(
            BoxDecorationItem(
              rect.translate(0, -strips[k].top),
              item.hasBackground,
              item.sides,
              item.radii,
              node: item.node,
              styleRef: item.styleRef,
            ),
          );
        }
      case ListMarkerItem():
        final line = lineAround(item.baseline);
        final (a, b) = range(line.$1, line.$2);
        for (var k = a; k <= b; k++) {
          strips[k].items.add(
            ListMarkerItem(
              item.text,
              item.style,
              item.x,
              item.baseline - strips[k].top,
              textStyle: item.textStyle,
              node: item.node,
            ),
          );
        }
    }
  }
  for (final s in page.positions) {
    final (a, b) = range(s.rect.top, s.rect.bottom);
    final para = s.paragraph < 0 ? null : page.paragraphs[s.paragraph];
    for (var k = a; k <= b; k++) {
      // O parágrafo na faixa, se alguma linha dele caiu nela.
      final index = para == null ? -1 : strips[k].indexIfPresent(para);
      strips[k].positions.add(
        PositionSpan(
          s.rect.translate(0, -strips[k].top),
          s.node,
          s.start,
          s.end,
          paragraph: index,
          textStart: index < 0 ? -1 : s.textStart,
          subtreeEnd: s.subtreeEnd,
        ),
      );
    }
  }
  return [
    for (final s in strips)
      PageContent(
        paragraphs: s.paragraphs,
        sources: s.sources,
        items: s.items,
        positions: s.positions,
        clip: LayoutRect(clip.left, 0, clip.width, s.height),
        start: page.start,
        styleEpoch: page.styleEpoch,
      ),
  ];
}

/// Uma faixa da rolagem contínua em montagem.
final class _Strip {
  _Strip(this.top, this.height);

  /// Topo da faixa na página do capítulo.
  final double top;

  /// Altura da faixa.
  final double height;
  final List<MeasuredParagraph> paragraphs = [];

  /// Paralela a [paragraphs].
  final List<ParagraphSource?> sources = [];
  final Map<MeasuredParagraph, int> _indices = Map.identity();
  final List<PaintItem> items = [];
  final List<PositionSpan> positions = [];

  /// Índice de [p] em [paragraphs] (acrescentado na primeira vez, com a
  /// ligação [source] dele).
  int indexOf(MeasuredParagraph p, ParagraphSource? source) =>
      _indices[p] ??= () {
        paragraphs.add(p);
        sources.add(source);
        return paragraphs.length - 1;
      }();

  /// Índice de [p] em [paragraphs], ou −1 se ele não está na faixa.
  int indexIfPresent(MeasuredParagraph p) => _indices[p] ?? -1;
}
