/// Índice de páginas do livro (spec §8.6; Ruling T12 modelo de posição):
/// por página, a posição de leitura dela e as faixas de posições do
/// documento que ela mostra; o capítulo sai da posição da página no índice.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:galley/src/features/layout/domain/chapter_cache.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

/// Índice compacto das páginas do livro, em arranjos tipados.
///
/// Os capítulos são paginados fora de ordem (o da posição de leitura
/// primeiro), então cada capítulo tem os seus arranjos, que crescem dobrando
/// e são aparados quando o capítulo termina; o número global de uma página
/// é a soma das páginas dos capítulos anteriores **já paginados** — muda
/// quando um capítulo anterior termina, por isso a posição de leitura é
/// sempre uma [DocumentPosition], nunca um número de página.
///
/// Modelo de posição (Ruling T12): cada página guarda
/// - a posição de leitura ([startOf]): a menor posição **em fluxo** (fora de
///   float) que a página é a primeira a mostrar; sem ela, a menor que ela é
///   a primeira a mostrar; sem nenhuma, a menor mostrada; página sem
///   posições, o início dado pelo layout;
/// - as faixas `[início, fim)` de posições que ela é a primeira a mostrar
///   (uma posição mostrada em duas páginas — linha cortada na borda — é da
///   primeira). As faixas do capítulo ficam ordenadas e disjuntas; enquanto
///   o capítulo pagina, cada faixa é de um nó só (nó, início, fim); quando
///   ele termina, faixas vizinhas da mesma página se juntam e só o fim e a
///   página ficam (o fim da faixa anterior é o início implícito da
///   seguinte).
///
/// [pageOf] = a página que mostra a posição (a primeira, se mais de uma);
/// posição não mostrada (`display: none`, espaço colapsado) → a da próxima
/// posição mostrada do capítulo; antes de tudo o que o capítulo mostra → a
/// primeira página dele; depois → a última. Por construção, para toda
/// página que mostra alguma posição, `pageOf(startOf(p)) == p`, e uma
/// posição mostrada nunca cai numa página que não a mostra — em qualquer
/// tamanho de página, o que dá a manutenção da posição na repaginação.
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
      _runCounts = Int32List(math.max(0, chapterCount)),
      _runNodes = List.filled(math.max(0, chapterCount), null),
      _runStarts = List.filled(math.max(0, chapterCount), null),
      _runEnds = List.filled(math.max(0, chapterCount), null),
      _runPages = List.filled(math.max(0, chapterCount), null),
      _heads = Int32List(math.max(0, chapterCount) * 2),
      _extents = Float64List(math.max(0, chapterCount)),
      _first = Int32List(math.max(0, chapterCount) + 1);

  final Int32List _counts;
  final Uint8List _states;

  /// Posição de leitura de cada página (nó e deslocamento).
  final List<Int32List?> _nodes;
  final List<Int32List?> _offsets;

  /// Faixas de cada capítulo: quantidade, nó do fim, deslocamento do
  /// início (só enquanto o capítulo pagina; `null` depois), deslocamento do
  /// fim e página local.
  final Int32List _runCounts;
  final List<Int32List?> _runNodes;
  final List<Int32List?> _runStarts;
  final List<Int32List?> _runEnds;
  final List<Int32List?> _runPages;

  /// Por capítulo, a menor posição mostrada (nó, deslocamento).
  final Int32List _heads;

  /// Rolagem: extensão (px) da faixa de cada capítulo.
  final Float64List _extents;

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

  /// Bytes por página retidos pelo índice (média arredondada para cima de
  /// [retainedBytes] sobre [length]; 0 sem páginas): 8 da posição de
  /// leitura + 12 por faixa (nó e deslocamento do fim, página) — uma faixa
  /// por página no texto corrido, poucas com floats e células.
  int get bytesPerPage {
    final n = length;
    return n == 0 ? 0 : (retainedBytes + n - 1) ~/ n;
  }

  /// Bytes retidos pelos arranjos (com a folga do capítulo em andamento).
  int get retainedBytes {
    var bytes =
        _counts.lengthInBytes +
        _states.lengthInBytes +
        _first.lengthInBytes +
        _runCounts.lengthInBytes +
        _heads.lengthInBytes;
    for (var c = 0; c < _counts.length; c++) {
      bytes +=
          (_nodes[c]?.lengthInBytes ?? 0) +
          (_offsets[c]?.lengthInBytes ?? 0) +
          (_runNodes[c]?.lengthInBytes ?? 0) +
          (_runStarts[c]?.lengthInBytes ?? 0) +
          (_runEnds[c]?.lengthInBytes ?? 0) +
          (_runPages[c]?.lengthInBytes ?? 0);
    }
    return bytes;
  }

  /// Páginas do capítulo [spine] conhecidas até agora.
  int pageCountOf(int spine) => _counts[spine];

  /// Faixas guardadas do capítulo [spine].
  int runCountOf(int spine) => _runCounts[spine];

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

  /// A posição de leitura da página global [page].
  DocumentPosition startOf(int page) {
    final c = spineOf(page);
    final i = page - _first[c];
    return DocumentPosition(c, _nodes[c]![i], _offsets[c]![i]);
  }

  /// Página que mostra [p] (a primeira, se mais de uma); não mostrada → a
  /// da próxima posição mostrada do capítulo (antes de tudo, a primeira;
  /// depois de tudo, a última página dele). Capítulo sem páginas → a
  /// primeira página do capítulo seguinte com páginas, ou a última do
  /// livro se não houver; antes do livro → 0, depois → a última. −1 com o
  /// índice vazio.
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

  /// Página local (no capítulo [c], com páginas) de (nó, offset).
  int _localPageOf(int c, int node, int offset) {
    final runs = _runCounts[c];
    if (runs == 0) return 0;
    if (_compare(node, offset, _heads[2 * c], _heads[2 * c + 1]) < 0) {
      return 0;
    }
    final k = _firstEndAfter(c, node, offset);
    if (k == runs) return _counts[c] - 1;
    return _runPages[c]![k];
  }

  /// Primeira faixa do capítulo [c] cujo fim vem depois de (nó, offset);
  /// [_runCounts] se nenhuma.
  int _firstEndAfter(int c, int node, int offset) {
    final nodes = _runNodes[c]!;
    final ends = _runEnds[c]!;
    var lo = 0;
    var hi = _runCounts[c];
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_compare(nodes[mid], ends[mid], node, offset) > 0) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    return lo;
  }

  /// No capítulo [spine] (com páginas), a página de [p] já se sabe mesmo
  /// com o capítulo em andamento: alguma página registrada mostra uma
  /// posição ≥ [p] (provisório só para posição não mostrada num vão que uma
  /// página seguinte ainda venha a mostrar, como um float adiado).
  ///
  /// Com [setOpenLimit] (rolagem em partes), só se quem responde por [p] não
  /// pode mais mudar: o trecho o mostra, ou vem antes de tudo o que falta
  /// pôr. Compara-se o trecho, não [p]: um elemento (alvo do sumário e dos
  /// links) não aparece ele mesmo, e o texto dele pode estar por pôr
  /// enquanto o que está ao lado, posterior, já saiu.
  bool isDetermined(int spine, DocumentPosition p) {
    if (_counts[spine] == 0) return false;
    final runs = _runCounts[spine];
    if (runs == 0) return false;
    final limit = _openLimits[spine];
    if (limit != null) {
      final k = _firstEndAfter(spine, p.node, p.offset);
      if (k == runs) return false;
      final node = _runNodes[spine]![k];
      final start = _runStarts[spine]![k];
      return _compare(node, start, p.node, p.offset) <= 0 ||
          _compare(node, start, limit.node, limit.offset) < 0;
    }
    final last = runs - 1;
    return _compare(
          _runNodes[spine]![last],
          _runEnds[spine]![last],
          p.node,
          p.offset,
        ) >
        0;
  }

  /// Por capítulo em andamento na rolagem em partes, a primeira posição
  /// ainda por mostrar.
  final Map<int, ({int node, int offset})> _openLimits = {};

  /// O que falta mostrar do capítulo [spine] (em andamento) vem de [limit]
  /// em diante, na ordem do documento: conteúdo posterior pode já ter saído,
  /// ao lado dele. Vale até a próxima chamada ou o capítulo terminar.
  void setOpenLimit(int spine, ({int node, int offset}) limit) =>
      _openLimits[spine] = limit;

  /// Rolagem: extensão (px) da faixa do capítulo [spine]; 0 se ainda não
  /// se sabe.
  double scrollExtentOf(int spine) => _extents[spine];

  /// Guarda a extensão (px) da faixa do capítulo [spine] (rolagem).
  void setScrollExtent(int spine, double extent) => _extents[spine] = extent;

  /// Página local de [p] no capítulo [spine] (com páginas).
  int localPageOf(int spine, DocumentPosition p) =>
      _localPageOf(spine, p.node, p.offset);

  /// Entre alguns nós do capítulo [spine], o de menor página local depois de
  /// [page] ([localPageOf] do começo dele); `null` sem nenhum. [firstIn] dá o
  /// primeiro deles em `(after, upTo]`.
  ///
  /// Percorre as faixas, não os nós: no texto corrido há uma por página.
  int? nodeAfterPage(
    int spine,
    int page,
    int? Function(int after, int upTo) firstIn,
  ) {
    final runs = _runCounts[spine];
    int? best;
    int? node;
    void look(int at, int after, int upTo) {
      if (at <= page || best != null && at >= best! || upTo <= after) return;
      final found = firstIn(after, upTo);
      if (found == null) return;
      best = at;
      node = found;
    }

    // Antes do primeiro trecho mostrado: a página 0. Depois do último: a
    // última. Uma faixa vale até o nó do fim dela.
    var after = -1;
    if (runs > 0) {
      final head = _heads[2 * spine] - (_heads[2 * spine + 1] > 0 ? 0 : 1);
      look(0, after, head);
      after = math.max(after, head);
      final nodes = _runNodes[spine]!;
      final pages = _runPages[spine]!;
      for (var k = 0; k < runs; k++) {
        look(pages[k], after, nodes[k]);
        after = math.max(after, nodes[k]);
        if (best == page + 1) return node;
      }
    }
    look(runs == 0 ? 0 : _counts[spine] - 1, after, 0x7fffffff);
    return node;
  }

  // ------------------------------------------------------------- escrita

  /// O capítulo [spine] começa (de novo) a paginar: as páginas dele somem.
  void beginChapter(int spine) {
    _openLimits.remove(spine);
    _counts[spine] = 0;
    _extents[spine] = 0;
    _nodes[spine] = Int32List(8);
    _offsets[spine] = Int32List(8);
    _runCounts[spine] = 0;
    _runNodes[spine] = Int32List(8);
    _runStarts[spine] = Int32List(8);
    _runEnds[spine] = Int32List(8);
    _runPages[spine] = Int32List(8);
    _states[spine] = _inProgress;
    _dirty = true;
  }

  /// Acrescenta ao capítulo [spine] (em andamento) uma página que mostra os
  /// trechos [shown] (só os que estão dentro do recorte dela) e devolve a
  /// posição de leitura dela. [outOfFlow]: por nó, ≠ 0 se dentro de float
  /// (`null`: tudo em fluxo). [fallback]: o início dado pelo layout, para
  /// página sem posições.
  DocumentPosition addPage(
    int spine,
    List<PositionSpan> shown, {
    required DocumentPosition fallback,
    Uint8List? outOfFlow,
  }) {
    if (_states[spine] != _inProgress) beginChapter(spine);
    final page = _counts[spine];
    // Faixas da página (um nó cada), em ordem, juntando as que se tocam.
    final order = [...shown]
      ..sort((a, b) {
        if (a.node != b.node) return a.node < b.node ? -1 : 1;
        return a.start.compareTo(b.start);
      });
    final pieces = <int>[]; // nó, início, fim — o que a página é a 1ª a mostrar
    var minNode = -1;
    var minOffset = 0;
    var curNode = -1;
    var curStart = 0;
    var curEnd = 0;
    void flush() {
      if (curNode >= 0) _uncovered(spine, curNode, curStart, curEnd, pieces);
    }

    for (final s in order) {
      final end = math.max(s.end, s.start + 1);
      if (minNode < 0) {
        minNode = s.node;
        minOffset = s.start;
      }
      if (s.node == curNode && s.start <= curEnd) {
        if (end > curEnd) curEnd = end;
        continue;
      }
      flush();
      curNode = s.node;
      curStart = s.start;
      curEnd = end;
    }
    flush();
    // Posição de leitura.
    var startNode = -1;
    var startOffset = 0;
    var anyNode = -1;
    var anyOffset = 0;
    for (var i = 0; i < pieces.length; i += 3) {
      final node = pieces[i];
      final inFlow =
          outOfFlow == null ||
          node < 0 ||
          node >= outOfFlow.length ||
          outOfFlow[node] == 0;
      // Os pedaços saem em ordem: o primeiro de cada tipo é o menor.
      if (inFlow && startNode < 0) {
        startNode = node;
        startOffset = pieces[i + 1];
      }
      if (anyNode < 0) {
        anyNode = node;
        anyOffset = pieces[i + 1];
      }
    }
    final DocumentPosition start;
    if (startNode >= 0) {
      start = DocumentPosition(spine, startNode, startOffset);
    } else if (anyNode >= 0) {
      start = DocumentPosition(spine, anyNode, anyOffset);
    } else if (minNode >= 0) {
      start = DocumentPosition(spine, minNode, minOffset);
    } else {
      start = DocumentPosition(spine, fallback.node, fallback.offset);
    }
    for (var i = 0; i < pieces.length; i += 3) {
      _insertRun(spine, pieces[i], pieces[i + 1], pieces[i + 2], page);
    }
    // Posição de leitura da página.
    var nodes = _nodes[spine]!;
    var offsets = _offsets[spine]!;
    if (page == nodes.length) {
      nodes = _nodes[spine] = _grow(nodes, page);
      offsets = _offsets[spine] = _grow(offsets, page);
    }
    nodes[page] = start.node;
    offsets[page] = start.offset;
    _counts[spine] = page + 1;
    _dirty = true;
    return start;
  }

  /// Acrescenta a [out] (nó, início, fim) as partes de [node]
  /// `[start, end)` que nenhuma faixa do capítulo [c] cobre.
  void _uncovered(int c, int node, int start, int end, List<int> out) {
    final runs = _runCounts[c];
    final nodes = _runNodes[c]!;
    final starts = _runStarts[c]!;
    final ends = _runEnds[c]!;
    var cur = start;
    for (
      var k = _firstEndAfter(c, node, start);
      k < runs && nodes[k] == node && starts[k] < end;
      k++
    ) {
      if (cur < starts[k]) out.addAll([node, cur, starts[k]]);
      if (ends[k] > cur) cur = ends[k];
    }
    if (cur < end) out.addAll([node, cur, end]);
  }

  /// Insere a faixa (nó, `[start, end)`) da página local [page] — que
  /// nenhuma outra cobre — em ordem, juntando com as vizinhas da mesma
  /// página no mesmo nó (o vão entre trechos de um nó numa página é espaço
  /// de quebra de linha, que nenhuma outra página mostra).
  void _insertRun(int c, int node, int start, int end, int page) {
    var runs = _runCounts[c];
    var nodes = _runNodes[c]!;
    var starts = _runStarts[c]!;
    var ends = _runEnds[c]!;
    var pages = _runPages[c]!;
    // Primeira faixa que começa depois de (node, start).
    var lo = 0;
    var hi = runs;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_compare(nodes[mid], starts[mid], node, start) > 0) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    final at = lo;
    final prev = at - 1;
    if (prev >= 0 && pages[prev] == page && nodes[prev] == node) {
      ends[prev] = end;
      if (at < runs && pages[at] == page && nodes[at] == node) {
        // Junta também com a seguinte.
        ends[prev] = ends[at];
        _removeRun(c, at);
      }
    } else if (at < runs && pages[at] == page && nodes[at] == node) {
      starts[at] = start;
    } else {
      if (runs == nodes.length) {
        nodes = _runNodes[c] = _grow(nodes, runs);
        starts = _runStarts[c] = _grow(starts, runs);
        ends = _runEnds[c] = _grow(ends, runs);
        pages = _runPages[c] = _grow(pages, runs);
      }
      if (at < runs) {
        nodes.setRange(at + 1, runs + 1, nodes, at);
        starts.setRange(at + 1, runs + 1, starts, at);
        ends.setRange(at + 1, runs + 1, ends, at);
        pages.setRange(at + 1, runs + 1, pages, at);
      }
      nodes[at] = node;
      starts[at] = start;
      ends[at] = end;
      pages[at] = page;
      _runCounts[c] = ++runs;
    }
    // A menor posição mostrada do capítulo.
    _heads[2 * c] = nodes[0];
    _heads[2 * c + 1] = starts[0];
  }

  void _removeRun(int c, int at) {
    final runs = _runCounts[c];
    for (final a in [
      _runNodes[c]!,
      _runStarts[c]!,
      _runEnds[c]!,
      _runPages[c]!,
    ]) {
      a.setRange(at, runs - 1, a, at + 1);
    }
    _runCounts[c] = runs - 1;
  }

  /// O capítulo [spine] terminou: faixas vizinhas da mesma página se
  /// juntam (o vão entre elas já ia para essa página), os inícios das
  /// faixas saem e os arranjos são aparados ao tamanho.
  void completeChapter(int spine) {
    _openLimits.remove(spine);
    final n = _counts[spine];
    if (n == 0) {
      _nodes[spine] = null;
      _offsets[spine] = null;
      _clearRuns(spine);
    } else {
      final nodes = _nodes[spine]!;
      final offsets = _offsets[spine]!;
      if (nodes.length != n) {
        _nodes[spine] = Int32List(n)..setRange(0, n, nodes);
        _offsets[spine] = Int32List(n)..setRange(0, n, offsets);
      }
      final runs = _runCounts[spine];
      final rNodes = _runNodes[spine];
      final rEnds = _runEnds[spine];
      final rPages = _runPages[spine];
      if (runs == 0 || rNodes == null || rEnds == null || rPages == null) {
        _clearRuns(spine);
      } else {
        var kept = 0;
        for (var k = 0; k < runs; k++) {
          if (k + 1 < runs && rPages[k + 1] == rPages[k]) continue;
          rNodes[kept] = rNodes[k];
          rEnds[kept] = rEnds[k];
          rPages[kept] = rPages[k];
          kept++;
        }
        _runNodes[spine] = Int32List(kept)..setRange(0, kept, rNodes);
        _runEnds[spine] = Int32List(kept)..setRange(0, kept, rEnds);
        _runPages[spine] = Int32List(kept)..setRange(0, kept, rPages);
        _runStarts[spine] = null;
        _runCounts[spine] = kept;
      }
    }
    _states[spine] = _complete;
    _dirty = true;
  }

  /// Instantâneo das páginas do capítulo [spine] (terminado) para o cache
  /// por capítulo (Task 13); `null` se ele não terminou. [simple]: as
  /// páginas vieram do layout simples.
  ChapterPages? snapshotChapter(int spine, {bool simple = false}) {
    if (_states[spine] != _complete) return null;
    final n = _counts[spine];
    final runs = _runCounts[spine];
    return ChapterPages(
      pageCount: n,
      startNodes: _nodes[spine] ?? Int32List(0),
      startOffsets: _offsets[spine] ?? Int32List(0),
      runNodes: runs == 0 ? Int32List(0) : _runNodes[spine]!,
      runEnds: runs == 0 ? Int32List(0) : _runEnds[spine]!,
      runPages: runs == 0 ? Int32List(0) : _runPages[spine]!,
      headNode: _heads[2 * spine],
      headOffset: _heads[2 * spine + 1],
      simple: simple,
      scrollExtent: _extents[spine],
    );
  }

  /// Põe no capítulo [spine] as páginas [pages] de um instantâneo
  /// ([snapshotChapter]); o capítulo fica terminado. Os arranjos são
  /// compartilhados (o índice nunca muda os de um capítulo terminado).
  void restoreChapter(int spine, ChapterPages pages) {
    final n = pages.pageCount;
    _counts[spine] = n;
    _nodes[spine] = n == 0 ? null : pages.startNodes;
    _offsets[spine] = n == 0 ? null : pages.startOffsets;
    final runs = n == 0 ? 0 : pages.runNodes.length;
    if (runs == 0) {
      _clearRuns(spine);
    } else {
      _runCounts[spine] = runs;
      _runNodes[spine] = pages.runNodes;
      _runStarts[spine] = null;
      _runEnds[spine] = pages.runEnds;
      _runPages[spine] = pages.runPages;
    }
    _heads[2 * spine] = pages.headNode;
    _heads[2 * spine + 1] = pages.headOffset;
    _extents[spine] = pages.scrollExtent;
    _states[spine] = _complete;
    _dirty = true;
  }

  /// Volta o capítulo [spine] a "não paginado", sem páginas.
  void resetChapter(int spine) {
    _openLimits.remove(spine);
    _counts[spine] = 0;
    _extents[spine] = 0;
    _nodes[spine] = null;
    _offsets[spine] = null;
    _clearRuns(spine);
    _states[spine] = _notStarted;
    _dirty = true;
  }

  // ------------------------------------------------------------ internos

  void _clearRuns(int spine) {
    _runCounts[spine] = 0;
    _runNodes[spine] = null;
    _runStarts[spine] = null;
    _runEnds[spine] = null;
    _runPages[spine] = null;
  }

  static Int32List _grow(Int32List a, int used) =>
      Int32List(math.max(8, a.length * 2))..setRange(0, used, a);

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
