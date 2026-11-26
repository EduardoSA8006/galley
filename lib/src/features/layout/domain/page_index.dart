/// Índice de páginas do livro (spec §8.6): por página, só o ponto do
/// documento onde ela começa; o capítulo sai da posição da página no
/// índice.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:galley/src/features/layout/domain/document_position.dart';

/// Índice compacto das páginas do livro, em arranjos tipados.
///
/// Os capítulos são paginados fora de ordem (o da posição de leitura
/// primeiro), então cada capítulo tem os seus arranjos (`Int32List` do nó e
/// do deslocamento de início de cada página, que crescem dobrando e são
/// aparados quando o capítulo termina); o número global de uma página é a
/// soma das páginas dos capítulos anteriores **já paginados** — muda quando
/// um capítulo anterior termina, por isso a posição de leitura é sempre uma
/// [DocumentPosition], nunca um número de página.
///
/// Os métodos de escrita ([beginChapter], [addPage], [completeChapter],
/// [resetChapter]) são do paginador.
final class PageIndex {
  /// Índice vazio de um livro de [chapterCount] capítulos.
  PageIndex(int chapterCount)
    : _counts = Int32List(math.max(0, chapterCount)),
      _states = Uint8List(math.max(0, chapterCount)),
      _nodes = List.filled(math.max(0, chapterCount), null),
      _offsets = List.filled(math.max(0, chapterCount), null),
      _first = Int32List(math.max(0, chapterCount) + 1);

  final Int32List _counts;
  final Uint8List _states;
  final List<Int32List?> _nodes;
  final List<Int32List?> _offsets;

  /// Primeira página global de cada capítulo (somas de prefixo; a última
  /// entrada é [length]).
  final Int32List _first;
  bool _dirty = false;

  static const int _notStarted = 0;
  static const int _inProgress = 1;
  static const int _complete = 2;

  /// Quantidade de capítulos.
  int get chapterCount => _counts.length;

  /// Páginas conhecidas (de capítulos terminados ou em andamento).
  int get length {
    _refresh();
    return _first[_counts.length];
  }

  /// Bytes por página dos arranjos (nó + deslocamento, `Int32List`); o
  /// capítulo sai da posição no índice, sem custo por página.
  int get bytesPerPage => 8;

  /// Bytes retidos pelos arranjos (com a folga do capítulo em andamento).
  int get retainedBytes {
    var bytes =
        _counts.lengthInBytes + _states.lengthInBytes + _first.lengthInBytes;
    for (var c = 0; c < _counts.length; c++) {
      bytes +=
          (_nodes[c]?.lengthInBytes ?? 0) + (_offsets[c]?.lengthInBytes ?? 0);
    }
    return bytes;
  }

  /// Páginas do capítulo [spine] conhecidas até agora.
  int pageCountOf(int spine) => _counts[spine];

  /// O capítulo [spine] terminou de paginar.
  bool isComplete(int spine) => _states[spine] == _complete;

  /// O capítulo [spine] começou a paginar (em andamento ou terminado).
  bool isStarted(int spine) => _states[spine] != _notStarted;

  /// Todos os capítulos terminaram.
  bool get allComplete {
    for (var c = 0; c < _states.length; c++) {
      if (_states[c] != _complete) return false;
    }
    return true;
  }

  /// Primeira página global do capítulo [spine] (com 0 páginas, a do
  /// capítulo seguinte com páginas, ou [length]).
  int firstPageOfChapter(int spine) {
    _refresh();
    return _first[spine.clamp(0, _counts.length)];
  }

