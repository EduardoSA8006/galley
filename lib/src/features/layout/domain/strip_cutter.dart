import 'dart:collection';
import 'dart:math' as math;

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:meta/meta.dart';

/// Corta o conteúdo de um capítulo em rolagem nas faixas da altura da tela,
/// numa passada: cada item entra uma vez ([add], [addPosition]) e vai para
/// todas as faixas que cruza (linhas uma a uma), em coordenadas da faixa. As
/// faixas prontas saem por [takeUntil]; o resto, por [finish]. O resultado
/// não depende de em quantas partes elas saem.
///
/// As coordenadas de entrada são as da faixa contínua do capítulo (0 = o
/// topo da margem de cima).
final class StripCutter {
  /// Cria o cortador de faixas de [stripHeight] px, com o conteúdo na faixa
  /// horizontal de [clip]. [unwrap] dá o parágrafo que a página guarda no
  /// lugar do que o layout mediu. Sem [markers] (o capítulo não tem marcador
  /// de lista), as linhas não são lembradas. Com [tracked], responde a
  /// [stillOpen].
  StripCutter({
    required this.stripHeight,
    required this.clip,
    required this.styleEpoch,
    this.unwrap,
    this.markers = true,
    this.tracked = false,
  });

  /// Altura de cada faixa.
  final double stripHeight;

  /// Só `left` e `width` valem: o recorte horizontal das faixas.
  final LayoutRect clip;

  /// [PageContent.styleEpoch] das faixas.
  final int styleEpoch;

  /// Ver o construtor.
  final MeasuredParagraph Function(MeasuredParagraph)? unwrap;

  /// Ver o construtor.
  final bool markers;

  /// Ver o construtor.
  final bool tracked;

  /// Faixas já entregues.
  int get published => _base;
  int _base = 0;

  /// Entrou algo que faz o capítulo ter faixas (texto, imagem, posição,
  /// caixa que pinta); quem entrega decide para as caixas.
  bool hasContent = false;

  /// Parágrafos dos fragmentos entregues.
  int paragraphs = 0;

  /// Ordem de pintura do próximo item.
  int nextOrder = 0;

  /// As faixas abertas, a partir de [published].
  final List<_Strip> _open = [];
  bool _regions = false;

  /// Linhas (topo, fundo), para a faixa dos marcadores, e os marcadores que
  /// ainda a esperam.
  ///
  /// Aqui, as das faixas até [_gathered]; as outras ficam na faixa delas
  /// ([_Strip.lines]): ao lado de um float alto elas são muitas, e cada
  /// entrega só ordena as que já pode usar.
  final List<(double, double, int)> _lines = [];
  int _gathered = -1;
  int _lineCount = 0;
  final List<(int, ListMarkerItem)> _markers = [];

  /// Marcadores com a linha de base abaixo da faixa [_gathered], pela faixa
  /// dela: como as linhas, só entram na conta quando chega a vez.
  final SplayTreeMap<int, List<(int, ListMarkerItem)>> _laterMarkers =
      SplayTreeMap();

  _Strip _at(int k) {
    final i = k - _base;
    while (_open.length <= i) {
      _open.add(_Strip());
    }
    return _open[i];
  }

  void _addLine(int strip, double top, double bottom) {
    final line = (top, bottom, _lineCount++);
    if (strip <= _gathered) {
      _lines.add(line);
    } else {
      final s = _at(strip);
      if (s.lines.isEmpty) s.lines = [];
      s.lines.add(line);
    }
  }

  /// Faixas, parágrafos e linhas revistos a cada entrega: não crescem com o
  /// que já está aberto abaixo dela.
  @visibleForTesting
  int visits = 0;

  /// A faixa de [y]. Uma já entregue não recebe mais nada: o layout garante
  /// que ninguém volta a ela, e o que voltasse ficaria na primeira aberta.
  int _first(double y) {
    final k = y > 0 ? (y / stripHeight).floor() : 0;
    assert(
      _base == 0 || k >= _base,
      'item at $y falls on strip $k, already published (up to $_base)',
    );
    return k < _base ? _base : k;
  }

  /// A última faixa de algo que começa na faixa [first] e acaba em [bottom]
  /// (folga de 0,01 px).
  int _last(int first, double bottom) => bottom.isFinite
      ? math.max(first, ((bottom - 0.01) / stripHeight).floor())
      : first;

