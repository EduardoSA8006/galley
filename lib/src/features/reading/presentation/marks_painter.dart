/// A pintura das marcações e da seleção nas páginas (SP7 7a, spec §8.4):
/// fundos por baixo do texto; sublinhados e seleção por cima.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reading/domain/highlight.dart';

/// Cor padrão da seleção (ARGB).
const int kDefaultSelectionColor = 0x663390FF;

/// O intervalo do documento que [page] pode desenhar: do início do
/// primeiro trecho mostrado ao fim do último (um elemento vale o caractere
/// dele). `null` sem trecho mostrado. Guardado por conteúdo.
({DocumentPosition start, DocumentPosition end})? drawnRangeOf(
  PageContent page,
) {
  final cached = _ranges[page];
  if (cached != null) return cached.range;
  final spine = page.start.spineIndex;
  DocumentPosition? lo;
  DocumentPosition? hi;
  for (final s in page.positions) {
    if (!spanShownOnPage(s, page)) continue;
    final a = DocumentPosition(spine, s.node, s.start);
    final b = DocumentPosition(spine, s.node, math.max(s.end, s.start + 1));
    if (lo == null || a < lo) lo = a;
    if (hi == null || b > hi) hi = b;
  }
  final range = lo == null || hi == null ? null : (start: lo, end: hi);
  _ranges[page] = _Range(range);
  return range;
}

final class _Range {
  const _Range(this.range);
  final ({DocumentPosition start, DocumentPosition end})? range;
}

final Expando<_Range> _ranges = Expando<_Range>('drawnRangeOf');

/// Pinta as marcações ([highlights]) e a [selection] numa página, pelas
/// caixas de `rectsForRange`.
///
/// - `below: true`: os fundos das marcações (entre o fundo da página e o
///   texto).
/// - `below: false`: os sublinhados (espessura `max(1.5, altura × 0.06)`,
///   na base da caixa) e a seleção, por cima do texto.
///
/// Um capítulo cujas marcações ainda não foram ajustadas ao texto
/// ([HighlightIndex.isAdjusted]) não é desenhado: [onPending] recebe o
/// spine (quem tem o texto o pede e, ajustado, chama [changed]).
///
/// Notifica quando algo do que pinta muda: quem desenha repinta só as
/// camadas (o `Picture` da página fica).
final class MarksPainter extends ChangeNotifier {
  /// Pintor com [highlights] (vazio, se `null`).
  MarksPainter({HighlightIndex? highlights, this.onPending})
    : _highlights = highlights ?? HighlightIndex.empty();

  HighlightIndex _highlights;
  ({DocumentPosition start, DocumentPosition end})? _selection;
  int _selectionColor = kDefaultSelectionColor;

  /// Chamado (na pintura) com o spine de marcações ainda não ajustadas.
  void Function(int spine)? onPending;

  /// O índice das marcações.
  HighlightIndex get highlights => _highlights;
  set highlights(HighlightIndex value) {
    if (identical(value, _highlights)) return;
    _highlights = value;
    notifyListeners();
  }

  /// A seleção, ou `null`.
  ({DocumentPosition start, DocumentPosition end})? get selection => _selection;
  set selection(({DocumentPosition start, DocumentPosition end})? value) {
    if (value == _selection) return;
    _selection = value;
    notifyListeners();
  }

  /// Cor da seleção (ARGB).
  int get selectionColor => _selectionColor;
  set selectionColor(int value) {
    if (value == _selectionColor) return;
    _selectionColor = value;
    notifyListeners();
  }

  /// O índice mudou por dentro (um capítulo foi ajustado): repinta.
  void changed() => notifyListeners();

  /// As marcações de [spine] desenháveis que cruzam `[from, to)`, na ordem
  /// da lista (vazio, e [onPending] chamado, se o capítulo espera ajuste).
  List<Highlight> drawable(
    int spine,
    DocumentPosition from,
    DocumentPosition to,
  ) {
    final index = _highlights;
    if (!index.hasSpine(spine)) return const [];
    if (!index.isAdjusted(spine)) {
      onPending?.call(spine);
      return const [];
    }
    return index.crossing(spine, from, to);
  }

  /// Pinta em [canvas] (coordenadas da página) as camadas de [page], que
  /// cobre `[pageStart, pageEnd)`: as de baixo do texto ([below]) ou as de
  /// cima.
  void paint(
    ui.Canvas canvas,
    PageContent page,
    DocumentPosition pageStart,
    DocumentPosition pageEnd, {
    required bool below,
  }) {
    final spine = page.start.spineIndex;
    for (final h in drawable(spine, pageStart, pageEnd)) {
      final style = h.style;
      if (style.isBackground != below) continue;
      final paint = ui.Paint()..color = ui.Color(style.color);
      for (final r in rectsForRange(page, h.start, h.end)) {
        if (below) {
          canvas.drawRect(
            ui.Rect.fromLTWH(r.left, r.top, r.width, r.height),
            paint,
          );
        } else {
          final t = math.max(1.5, r.height * 0.06);
          canvas.drawRect(
            ui.Rect.fromLTWH(r.left, r.top + r.height - t, r.width, t),
            paint,
          );
        }
      }
    }
    final selection = _selection;
    if (below || selection == null) return;
    if (selection.start.spineIndex != spine) return;
    final paint = ui.Paint()..color = ui.Color(_selectionColor);
    for (final r in rectsForRange(page, selection.start, selection.end)) {
      canvas.drawRect(
        ui.Rect.fromLTWH(r.left, r.top, r.width, r.height),
        paint,
      );
    }
  }
}
