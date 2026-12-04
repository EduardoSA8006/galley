/// A pintura das marcações, dos resultados de busca, da frase falada e da
/// seleção nas páginas (SP7 7a, spec §8.4; SP7b): fundos, resultados e
/// frase falada por baixo do texto; sublinhados e seleção por cima.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reading/domain/highlight.dart';
import 'package:galley/src/features/reading/domain/highlight_colors.dart';

/// Cor padrão da seleção (ARGB).
const int kDefaultSelectionColor = 0x663390FF;

/// Uma faixa do documento `[start, end)`.
typedef MarkRange = ({DocumentPosition start, DocumentPosition end});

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
///   texto) e, por cima deles e ainda por baixo do texto, os outros
///   resultados de busca ([searchHits], [searchOtherColor]) e o escolhido
///   ([searchHit], [searchHitColor]); por cima dos resultados, ainda por
///   baixo do texto, a frase falada ([spoken], [spokenColor]).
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
  MarkRange? _searchHit;
  List<MarkRange> _searchHits = [];
  int _searchHitColor = highlightColorsFor(null).searchHit;
  int _searchOtherColor = highlightColorsFor(null).searchOther;
  MarkRange? _spoken;
  int _spokenColor = highlightColorsFor(null).spoken;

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

  /// O resultado de busca escolhido, ou `null`.
  MarkRange? get searchHit => _searchHit;
  set searchHit(MarkRange? value) {
    if (value == _searchHit) return;
    _searchHit = value;
    notifyListeners();
  }

  /// Os outros resultados de busca pintados (`highlightAll`), em ordem do
  /// livro (sem sobreposição).
  List<MarkRange> get searchHits => List.unmodifiable(_searchHits);
  set searchHits(List<MarkRange> value) {
    if (value.isEmpty && _searchHits.isEmpty) return;
    _searchHits = List.of(value)..sort((a, b) => a.start.compareTo(b.start));
    notifyListeners();
  }

  /// Acrescenta [more] (que vêm depois dos já guardados, em ordem do livro)
  /// aos [searchHits].
  void addSearchHits(Iterable<MarkRange> more) {
    final before = _searchHits.length;
    _searchHits.addAll(more);
    if (_searchHits.length == before) return;
    // Fora de ordem (não deveria): reordena para a busca binária.
    if (before > 0 &&
        _searchHits[before].start < _searchHits[before - 1].start) {
      _searchHits.sort((a, b) => a.start.compareTo(b.start));
    }
    notifyListeners();
  }

  /// Cor do resultado escolhido (ARGB).
  int get searchHitColor => _searchHitColor;

  /// Cor dos outros resultados (ARGB).
  int get searchOtherColor => _searchOtherColor;

  /// Troca as cores dos resultados de busca (só repinta as camadas).
  void setSearchColors({required int hit, required int other}) {
    if (hit == _searchHitColor && other == _searchOtherColor) return;
    _searchHitColor = hit;
    _searchOtherColor = other;
    notifyListeners();
  }

  /// A faixa falada (TTS), ou `null`. Fica no capítulo do início (quem a
  /// dá corta um fim em outro capítulo).
  MarkRange? get spoken => _spoken;
  set spoken(MarkRange? value) {
    if (value == _spoken) return;
    _spoken = value;
    notifyListeners();
  }

  /// Cor da frase falada (ARGB). Trocá-la só repinta as camadas.
  int get spokenColor => _spokenColor;
  set spokenColor(int value) {
    if (value == _spokenColor) return;
    _spokenColor = value;
    notifyListeners();
  }

  /// Os [searchHits] de [spine] que cruzam `[from, to)` (busca binária: a
  /// lista é ordenada e sem sobreposição, então os fins também crescem).
  List<MarkRange> searchHitsCrossing(
    DocumentPosition from,
    DocumentPosition to,
  ) {
    final hits = _searchHits;
    var lo = 0;
    var hi = hits.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (hits[mid].end <= from) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final out = <MarkRange>[];
    for (var i = lo; i < hits.length && hits[i].start < to; i++) {
      out.add(hits[i]);
    }
    return out;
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
    if (below) {
      _paintSearch(canvas, page, pageStart, pageEnd);
      _paintSpoken(canvas, page, pageStart, pageEnd);
      return;
    }
    final selection = _selection;
    if (selection == null) return;
    if (selection.start.spineIndex != spine) return;
    final paint = ui.Paint()..color = ui.Color(_selectionColor);
    for (final r in rectsForRange(page, selection.start, selection.end)) {
      canvas.drawRect(
        ui.Rect.fromLTWH(r.left, r.top, r.width, r.height),
        paint,
      );
    }
  }

  void _paintSearch(
    ui.Canvas canvas,
    PageContent page,
    DocumentPosition pageStart,
    DocumentPosition pageEnd,
  ) {
    final chosen = _searchHit;
    if (_searchHits.isNotEmpty) {
      final paint = ui.Paint()..color = ui.Color(_searchOtherColor);
      for (final h in searchHitsCrossing(pageStart, pageEnd)) {
        if (h == chosen) continue;
        _fill(canvas, page, h, paint);
      }
    }
    if (chosen != null && chosen.end > pageStart && chosen.start < pageEnd) {
      _fill(
        canvas,
        page,
        chosen,
        ui.Paint()..color = ui.Color(_searchHitColor),
      );
    }
  }

  void _paintSpoken(
    ui.Canvas canvas,
    PageContent page,
    DocumentPosition pageStart,
    DocumentPosition pageEnd,
  ) {
    final spoken = _spoken;
    if (spoken == null) return;
    if (spoken.start.spineIndex != page.start.spineIndex) return;
    if (spoken.end <= pageStart || spoken.start >= pageEnd) return;
    _fill(canvas, page, spoken, ui.Paint()..color = ui.Color(_spokenColor));
  }

  static void _fill(
    ui.Canvas canvas,
    PageContent page,
    MarkRange range,
    ui.Paint paint,
  ) {
    for (final r in rectsForRange(page, range.start, range.end)) {
      canvas.drawRect(
        ui.Rect.fromLTWH(r.left, r.top, r.width, r.height),
        paint,
      );
    }
  }
}