  /// Capítulo da página global [page].
  int spineOf(int page) {
    _check(page);
    // Último capítulo com `_first[c] <= page` e páginas.
    var lo = 0;
    var hi = _counts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_first[mid] <= page) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    // Capítulos de 0 páginas têm o mesmo `_first` do seguinte: a busca já
    // caiu no último deles; recua até um com páginas.
    while (_counts[lo] == 0) {
      lo--;
    }
    return lo;
  }

  /// Onde a página global [page] começa.
  DocumentPosition startOf(int page) {
    final c = spineOf(page);
    final i = page - _first[c];
    return DocumentPosition(c, _nodes[c]![i], _offsets[c]![i]);
  }

  /// Página que contém [p] (Revisão 4): no capítulo de [p], a maior página
  /// com início ≤ [p] (antes do início da primeira, a primeira); capítulo
  /// sem páginas → a primeira página do capítulo seguinte com páginas, ou a
  /// última do livro se não houver; antes do livro → 0, depois → a última.
  /// −1 com o índice vazio.
  int pageOf(DocumentPosition p) {
    _refresh();
    final total = _first[_counts.length];
    if (total == 0) return -1;
    final c = p.spineIndex;
    if (c < 0) return 0;
    if (c >= _counts.length) return total - 1;
    final n = _counts[c];
    if (n == 0) return math.min(_first[c], total - 1);
    return _first[c] + _localPageOf(c, p.node, p.offset);
  }

  /// Página local (no capítulo [c], com páginas) que contém (nó, offset).
  int _localPageOf(int c, int node, int offset) {
    final nodes = _nodes[c]!;
    final offsets = _offsets[c]!;
    var lo = 0;
    var hi = _counts[c] - 1;
    if (_compare(nodes[0], offsets[0], node, offset) > 0) return 0;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_compare(nodes[mid], offsets[mid], node, offset) <= 0) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// No capítulo [spine] (com páginas), há uma página que começa depois de
  /// [p] — a página de [p] está determinada mesmo com o capítulo em
  /// andamento.
  bool hasPageAfter(int spine, DocumentPosition p) {
    final n = _counts[spine];
    if (n == 0) return false;
    final last = n - 1;
    return _compare(
          _nodes[spine]![last],
          _offsets[spine]![last],
          p.node,
          p.offset,
        ) >
        0;
  }

  /// Página local de [p] no capítulo [spine] (com páginas).
  int localPageOf(int spine, DocumentPosition p) =>
      _localPageOf(spine, p.node, p.offset);

  /// Início da última página conhecida do capítulo [spine], ou `null`.
  DocumentPosition? lastStartOf(int spine) {
    final n = _counts[spine];
    if (n == 0) return null;
    return DocumentPosition(
      spine,
      _nodes[spine]![n - 1],
      _offsets[spine]![n - 1],
    );
  }

  // ------------------------------------------------------------- escrita

  /// O capítulo [spine] começa (de novo) a paginar: as páginas dele somem.
  void beginChapter(int spine) {
    _counts[spine] = 0;
    _nodes[spine] = Int32List(8);
    _offsets[spine] = Int32List(8);
    _states[spine] = _inProgress;
    _dirty = true;
  }

  /// Acrescenta ao capítulo [spine] (em andamento) uma página que começa em
  /// ([node], [offset]).
  void addPage(int spine, int node, int offset) {
    if (_states[spine] != _inProgress) beginChapter(spine);
    final n = _counts[spine];
    var nodes = _nodes[spine]!;
    var offsets = _offsets[spine]!;
    if (n == nodes.length) {
      nodes = _nodes[spine] = Int32List(n * 2)..setRange(0, n, nodes);
      offsets = _offsets[spine] = Int32List(n * 2)..setRange(0, n, offsets);
    }
    nodes[n] = node;
    offsets[n] = offset;
    _counts[spine] = n + 1;
    _dirty = true;
  }

  /// O capítulo [spine] terminou: arranjos aparados ao tamanho.
  void completeChapter(int spine) {
    final n = _counts[spine];
    final nodes = _nodes[spine];
    final offsets = _offsets[spine];
    if (n == 0) {
      _nodes[spine] = null;
      _offsets[spine] = null;
    } else if (nodes != null && offsets != null && nodes.length != n) {
      _nodes[spine] = Int32List(n)..setRange(0, n, nodes);
      _offsets[spine] = Int32List(n)..setRange(0, n, offsets);
    }
    _states[spine] = _complete;
    _dirty = true;
  }

  /// Volta o capítulo [spine] a "não paginado", sem páginas.
  void resetChapter(int spine) {
    _counts[spine] = 0;
    _nodes[spine] = null;
    _offsets[spine] = null;
    _states[spine] = _notStarted;
    _dirty = true;
  }

  // ------------------------------------------------------------ internos

  void _refresh() {
    if (!_dirty) return;
    _dirty = false;
    var sum = 0;
    for (var c = 0; c < _counts.length; c++) {
      _first[c] = sum;
      sum += _counts[c];
    }
    _first[_counts.length] = sum;
  }

  void _check(int page) {
    final total = length;
    if (page < 0 || page >= total) {
      throw RangeError.range(page, 0, total - 1, 'page');
    }
  }

  static int _compare(int n1, int o1, int n2, int o2) {
    if (n1 != n2) return n1 < n2 ? -1 : 1;
    if (o1 != o2) return o1 < o2 ? -1 : 1;
    return 0;
  }
}
