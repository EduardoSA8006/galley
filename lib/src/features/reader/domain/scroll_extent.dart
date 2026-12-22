/// A extensão da rolagem contínua (SP6 §8.5, §8.14.6; Task 19): a altura
/// de cada capítulo — estimada até ele ser paginado, exata depois — e a
/// correção de deslocamento que mantém o conteúdo visível parado quando um
/// capítulo **acima** da tela muda de tamanho.
library;

import 'dart:typed_data';

/// Alturas dos capítulos na rolagem contínua, em px.
///
/// Cada capítulo começa com uma viewport de altura; [setEstimate] troca a
/// estimativa (enquanto o capítulo não é exato) e [setExact] fixa a altura
/// paginada (a faixa inteira do capítulo, com margens e o espaço entre
/// capítulos). Os capítulos ficam empilhados na ordem do spine: o
/// capítulo `c` começa em [offsetOf]`(c)`.
///
/// **Âncora:** o capítulo do topo visível ([anchor], ou o de
/// [takeCorrectionAt]). Toda mudança de altura de um capítulo antes dela
/// desloca o conteúdo visível; a soma dessas mudanças sai em
/// [takeCorrection], para a vista corrigir o
/// deslocamento de rolagem (`SliverGeometry.scrollOffsetCorrection`) sem
/// pulo visível. Mudanças depois dela não mexem no que está na tela; as da
/// própria âncora, só quando ela encolhe para antes do topo visível: a
/// leitura fica no capítulo, na mesma proporção dele
/// ([takeCorrectionAt]), em vez de cair no seguinte.
///
/// Valores não finitos ou negativos não entram: uma altura inválida vira 0
/// (exata) ou é ignorada (estimativa).
final class ScrollExtentModel {
  /// Modelo de [chapterCount] capítulos, cada um começando com
  /// [viewportHeight] de altura.
  ScrollExtentModel({required int chapterCount, required double viewportHeight})
    : _extents = Float64List(chapterCount < 0 ? 0 : chapterCount),
      _exact = List.filled(chapterCount < 0 ? 0 : chapterCount, false),
      _starts = Float64List((chapterCount < 0 ? 0 : chapterCount) + 1) {
    final initial = _valid(viewportHeight) ? viewportHeight : 0.0;
    _extents.fillRange(0, _extents.length, initial);
  }

  final Float64List _extents;
  final List<bool> _exact;

  /// `_starts[c]` = início do capítulo `c`; `_starts[n]` = total.
  final Float64List _starts;
  bool _dirty = true;

  /// Mudanças de altura ainda não tomadas, por capítulo.
  final Map<int, double> _pending = {};

  /// Número de capítulos.
  int get chapterCount => _extents.length;

  /// O capítulo do topo visível: as mudanças dos capítulos antes dele vão
  /// para [takeCorrection].
  int anchor = 0;

  /// A altura do capítulo [spine] é a paginada.
  bool isExact(int spine) => _in(spine) && _exact[spine];

  /// A altura atual (estimada ou exata) do capítulo [spine].
  double extentOf(int spine) => _in(spine) ? _extents[spine] : 0;

  /// Estimativa da altura do capítulo [spine] (ignorada se ele já é exato
  /// ou se [extent] é inválida). Devolve se a altura mudou.
  bool setEstimate(int spine, double extent) {
    if (!_in(spine) || _exact[spine] || !_valid(extent)) return false;
    return _set(spine, extent);
  }

  /// Altura exata (paginada) do capítulo [spine]. Devolve se a altura
  /// mudou.
  bool setExact(int spine, double extent) {
    if (!_in(spine)) return false;
    _exact[spine] = true;
    return _set(spine, _valid(extent) ? extent : 0.0);
  }

  /// Onde o capítulo [spine] começa (preso ao intervalo dos capítulos;
  /// além do último, o total).
  double offsetOf(int spine) {
    _refresh();
    if (spine <= 0) return 0;
    if (spine >= chapterCount) return _starts[chapterCount];
    return _starts[spine];
  }

  /// A altura de todos os capítulos.
  double get totalExtent {
    _refresh();
    return _starts[chapterCount];
  }

