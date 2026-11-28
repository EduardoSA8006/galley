/// Floats de um contexto de formatação de bloco (spec §8.4 e §8.12 item 2;
/// CSS 2.1 §9.5): onde cada float fica e que faixa horizontal sobra para
/// as linhas, os blocos que não se sobrepõem a floats e o `clear`.
///
/// Coordenadas: as do contexto (no fluxo principal, as do fluxo — F-08: x
/// na área de conteúdo da página, y contínuo). Os tamanhos são os da
/// **caixa de margem** do float.
///
/// Regras de posição (CSS 2.1 §9.5.1, simplificadas): o topo de um float
/// nunca fica acima do topo de um float anterior nem de `atY`; um float
/// `left` vai o mais à esquerda possível, encostado nos `left` que cruzam a
/// sua faixa, e um `right` o mais à direita; se não couber entre eles, desce
/// para o fundo mais alto dos floats que cruzam a faixa e tenta de novo (com
/// alturas iguais, isso é "para baixo do mais baixo"). Um float mais largo
/// que o contêiner fica na primeira altura sem nenhum float cruzando, na
/// borda do seu lado (sem passar da esquerda do contêiner).
///
/// Custo: cada float entra em duas visões (uma para as consultas das
/// linhas, outra para a posição dos floats seguintes), cada uma podada por
/// um piso que só sobe ([release] para as linhas; o topo do último float
/// para a posição), com um heap pelo fundo — cada float sai de cada visão
/// uma vez (O(log n)). Uma consulta percorre só os floats vivos com topo
/// acima do fim da faixa, então floats empilhados um abaixo do outro custam
/// O(1) amortizado cada; o pior caso de uma consulta é O(floats que cruzam
/// a faixa ou terminam entre o piso e ela).
library;

import 'dart:math' as math;

import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/line_layout.dart';
import 'package:galley/src/features/style/domain/css_value.dart';

/// Um float posto num [FloatContext] (caixa de margem).
final class PlacedFloat {
  PlacedFloat._(this.left, this.width, this.top, this.bottom, this.right);

  /// Borda esquerda da caixa de margem.
  final double left;

  /// Largura da caixa de margem.
  final double width;

  /// Topo da caixa de margem (muda só num corte de página: [FloatContext.
  /// resume]).
  double top;

  /// Fundo da caixa de margem.
  double bottom;

  /// `true` para `float: right` (já resolvido pela direção).
  final bool right;

  bool _retired = false;
  bool _goneLines = false;
  bool _gonePlace = false;

  /// Borda direita da caixa de margem.
  double get rightEdge => left + width;

  @override
  String toString() =>
      'PlacedFloat(${right ? 'right' : 'left'}, $left, $top, $width × '
      '${bottom - top})';
}

/// Faixa encontrada por [FloatContext.fit]: a altura [y] e o espaço livre
/// [slot] (coordenadas do contêiner).
typedef FloatFit = ({double y, LineSlot slot});

/// Os floats de um contexto de formatação de bloco.
final class FloatContext {
  /// Contexto vazio.
  FloatContext();

  final _View _lines = _View(forLines: true);
  final _View _place = _View(forLines: false);
  double _lastTop = double.negativeInfinity;
  int _count = 0;

  /// Nenhum float vivo para as linhas (as consultas devolvem a faixa
  /// inteira).
  bool get isEmpty => _lines.live == 0;

  /// Quantos floats já foram postos.
  int get count => _count;

  /// Põe o float [box] (caixa de margem [width] × [height]) com topo em
  /// [atY] ou abaixo, no contêiner `[containerLeft, containerLeft +
  /// containerWidth)`. [right] resolve o lado (padrão: [FloatBox.right]).
  PlacedFloat place(
    FloatBox box,
    double width,
    double height,
    double atY, {
    double containerLeft = 0,
    required double containerWidth,
    bool? right,
  }) {
    final side = right ?? box.right;
    final (y, x) = locate(
      width,
      height,
      atY,
      containerLeft: containerLeft,
      containerWidth: containerWidth,
      right: side,
    );
    final f = PlacedFloat._(x, _finite(width), y, y + _finite(height), side);
    _count++;
    _lastTop = y;
    _lines.add(f);
    _place
      ..add(f)
      ..raise(y);
    return f;
  }

  /// Onde [place] poria um float com esses dados, sem pô-lo: (topo,
  /// esquerda).
  (double, double) locate(
    double width,
    double height,
    double atY, {
    double containerLeft = 0,
    required double containerWidth,
    required bool right,
  }) {
    final w = _finite(width);
    var y = _finiteY(atY);
    if (y < _lastTop) y = _lastTop;
    final cl = containerLeft.isFinite ? containerLeft : 0.0;
    final cw = _finite(containerWidth);
    final r = _search(_place, y, w, _finite(height), cl, cw);
    final double x;
    if (r.overlap == 0) {
      x = right ? math.max(cl, cl + cw - w) : cl;
    } else {
      x = right ? math.max(r.left, r.right - w) : r.left;
    }
    return (r.y, x);
  }