  /// Acrescenta [item], deslocado de ([dx], [dy]), na ordem de pintura
  /// [order]. O texto traz o [paragraph] medido e a ligação [source] dele.
  void add(
    int order,
    PaintItem item, {
    double dx = 0,
    double dy = 0,
    MeasuredParagraph? paragraph,
    ParagraphSource? source,
  }) {
    switch (item) {
      case TextLinesItem():
        _addText(order, item, dx, dy, paragraph!, source);
      case BoxDecorationItem():
        final r = item.rect.translate(dx, dy);
        if (!r.top.isFinite) return;
        final a = _first(r.top);
        _addBox(order, item, r, a, _last(a, r.bottom), late: false);
      case ImageItem():
        final r = item.rect.translate(dx, dy);
        if (!r.top.isFinite) return;
        final a = _first(r.top);
        final b = _last(a, r.bottom);
        for (var k = a; k <= b; k++) {
          _at(k).add(
            order,
            ImageItem(
              item.path,
              r.translate(0, -(k * stripHeight)),
              item.objectFit,
              node: item.node,
              alt: item.alt,
            ),
          );
        }
      case TableRegionItem():
        // Em cada faixa, só a parte dela.
        final r = item.rect.translate(dx, dy);
        if (!r.top.isFinite) return;
        _regions = true;
        final a = _first(r.top);
        final b = _last(a, r.bottom);
        for (var k = a; k <= b; k++) {
          final from = k * stripHeight;
          final top = math.max(r.top, from);
          final bottom = math.min(r.bottom, from + stripHeight);
          if (bottom <= top) continue;
          _at(k).add(
            order,
            item.withRect(
              LayoutRect(r.left, top - from, r.width, bottom - top),
            ),
          );
        }
      case ListMarkerItem():
        // Espera as linhas em volta: a faixa dele é a da linha que contém a
        // linha de base dele.
        final y = item.baseline + dy;
        if (!y.isFinite) return;
        final marker = (
          order,
          ListMarkerItem(
            item.text,
            item.style,
            item.x + dx,
            y,
            textStyle: item.textStyle,
            node: item.node,
          ),
        );
        final k = (y / stripHeight).floor();
        if (k <= _gathered) {
          _markers.add(marker);
        } else {
          (_laterMarkers[k] ??= []).add(marker);
        }
    }
  }

  void _addText(
    int order,
    TextLinesItem item,
    double dx,
    double dy,
    MeasuredParagraph paragraph,
    ParagraphSource? source,
  ) {
    final h = stripHeight;
    final m = unwrap == null ? paragraph : unwrap!(paragraph);
    final x = item.dx + dx;
    final y = item.dy + dy;
    final end = item.firstLine + item.lineCount;
    // Pode estar em mais de uma faixa ([_lastStrip]).
    var split = item.lineCount < m.lineCount;
    void put(int k, int first, int count) {
      final s = _at(k);
      if (tracked && split && k > (_lastStrip[m] ?? -1)) _lastStrip[m] = k;
      s.add(
        order,
        TextLinesItem(s.indexOf(m, source), first, count, x, y - k * h),
      );
    }

    // Quase sempre o trecho inteiro cai numa faixa só.
    var only = -1;
    var l = item.firstLine;
    var a = 0;
    var b = 0;
    for (; l < end; l++) {
      final info = m.lineAt(l);
      final top = y + info.top;
      if (!top.isFinite) return;
      final bottom = top + info.height;
      a = _first(top);
      b = _last(a, bottom);
      if (markers) _addLine(a, top, bottom);
      if (only < 0) only = a;
      if (a != only || b != only) break;
    }
    if (l == end) {
      if (only >= 0) put(only, item.firstLine, item.lineCount);
      return;
    }
    // Senão, por faixa, as linhas seguidas que caem nela.
    split = true;
    final runs = <_Run>[
      if (l > item.firstLine) _Run(only, item.firstLine, l - item.firstLine),
    ];
    while (true) {
      for (var k = a; k <= b; k++) {
        _Run? run;
        for (final r in runs) {
          if (r.strip == k) run = r;
        }
        if (run == null) {
          runs.add(_Run(k, l, 1));
        } else if (run.first + run.count == l) {
          run.count++;
        } else {
          put(k, run.first, run.count);
          run
            ..first = l
            ..count = 1;
        }
      }
      if (++l >= end) break;
      final info = m.lineAt(l);
      final top = y + info.top;
      final bottom = top + info.height;
      a = _first(top);
      b = _last(a, bottom);
      if (markers) _addLine(a, top, bottom);
    }
    for (final r in runs) {
      put(r.strip, r.first, r.count);
    }
  }