  /// O capítulo em [offset] e a altura dentro dele. Capítulos de altura 0
  /// nunca são devolvidos (salvo num livro só deles); antes do início, o
  /// começo do primeiro; depois do fim, o fim do último com altura.
  ({int spine, double y}) locate(double offset) {
    _refresh();
    final n = chapterCount;
    if (n == 0) return (spine: 0, y: 0.0);
    final total = _starts[n];
    if (offset.isNaN || offset <= 0) {
      return (spine: _firstNonEmpty(0) ?? 0, y: 0.0);
    }
    if (offset >= total) {
      final last = _lastNonEmpty(n - 1) ?? n - 1;
      return (spine: last, y: _extents[last]);
    }
    // Último capítulo com início <= offset (busca binária).
    var lo = 0;
    var hi = n - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_starts[mid] <= offset) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    // Capítulos vazios no mesmo início: o primeiro com altura.
    var c = lo;
    while (c < n && _extents[c] <= 0) {
      c++;
    }
    if (c >= n) c = _lastNonEmpty(n - 1) ?? n - 1;
    return (spine: c, y: offset - _starts[c]);
  }

  /// A soma das mudanças de altura dos capítulos antes da [anchor] desde a
  /// última chamada (positiva: o conteúdo visível desceu e o deslocamento
  /// de rolagem deve crescer tanto quanto ela). As mudanças da âncora e
  /// das seguintes são descartadas (não mexem no que está na tela).
  double takeCorrection() {
    var c = 0.0;
    for (final MapEntry(:key, :value) in _pending.entries) {
      if (key < anchor) c += value;
    }
    _pending.clear();
    return c;
  }

  /// Como [takeCorrection], com a âncora tirada de [scrollOffset] — o
  /// deslocamento que ainda se refere às alturas **de antes** das mudanças
  /// pendentes (o do quadro em curso, que pode ter rolado desde o último
  /// layout). A [anchor] passa a ser esse capítulo.
  ///
  /// Se a altura nova dela não chega mais ao topo, a correção também o põe
  /// na mesma proporção do capítulo (a 90% da estimativa, a 90% da altura
  /// real). O topo que ainda cabe não se move, nem o de um capítulo que
  /// ficou sem altura.
  double takeCorrectionAt(double scrollOffset) {
    var inside = 0.0;
    if (_pending.isNotEmpty && scrollOffset.isFinite) {
      // A geometria antiga: cada altura sem a mudança pendente dela.
      var start = 0.0;
      var found = -1;
      var last = -1;
      for (var c = 0; c < chapterCount; c++) {
        final old = _extents[c] - (_pending[c] ?? 0);
        if (old > 0) {
          last = c;
          if (scrollOffset < start + old) {
            found = c;
            break;
          }
        }
        start += old;
      }
      if (found >= 0) {
        anchor = found;
        final height = _extents[found];
        final old = height - (_pending[found] ?? 0);
        final y = scrollOffset - start;
        if (height > 0 && height < old && y >= height) {
          inside = y * height / old - y;
        }
      } else if (last >= 0) {
        anchor = last;
      }
    }
    return takeCorrection() + inside;
  }

  bool _set(int spine, double extent) {
    final old = _extents[spine];
    if (old == extent) return false;
    _extents[spine] = extent;
    _dirty = true;
    _pending[spine] = (_pending[spine] ?? 0) + extent - old;
    return true;
  }

  void _refresh() {
    if (!_dirty) return;
    _dirty = false;
    var sum = 0.0;
    for (var c = 0; c < chapterCount; c++) {
      _starts[c] = sum;
      sum += _extents[c];
    }
    _starts[chapterCount] = sum;
  }

  int? _firstNonEmpty(int from) {
    for (var c = from; c < chapterCount; c++) {
      if (_extents[c] > 0) return c;
    }
    return null;
  }

  int? _lastNonEmpty(int from) {
    for (var c = from; c >= 0; c--) {
      if (_extents[c] > 0) return c;
    }
    return null;
  }

  bool _in(int spine) => spine >= 0 && spine < chapterCount;

  static bool _valid(double v) => v.isFinite && v >= 0;
}