  /// Primeira altura ≥ [atY] em que uma caixa de [width] × [height] cabe
  /// entre os floats (só as caixas que não se sobrepõem a floats: tabela,
  /// imagem de bloco, `flow-root`, `overflow` ≠ `visible`), e o espaço livre
  /// ali. Sem nenhum float cruzando a faixa, cabe sempre (mesmo mais larga
  /// que o contêiner). [height] infinito: a faixa vai até o fim (todos os
  /// floats vivos que terminam abaixo de [atY] contam).
  FloatFit fit(
    double atY,
    double width,
    double height, {
    double containerLeft = 0,
    required double containerWidth,
  }) {
    final cl = containerLeft.isFinite ? containerLeft : 0.0;
    final cw = _finite(containerWidth);
    final r = _search(
      _lines,
      _finiteY(atY),
      _finite(width),
      height == double.infinity ? double.infinity : _finite(height),
      cl,
      cw,
    );
    return (y: r.y, slot: LineSlot(r.left - cl, math.max(0, r.right - r.left)));
  }

  /// Faixa livre para uma linha com topo em [top] e [height] px, num
  /// contêiner de [containerWidth] px que começa em [containerLeft]; em
  /// coordenadas do contêiner (o `left` do [LineSlot] é relativo a ele).
  LineSlot slotAt(
    double top,
    double height,
    double containerWidth, {
    double containerLeft = 0,
  }) {
    final cw = _finite(containerWidth);
    if (_lines.live == 0) return LineSlot(0, cw);
    final cl = containerLeft.isFinite ? containerLeft : 0.0;
    var left = cl;
    var right = cl + cw;
    final y = _finiteY(top);
    final end = y + _band(height);
    final list = _lines.list;
    for (var i = _lines.start; i < list.length; i++) {
      final f = list[i];
      if (_lines.gone(f)) continue;
      if (_above(f, y, end)) break;
      if (_beforeBand(f, y)) continue;
      if (f.right) {
        if (f.left < right) right = f.left;
      } else {
        if (f.rightEdge > left) left = f.rightEdge;
      }
    }
    if (left == cl && right == cl + cw) return LineSlot(0, cw);
    return LineSlot(left - cl, math.max(0, right - left));
  }

  /// Menor fundo, abaixo de [top], dos floats que cruzam a faixa `[top,
  /// top + height)`; `double.infinity` sem nenhum.
  double bandEnd(double top, double height) {
    final y = _finiteY(top);
    final end = y + _band(height);
    var min = double.infinity;
    final list = _lines.list;
    for (var i = _lines.start; i < list.length; i++) {
      final f = list[i];
      if (_lines.gone(f)) continue;
      if (_above(f, y, end)) break;
      if (!_beforeBand(f, y) && f.bottom < min) min = f.bottom;
    }
    return min;
  }

  /// Altura abaixo dos floats do lado [clear] (`CssKeywords.left`,
  /// `right` ou `both`); `double.negativeInfinity` sem nenhum (ou com outro
  /// valor). Só os floats vivos para as linhas contam: os podados terminam
  /// acima do piso, onde nada mais é posto.
  double clearY(int clear) {
    final left = clear == CssKeywords.left || clear == CssKeywords.both;
    final right = clear == CssKeywords.right || clear == CssKeywords.both;
    var y = double.negativeInfinity;
    if (!left && !right) return y;
    final list = _lines.list;
    for (var i = _lines.start; i < list.length; i++) {
      final f = list[i];
      if (_lines.gone(f)) continue;
      if ((f.right ? right : left) && f.bottom > y) y = f.bottom;
    }
    return y;
  }

  /// Maior fundo dos floats vivos (`double.negativeInfinity` sem nenhum):
  /// um contexto que contém os seus floats cresce até ele.
  double get maxBottom => clearY(CssKeywords.both);

  /// Nada mais será consultado acima de [y]: os floats que terminam até
  /// ali saem da visão das linhas. (Margens negativas que puxem conteúdo
  /// para cima de um piso já liberado não veem esses floats.)
  void release(double y) {
    if (y.isFinite) _lines.raise(y);
  }

  /// Corte de página em [at] (fluxo paginado): [f] já foi pintado inteiro
  /// na página anterior e não existe na seguinte.
  void retire(PlacedFloat f, double at) {
    if (!f._retired) {
      f._retired = true;
      _lines.drop(f);
      _place.drop(f);
    }
    if (_lastTop > at) _lastTop = at;
  }

  /// Corte de página em [at]: [f] continua na página seguinte, ocupando
  /// `[at, bottom)` a partir dali.
  void resume(PlacedFloat f, double at, double bottom) {
    f
      ..top = at
      ..bottom = math.max(at, bottom);
    if (_lastTop > at) _lastTop = at;
  }

