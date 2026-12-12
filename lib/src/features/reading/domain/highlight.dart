/// Marcação de texto (grifo) do leitor (spec §8.2). Dart puro.
library;

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:meta/meta.dart';

/// How a highlight is painted: a background or an underline, in an ARGB color.
@immutable
final class HighlightStyle {
  /// Paints the text background with [argb].
  const HighlightStyle.background(int argb) : color = argb, isBackground = true;

  /// Underlines the text with [argb].
  const HighlightStyle.underline(int argb) : color = argb, isBackground = false;

  /// `true` for a background, `false` for an underline.
  final bool isBackground;

  /// The color as ARGB (`0xAARRGGBB`).
  final int color;

  @override
  bool operator ==(Object other) =>
      other is HighlightStyle &&
      other.isBackground == isBackground &&
      other.color == color;

  @override
  int get hashCode => Object.hash(isBackground, color);

  @override
  String toString() =>
      'HighlightStyle.${isBackground ? 'background' : 'underline'}'
      '(0x${color.toRadixString(16).padLeft(8, '0')})';
}

/// A highlight between two positions in the book.
@immutable
final class Highlight {
  /// Creates the highlight.
  const Highlight({
    required this.id,
    required this.start,
    required this.end,
    required this.style,
  });

  /// Identifier chosen by the app. Must be unique among the highlights of
  /// the list.
  final String id;

  /// Start of the highlighted range.
  final DocumentPosition start;

  /// End of the highlighted range (exclusive). A highlight lives in the
  /// chapter (spine item) of [start]: an end in another chapter is cut at
  /// the end of that chapter.
  final DocumentPosition end;

  /// How the highlight is painted.
  final HighlightStyle style;

  @override
  bool operator ==(Object other) =>
      other is Highlight &&
      other.id == id &&
      other.start == start &&
      other.end == end &&
      other.style == style;

  @override
  int get hashCode => Object.hash(id, start, end, style);

  @override
  String toString() => 'Highlight($id, $start..$end, $style)';
}

/// Fim de um capítulo cujo texto ainda não chegou (maior que qualquer nó):
/// o corte de uma marcação que termina em outro capítulo.
const int kUnknownChapterEnd = 1 << 30;

/// Uma marcação no índice: a original, a ordem dela na lista e o
/// intervalo em vigor (cortado ao capítulo; ajustado ao texto quando o
/// texto do capítulo chega).
final class _Entry {
  _Entry(this.original, this.order, this.rawStart, this.rawEnd)
    : current = _with(original, rawStart, rawEnd);

  final Highlight original;
  final int order;

  /// O intervalo da lista, ordenado e cortado ao capítulo de [rawStart].
  final DocumentPosition rawStart;
  final DocumentPosition rawEnd;

  /// A marcação em vigor ([original] se nada mudou).
  Highlight current;

  DocumentPosition get start => current.start;
  DocumentPosition get end => current.end;

  static Highlight _with(Highlight h, DocumentPosition s, DocumentPosition e) =>
      s == h.start && e == h.end
      ? h
      : Highlight(id: h.id, start: s, end: e, style: h.style);
}

/// As marcações de um capítulo, ordenadas por início, com o maior fim
/// acumulado por prefixo (a busca de [HighlightIndex.crossing]).
final class _Part {
  _Part(this.entries) {
    _sort();
  }

  final List<_Entry> entries;
  late List<DocumentPosition> _maxEnd;

  /// Ajustado ao texto (identidade do último texto usado; fraca).
  WeakReference<Object>? adjustedWith;
  bool adjusted = false;

  void _sort() {
    entries.sort((a, b) {
      final c = a.start.compareTo(b.start);
      return c != 0 ? c : a.order.compareTo(b.order);
    });
    final out = <DocumentPosition>[];
    DocumentPosition? max;
    for (final e in entries) {
      if (max == null || e.end > max) max = e.end;
      out.add(max);
    }
    _maxEnd = out;
  }

  void resort() => _sort();