  void _addBox(
    int order,
    BoxDecorationItem item,
    LayoutRect rect,
    int from,
    int to, {
    required bool late,
  }) {
    for (var k = from; k <= to; k++) {
      final moved = BoxDecorationItem(
        rect.translate(0, -(k * stripHeight)),
        item.hasBackground,
        item.sides,
        item.radii,
        node: item.node,
        styleRef: item.styleRef,
      );
      if (late) {
        _at(k).addLate(order, moved);
      } else {
        _at(k).add(order, moved);
      }
    }
  }

  /// Acrescenta a página única [page] (o layout simples).
  void addPage(PageContent page) {
    hasContent = true;
    paragraphs += page.paragraphs.length;
    for (final item in page.items) {
      final p = item is TextLinesItem ? item.paragraph : -1;
      add(
        nextOrder++,
        item,
        paragraph: p < 0 ? null : page.paragraphs[p],
        source: p < 0 ? null : page.sourceOf(p),
      );
    }
    for (final span in page.positions) {
      addPosition(
        span,
        paragraph: span.paragraph < 0 ? null : page.paragraphs[span.paragraph],
      );
    }
  }

  /// Acrescenta a caixa [item], que só agora tem tamanho, no lugar dela na
  /// pintura ([order]): nas faixas abertas ou, com [upTo], só até a faixa
  /// [upTo] (a caixa ainda aberta, com altura provisória).
  void addLateBox(
    int order,
    BoxDecorationItem item, {
    double dx = 0,
    double dy = 0,
    int? upTo,
  }) {
    final r = item.rect.translate(dx, dy);
    if (!r.top.isFinite) return;
    final a = math.max(0, (r.top / stripHeight).floor());
    var b = _last(a, r.bottom);
    if (upTo != null && b > upTo) b = upTo;
    _addBox(order, item, r, math.max(a, _base), b, late: true);
  }

  /// Acrescenta o trecho [span], deslocado de ([dx], [dy]), do parágrafo
  /// [paragraph]. Os [embedded] (de conteúdo embutido) ficam depois dos do
  /// fluxo. Vem depois dos itens do mesmo parágrafo.
  void addPosition(
    PositionSpan span, {
    double dx = 0,
    double dy = 0,
    MeasuredParagraph? paragraph,
    bool embedded = false,
  }) {
    final h = stripHeight;
    final top = span.rect.top + dy;
    if (!top.isFinite) return;
    final m = paragraph == null || unwrap == null
        ? paragraph
        : unwrap!(paragraph);
    final a = _first(top);
    final b = _last(a, top + span.rect.height);
    // A primeira faixa que mostra o trecho, pelo critério do índice
    // ([spanShownOnPage]): a menos de 0,01 px do pé, só a seguinte.
    final shown = a < b && top - a * h >= h - 0.01 ? a + 1 : a;
    for (var k = a; k <= b; k++) {
      final s = _at(k);
      if (k == shown &&
          (span.node < s.minNode ||
              (span.node == s.minNode && span.start < s.minOffset))) {
        s
          ..minNode = span.node
          ..minOffset = span.start;
        if (k > _changed) _changed = k;
      }
      final index = m == null ? -1 : s.indexIfPresent(m);
      (embedded ? s.embedded : s.positions).add(
        PositionSpan(
          LayoutRect(
            span.rect.left + dx,
            top - k * h,
            span.rect.width,
            span.rect.height,
          ),
          span.node,
          span.start,
          span.end,
          paragraph: index,
          textStart: index < 0 ? -1 : span.textStart,
          subtreeEnd: span.subtreeEnd,
        ),
      );
    }
  }

  /// A última faixa cuja menor posição mudou desde o último [firstOpen].
  int _changed = -1;