  /// Busca a primeira altura ≥ [y0] em que [w] cabe entre os floats de
  /// [view] que cruzam a faixa de [h] px.
  static ({double y, double left, double right, int overlap}) _search(
    _View view,
    double y0,
    double w,
    double h,
    double cl,
    double cw,
  ) {
    var y = y0;
    final band = _band(h);
    final list = view.list;
    // Cada volta desce para o fundo de um float que cruzava a faixa: no
    // máximo uma volta por float vivo.
    for (var guard = 0; guard <= view.list.length; guard++) {
      var left = cl;
      var right = cl + cw;
      var minBottom = double.infinity;
      var overlap = 0;
      final end = y + band;
      for (var i = view.start; i < list.length; i++) {
        final f = list[i];
        if (view.gone(f)) continue;
        if (_above(f, y, end)) break;
        if (_beforeBand(f, y)) continue;
        overlap++;
        if (f.bottom < minBottom) minBottom = f.bottom;
        if (f.right) {
          if (f.left < right) right = f.left;
        } else {
          if (f.rightEdge > left) left = f.rightEdge;
        }
      }
      if (overlap == 0 || right - left >= w - _epsilon) {
        return (y: y, left: left, right: right, overlap: overlap);
      }
      y = minBottom;
    }
    return (y: y, left: cl, right: cl + cw, overlap: 0);
  }
}

// ------------------------------------------------------------------ interno

const double _epsilon = 1e-6;

/// [f] começa no fim da faixa `[y, end)` ou abaixo dele (a lista está em
/// ordem de topo: nenhum seguinte cruza a faixa). Com a folga comum do
/// layout ([kLayoutEpsilon]): um topo a menos dela do fim é o fim — a
/// soma de ponto flutuante que dá o topo de uma linha muda com o tamanho
/// do pedaço (1194.3999999999999 ou 1194.4), e a quebra não pode mudar
/// com ele (F-17). Uma faixa mais estreita que a folga (linha de altura
/// ~0) ainda esbarra no float que começa no topo dela.
bool _above(PlacedFloat f, double y, double end) =>
    f.top >= math.max(end - kLayoutEpsilon, y + kLayoutEpsilon);

/// [f] termina no topo [y] da faixa ou acima dele, com a mesma folga.
bool _beforeBand(PlacedFloat f, double y) => f.bottom <= y + kLayoutEpsilon;

/// Altura mínima de uma faixa de consulta (uma faixa de altura 0 ainda
/// esbarra nos floats que cruzam o seu topo).
double _band(double h) =>
    h == double.infinity || (h.isFinite && h > _epsilon) ? h : _epsilon;

double _finite(double v) => v.isFinite && v > 0 ? v : 0;

double _finiteY(double v) => v.isFinite ? v : 0;

/// Uma visão dos floats, em ordem de topo, podada por um piso que só sobe.
final class _View {
  _View({required this.forLines});

  final bool forLines;
  final List<PlacedFloat> list = [];

  /// Entradas antes de [start] já saíram.
  int start = 0;
  final List<_HeapItem> _heap = [];
  double _floor = double.negativeInfinity;
  int _gone = 0;

  int get live => list.length - start - _gone;

  bool gone(PlacedFloat f) => forLines ? f._goneLines : f._gonePlace;

  void add(PlacedFloat f) {
    list.add(f);
    _push(_HeapItem(f.bottom, f));
  }

  void raise(double y) {
    if (y <= _floor) return;
    _floor = y;
    // O fundo de um float só diminui ([FloatContext.resume]): a chave
    // guardada é ≥ o fundo, então sair pela chave é seguro.
    while (_heap.isNotEmpty && _heap.first.key <= _floor) {
      drop(_pop().f);
    }
  }

  void drop(PlacedFloat f) {
    if (gone(f)) return;
    if (forLines) {
      f._goneLines = true;
    } else {
      f._gonePlace = true;
    }
    _gone++;
    while (start < list.length && gone(list[start])) {
      start++;
      _gone--;
    }
    if (_gone > 32 && 2 * _gone > list.length - start) _compact();
  }

  void _compact() {
    var w = 0;
    for (var i = start; i < list.length; i++) {
      final f = list[i];
      if (!gone(f)) list[w++] = f;
    }
    list.length = w;
    start = 0;
    _gone = 0;
  }

  void _push(_HeapItem item) {
    _heap.add(item);
    var i = _heap.length - 1;
    while (i > 0) {
      final parent = (i - 1) >> 1;
      if (_heap[parent].key <= item.key) break;
      _heap[i] = _heap[parent];
      i = parent;
    }
    _heap[i] = item;
  }

  _HeapItem _pop() {
    final top = _heap.first;
    final last = _heap.removeLast();
    if (_heap.isNotEmpty) {
      var i = 0;
      final n = _heap.length;
      while (true) {
        final l = 2 * i + 1;
        if (l >= n) break;
        final r = l + 1;
        final c = r < n && _heap[r].key < _heap[l].key ? r : l;
        if (_heap[c].key >= last.key) break;
        _heap[i] = _heap[c];
        i = c;
      }
      _heap[i] = last;
    }
    return top;
  }
}

final class _HeapItem {
  _HeapItem(this.key, this.f);

  final double key;
  final PlacedFloat f;
}