  /// As entradas com `start < to`, `end > from` e não vazias.
  List<_Entry> crossing(DocumentPosition from, DocumentPosition to) {
    // Primeira com início >= to: as de antes começam antes de `to`.
    var lo = 0;
    var hi = entries.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (entries[mid].start < to) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final upper = lo;
    // Primeira cujo maior fim acumulado passa de `from`.
    lo = 0;
    hi = upper;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_maxEnd[mid] > from) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    return [
      for (var i = lo; i < upper; i++)
        if (entries[i].end > from && entries[i].start < entries[i].end)
          entries[i],
    ];
  }
}

/// O índice das marcações do app (spec §8.4): por capítulo (item do
/// spine), ordenado por início, com busca binária pelas que cruzam um
/// intervalo.
///
/// - Montado **na hora** da lista: o intervalo é ordenado (trocar as pontas
///   não é ajuste) e um fim em outro capítulo vira o fim do capítulo do
///   início (`(spine, kUnknownChapterEnd, 0)`), sem olhar texto nenhum.
/// - [adjust], quando o texto do capítulo chega, corta cada marcação dele
///   ao texto (`clampToChapter`) e avisa `onAdjusted` uma vez por `id` em
///   toda a vida do índice (o diagnóstico `reading.positionOutOfText`).
/// - Enquanto um capítulo não foi ajustado ([isAdjusted]), [crossing]
///   devolve o intervalo cortado, sem ajuste.
final class HighlightIndex {
  /// Índice de [all] (a ordem da lista é a de [crossing]).
  HighlightIndex(List<Highlight> all) : all = List.unmodifiable(all) {
    final bySpine = <int, List<_Entry>>{};
    for (var i = 0; i < this.all.length; i++) {
      final h = this.all[i];
      var a = h.start;
      var b = h.end;
      if (a > b) (a, b) = (b, a);
      final spine = a.spineIndex;
      if (b.spineIndex != spine) {
        b = DocumentPosition(spine, kUnknownChapterEnd, 0, href: a.href);
      }
      (bySpine[spine] ??= []).add(_Entry(h, i, a, b));
    }
    for (final MapEntry(:key, :value) in bySpine.entries) {
      _parts[key] = _Part(value);
    }
  }

  /// Índice vazio.
  HighlightIndex.empty() : this(const []);

  /// As marcações, na ordem da lista.
  final List<Highlight> all;

  final Map<int, _Part> _parts = {};

  /// Ids já avisados em [adjust].
  final Set<String> _reported = {};

  /// Não há marcação.
  bool get isEmpty => all.isEmpty;

  /// Os capítulos com marcações.
  Iterable<int> get spines => _parts.keys;

  /// [spine] tem marcações.
  bool hasSpine(int spine) => _parts.containsKey(spine);

  /// As marcações de [spine] já foram ajustadas a um texto (ou não há).
  bool isAdjusted(int spine) => _parts[spine]?.adjusted ?? true;

  /// As marcações de [spine] que cruzam `[from, to)` (não vazias), na ordem
  /// da lista, com o intervalo em vigor.
  List<Highlight> crossing(
    int spine,
    DocumentPosition from,
    DocumentPosition to,
  ) {
    final part = _parts[spine];
    if (part == null || from >= to) return const [];
    final hits = part.crossing(from, to)
      ..sort((a, b) => a.order.compareTo(b.order));
    return [for (final e in hits) e.current];
  }

  /// Corta as marcações de [spine] ao [text] do capítulo (`clampToChapter`)
  /// e refaz a parte dele; [onAdjusted] recebe a marcação original de cada
  /// uma que mudou de lugar, uma vez por `id` na vida do índice. Repetir
  /// com o mesmo [text] não faz nada.
  void adjust(
    int spine,
    ReadingText text,
    void Function(Highlight h) onAdjusted,
  ) {
    final part = _parts[spine];
    if (part == null || text.spine != spine) return;
    if (part.adjusted && identical(part.adjustedWith?.target, text)) return;
    for (final e in part.entries) {
      final r = clampToChapter(e.rawStart, e.rawEnd, text);
      e.current = _Entry._with(e.original, r.start, r.end);
      if (r.adjusted && _reported.add(e.original.id)) onAdjusted(e.original);
    }
    part
      ..adjusted = true
      ..adjustedWith = WeakReference(text)
      ..resort();
  }
}