  /// A menor posição que só as faixas abertas mostram, ou `null`. Cada faixa
  /// guarda a menor dela em diante: só se revê até a última que mudou.
  ({int node, int offset})? get firstOpen {
    if (_open.isEmpty) return null;
    for (var i = math.min(_changed - _base, _open.length - 1); i >= 0; i--) {
      visits++;
      final s = _open[i];
      final next = i + 1 < _open.length ? _open[i + 1] : null;
      final own =
          next == null ||
          s.minNode < next.restNode ||
          (s.minNode == next.restNode && s.minOffset < next.restOffset);
      s
        ..restNode = own ? s.minNode : next.restNode
        ..restOffset = own ? s.minOffset : next.restOffset;
    }
    _changed = -1;
    final s = _open.first;
    return s.restNode == _noNode
        ? null
        : (node: s.restNode, offset: s.restOffset);
  }

  /// A última faixa que usa cada parágrafo entregue aos pedaços ou em mais de
  /// uma ([tracked]). O que coube inteiro numa só (quase todos) fica de fora:
  /// nenhuma outra o usa.
  final Map<MeasuredParagraph, int> _lastStrip = Map.identity();

  /// Dos parágrafos de [lists], todos de faixas já entregues, os que as
  /// abertas também usam, uma vez cada. Os outros são esquecidos.
  List<MeasuredParagraph> stillOpen(Iterable<List<MeasuredParagraph>> lists) {
    if (_lastStrip.isEmpty) return const [];
    final out = Set<MeasuredParagraph>.identity();
    for (final list in lists) {
      for (final p in list) {
        visits++;
        final last = _lastStrip[p];
        if (last == null) continue;
        if (last >= _base) {
          out.add(p);
        } else {
          _lastStrip.remove(p);
        }
      }
    }
    return [...out];
  }

  /// Entrega as faixas antes da faixa [count]. Nada mais pode começar acima
  /// de [settled] (≥ o pé delas). [start]: o início do capítulo, para a
  /// faixa sem posições.
  List<PageContent> takeUntil(
    int count,
    double settled,
    DocumentPosition start,
  ) {
    if (count <= _base) return const [];
    _placeMarkers(settled);
    return _seal(count, stripHeight, start);
  }

  /// Entrega o resto: o capítulo acaba em [extent] e o conteúdo dele em
  /// [contentBottom]. O que passa de [extent] fica na última faixa.
  List<PageContent> finish(
    double extent,
    double contentBottom,
    DocumentPosition start,
  ) {
    final h = stripHeight;
    _placeMarkers(double.infinity);
    final count = math.max(
      _base + 1,
      math.max(1, ((extent - 0.01) / h).ceil()),
    );
    if (_regions) _clipRegions(contentBottom);
    if (_base + _open.length > count) _foldInto(count - 1);
    return _seal(
      count,
      math.max(1, math.min(h, extent - (count - 1) * h)),
      start,
    );
  }

  /// Fecha as faixas até [count]; a última tem [tail] px.
  List<PageContent> _seal(int count, double tail, DocumentPosition start) {
    final n = count - _base;
    _at(count - 1);
    final out = [
      for (var i = 0; i < n; i++)
        PageContent(
          paragraphs: _open[i].paragraphs,
          sources: _open[i].sources,
          items: _open[i].ordered(),
          positions: _open[i].allPositions(),
          clip: LayoutRect(
            clip.left,
            0,
            clip.width,
            i == n - 1 ? tail : stripHeight,
          ),
          start: start,
          styleEpoch: styleEpoch,
        ),
    ];
    _open.removeRange(0, n);
    _base = count;
    return out;
  }

  /// Põe os marcadores com a linha de base acima de [settled] nas faixas da
  /// linha que a contém (inteiro na faixa da primeira linha do item, mesmo
  /// cortado na borda).
  void _placeMarkers(double settled) {
    if (!markers) return;
    final upTo = settled.isFinite
        ? (settled / stripHeight).floor()
        : _base + _open.length - 1;
    for (
      var k = math.max(_gathered + 1, _base);
      k <= upTo && k < _base + _open.length;
      k++
    ) {
      final s = _open[k - _base];
      _lines.addAll(s.lines);
      s.lines = const [];
    }
    for (
      var k = _laterMarkers.firstKey();
      k != null && (k <= upTo || !settled.isFinite);
      k = _laterMarkers.firstKey()
    ) {
      _markers.addAll(_laterMarkers.remove(k)!);
    }
    if (upTo > _gathered) _gathered = upTo;
    visits += _lines.length + _markers.length;
    // Mesmo topo: a que entrou antes.
    _lines.sort((a, b) {
      final c = a.$1.compareTo(b.$1);
      return c != 0 ? c : a.$3.compareTo(b.$3);
    });
    final waiting = <(int, ListMarkerItem)>[];
    for (final (order, m) in _markers) {
      final y = m.baseline;
      if (y >= settled) {
        waiting.add((order, m));
        continue;
      }
      var lo = 0;
      var hi = _lines.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (_lines[mid].$1 <= y) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      var top = y;
      var bottom = y;
      for (var i = lo - 1; i >= 0 && i >= lo - _linesBack; i--) {
        if (_lines[i].$2 >= y) {
          (top, bottom, _) = _lines[i];
          break;
        }
      }
      if (!top.isFinite) continue;
      // Uma linha mais alta que a tela (ao lado) pode começar em faixa já
      // entregue: ali o marcador ficaria mais de uma tela abaixo do pé.
      final a = math.max(_base, (top / stripHeight).floor());
      final b = _last(a, bottom);
      for (var k = a; k <= b; k++) {
        _at(k).addLate(
          order,
          ListMarkerItem(
            m.text,
            m.style,
            m.x,
            y - k * stripHeight,
            textStyle: m.textStyle,
            node: m.node,
          ),
        );
      }
    }
    _markers
      ..clear()
      ..addAll(waiting);
    // Os que faltam ficam abaixo de [settled]: das linhas acima dele, só
    // olham as [_linesBack] últimas.
    var above = 0;
    while (above < _lines.length && _lines[above].$1 <= settled) {
      above++;
    }
    if (above > _linesBack) _lines.removeRange(0, above - _linesBack);
  }

  /// As regiões de tabela não passam do fim do conteúdo, [bottom].
  void _clipRegions(double bottom) {
    for (var i = 0; i < _open.length; i++) {
      final end = bottom - (_base + i) * stripHeight;
      if (end >= stripHeight) continue;
      final s = _open[i];
      for (var j = s.items.length - 1; j >= 0; j--) {
        final item = s.items[j];
        if (item is! TableRegionItem ||
            item.rect.bottom <= end + kLayoutEpsilon) {
          continue;
        }
        final r = item.rect;
        if (end - r.top <= kLayoutEpsilon) {
          s.items.removeAt(j);
          s.orders.removeAt(j);
        } else {
          s.items[j] = item.withRect(
            LayoutRect(r.left, r.top, r.width, end - r.top),
          );
        }
      }
    }
  }

  /// Passa para a faixa [last] o que caiu nas seguintes: conteúdo que
  /// transborda do fim do capítulo.
  void _foldInto(int last) {
    final into = _at(last);
    final i0 = last - _base;
    // Onde está, na última faixa, o item de cada ordem de pintura.
    final at = {for (var i = 0; i < into.orders.length; i++) into.orders[i]: i};
    final late = {for (final (order, _) in into.late) order};
    for (var i = i0 + 1; i < _open.length; i++) {
      final extra = _open[i];
      final dy = (i - i0) * stripHeight;
      for (final (order, item) in [
        for (var j = 0; j < extra.items.length; j++)
          (extra.orders[j], extra.items[j]),
        ...extra.late,
      ]) {
        // O que já aparece na última faixa só segue nela.
        final seen = at[order];
        switch (item) {
          case TextLinesItem():
            final m = extra.paragraphs[item.paragraph];
            final index = into.indexOf(m, extra.sources[item.paragraph]);
            if (seen != null) {
              final before = into.items[seen] as TextLinesItem;
              final first = math.min(before.firstLine, item.firstLine);
              final end = math.max(
                before.firstLine + before.lineCount,
                item.firstLine + item.lineCount,
              );
              into.items[seen] = TextLinesItem(
                index,
                first,
                end - first,
                before.dx,
                before.dy,
              );
            } else {
              at[order] = into.items.length;
              into
                ..unordered = true
                ..add(
                  order,
                  TextLinesItem(
                    index,
                    item.firstLine,
                    item.lineCount,
                    item.dx,
                    item.dy + dy,
                  ),
                );
            }
          case ImageItem():
            if (seen != null || !late.add(order)) continue;
            into.addLate(
              order,
              ImageItem(
                item.path,
                item.rect.translate(0, dy),
                item.objectFit,
                node: item.node,
                alt: item.alt,
              ),
            );
          case BoxDecorationItem():
            if (seen != null || !late.add(order)) continue;
            into.addLate(
              order,
              BoxDecorationItem(
                item.rect.translate(0, dy),
                item.hasBackground,
                item.sides,
                item.radii,
                node: item.node,
                styleRef: item.styleRef,
              ),
            );
          case ListMarkerItem():
            if (!late.add(order)) continue;
            into.addLate(
              order,
              ListMarkerItem(
                item.text,
                item.style,
                item.x,
                item.baseline + dy,
                textStyle: item.textStyle,
                node: item.node,
              ),
            );
          case TableRegionItem():
            break;
        }
      }
      for (final (from, to) in [
        (extra.positions, into.positions),
        (extra.embedded, into.embedded),
      ]) {
        for (final p in from) {
          // Começou numa faixa anterior: já está na última.
          if (p.rect.top < 0) continue;
          final m = p.paragraph < 0 ? null : extra.paragraphs[p.paragraph];
          to.add(
            PositionSpan(
              p.rect.translate(0, dy),
              p.node,
              p.start,
              p.end,
              paragraph: m == null ? -1 : into.indexIfPresent(m),
              textStart: p.textStart,
              subtreeEnd: p.subtreeEnd,
            ),
          );
        }
      }
    }
    _open.length = i0 + 1;
  }
}

const int _noNode = 1 << 40;

/// Quantas linhas, para trás da linha de base de um marcador, podem ser a
/// dele.
const int _linesBack = 8;

/// Linhas seguidas de um item de texto numa faixa.
final class _Run {
  _Run(this.strip, this.first, this.count);

  final int strip;
  int first;
  int count;
}

/// Uma faixa em montagem.
final class _Strip {
  final List<MeasuredParagraph> paragraphs = [];

  /// Paralela a [paragraphs].
  final List<ParagraphSource?> sources = [];
  final Map<MeasuredParagraph, int> _indices = Map.identity();

  /// As linhas seguidas de um parágrafo apontam o mesmo: confere o último.
  MeasuredParagraph? _last;
  int _lastIndex = -1;

  final List<PaintItem> items = [];

  /// Ordem de pintura de cada um de [items] (paralela a ele).
  final List<int> orders = [];

  /// [items] recebeu algo fora da ordem.
  bool unordered = false;

  /// Itens que entram fora da ordem: marcadores e caixas com tamanho tardio.
  List<(int, PaintItem)> late = const [];

  final List<PositionSpan> positions = [];
  final List<PositionSpan> embedded = [];

  /// A menor posição que esta faixa é a primeira a mostrar.
  int minNode = _noNode;
  int minOffset = 0;

  /// A menor posição desta faixa em diante ([StripCutter.firstOpen]).
  int restNode = _noNode;
  int restOffset = 0;

  /// Linhas que começam nesta faixa e o cortador ainda não juntou às dele.
  List<(double, double, int)> lines = const [];

  /// Índice de [p] em [paragraphs] (acrescentado na primeira vez, com a
  /// ligação [source] dele).
  int indexOf(MeasuredParagraph p, ParagraphSource? source) {
    if (identical(p, _last)) return _lastIndex;
    _last = p;
    return _lastIndex = _indices[p] ??= () {
      paragraphs.add(p);
      sources.add(source);
      return paragraphs.length - 1;
    }();
  }

  /// Índice de [p] em [paragraphs], ou −1 se ele não está na faixa.
  int indexIfPresent(MeasuredParagraph p) =>
      identical(p, _last) ? _lastIndex : _indices[p] ?? -1;

  void add(int order, PaintItem item) {
    items.add(item);
    orders.add(order);
  }

  void addLate(int order, PaintItem item) {
    if (late.isEmpty) late = [];
    late.add((order, item));
  }

  /// Os itens, de trás para a frente.
  List<PaintItem> ordered() {
    if (unordered) {
      late = [
        for (var i = 0; i < items.length; i++) (orders[i], items[i]),
        ...late,
      ];
      items.clear();
      orders.clear();
    }
    if (late.isEmpty) return items;
    late.sort((a, b) => a.$1.compareTo(b.$1));
    final out = <PaintItem>[];
    var i = 0;
    for (final (order, item) in late) {
      while (i < items.length && orders[i] < order) {
        out.add(items[i++]);
      }
      out.add(item);
    }
    while (i < items.length) {
      out.add(items[i++]);
    }
    return out;
  }

  List<PositionSpan> allPositions() =>
      embedded.isEmpty ? positions : [...positions, ...embedded];
}
