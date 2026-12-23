/// Medidor de texto falso e determinístico, em Dart puro: base dos testes e
/// do gate de instruções do layout.
///
/// Convenções:
/// - cada unidade UTF-16 avança `0,5 × fontSize + letterSpacing` (o espaço
///   U+0020 soma ainda `wordSpacing`); U+00AD, `\n` e as marcas de direção
///   U+200E/U+200F avançam 0; U+FFFC
///   avança a largura do seu placeholder; sozinhos num trecho, U+2060 e
///   U+2061 (o espaço de um elemento em linha, [kInlineSpace]) avançam só o
///   `letterSpacing`;
/// - `line-height: normal` = `1,2 × fontSize`; `ascent = 0,8·fs + (lh − fs)/2`
///   e `descent = lh − ascent`; numa linha, vale o maior ascent e o maior
///   descent dos caracteres dela, e cada placeholder exige
///   `ascent ≥ baselineOffset` e `descent ≥ height − baselineOffset`;
/// - quebra gulosa nas oportunidades: depois de espaço (os espaços finais
///   ficam na linha e não contam na largura), depois de U+00AD (sem hífen
///   nem largura reservada, como o Flutter), dos dois lados de U+FFFC e
///   junto de ideogramas/kana (U+3040–U+30FF, U+4E00–U+9FFF) ou depois de
///   `、。」）！？` — nunca antes de `、。」）！？`; sem oportunidade na linha,
///   quebra por caractere; `\n` força a quebra e fica no fim da linha;
///   U+2060 não abre quebra de nenhum lado, nem depois de espaço;
/// - alinhamento só desloca `left`; `justify` vale como `start` e a
///   largura das linhas é a natural (contrato de [TextMeasurer]); `rtl` só
///   espelha `start`/`end`; diferente do real, `boxesFor` e `offsetAt` de
///   um `justify` também ficam sem o esticamento da pintura;
/// - sem reordenação bidi, salvo no modo `bidi` ([FakeTextMeasurer.bidi]):
///   nele, cada faixa máxima de U+0590–U+08FF (hebraico, árabe...) de uma
///   linha é disposta da direita para a esquerda dentro do espaço que
///   ocuparia; as quebras, larguras e `left` das linhas não mudam;
/// - as métricas devolvidas são quantizadas a 1e-6 px, para que somas de
///   decimais (3 × 19,2) deem o valor decimal esperado (57,6);
/// - `offsetAt` acha a linha pelo `y` (acima da primeira vale a primeira,
///   abaixo da última, a última) e, nela, a fronteira de caractere mais
///   próxima do `x` (o `\n` final fica de fora); `boxesFor` dá uma caixa
///   por linha, da altura da linha, com os avanços da grade. No modo
///   `bidi`, os dois seguem a ordem visual: `offsetAt` dá a borda lógica do
///   caractere sob o `x` do lado mais próximo (o centro vale o fim lógico,
///   como no texto da esquerda para a direita) e `boxesFor` dá, por linha,
///   uma caixa por faixa de direção, da esquerda para a direita;
/// - `wordBoundaryAt` dá a maior faixa de letras e dígitos (`\p{L}\p{N}`,
///   com `'` entre letras) que contém o deslocamento, ou o próprio
///   caractere fora de palavra.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

/// Relógio manual: só anda com [advance].
final class FakeClock implements LayoutClock {
  int _micros = 0;

  @override
  int get elapsedMicros => _micros;

  /// Avança [micros] microssegundos.
  void advance(int micros) {
    _micros += micros;
  }
}

/// [TextMeasurer] determinístico com as convenções desta biblioteca.
final class FakeTextMeasurer implements TextMeasurer {
  /// Medidor que, a cada [layout], avança [clock] (se dado) em
  /// `microsPerChar × text.length` microssegundos; [bidi] liga a disposição
  /// da direita para a esquerda das faixas U+0590–U+08FF.
  FakeTextMeasurer({this.clock, this.microsPerChar = 0, this.bidi = false});

  /// Dispõe cada faixa máxima de U+0590–U+08FF de uma linha da direita
  /// para a esquerda (`offsetAt` e `boxesFor` seguem a ordem visual).
  final bool bidi;

  /// Relógio avançado a cada [layout] (opcional).
  final FakeClock? clock;

  /// Custo simulado por unidade UTF-16, em microssegundos.
  final double microsPerChar;
  int _layoutCalls = 0;

  /// Quantas vezes [layout] foi chamado.
  int get layoutCalls => _layoutCalls;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    _layoutCalls++;
    clock?.advance((microsPerChar * spec.text.length).round());
    return _FakeLayout(spec, width, bidi: bidi).run();
  }

  /// Quantas das chamadas contadas em [layoutCalls] foram [relayout].
  int get relayoutCalls => _relayoutCalls;
  int _relayoutCalls = 0;

  /// Recalcula do zero (conta em [layoutCalls] e em [relayoutCalls]); com
  /// asserts ligados, [previous] fica inválido e qualquer uso dele depois
  /// dispara um `AssertionError`.
  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) {
    if (previous is! _FakeParagraph) {
      throw ArgumentError.value(
        previous,
        'previous',
        'não foi medido por um FakeTextMeasurer',
      );
    }
    previous._checkValid();
    final spec = previous.spec;
    assert(() {
      previous._valid = false;
      return true;
    }());
    _relayoutCalls++;
    return layout(spec, width);
  }
}

const int _space = 0x20;
const int _newline = 0x0A;
const int _softHyphen = 0xAD;
const int _leftToRightMark = 0x200E;
const int _rightToLeftMark = 0x200F;
const int _objectReplacement = 0xFFFC;
const double _epsilon = 1e-6;

double _q(double v) => v.isFinite ? (v * 1e6).roundToDouble() / 1e6 : v;

/// `、。」）！？`: nunca começam linha.
bool _noBreakBefore(int c) =>
    c == 0x3001 ||
    c == 0x3002 ||
    c == 0x300D ||
    c == 0xFF09 ||
    c == 0xFF01 ||
    c == 0xFF1F;

bool _isCjk(int c) =>
    (c >= 0x3040 && c <= 0x30FF) || (c >= 0x4E00 && c <= 0x9FFF);

double _lineHeightOf(TextStyleSpec s) => (s.lineHeight ?? 1.2) * s.fontSize;

double _ascentOf(TextStyleSpec s) =>
    0.8 * s.fontSize + (_lineHeightOf(s) - s.fontSize) / 2;

final class _FakeLayout {
  _FakeLayout(this.spec, this.width, {required this.bidi})
    : text = spec.text,
      n = spec.text.length,
      styleAt = List.filled(spec.text.length, spec.baseStyle),
      advance = Float64List(spec.text.length),
      placeholderAt = Int32List(spec.text.length);

  final ParagraphSpec spec;
  final double width;
  final bool bidi;
  final String text;
  final int n;
  final List<TextStyleSpec> styleAt;
  final Float64List advance;

  /// Índice do placeholder de cada U+FFFC (`-1` nos demais caracteres e nos
  /// U+FFFC sem placeholder, que valem caixa vazia).
  final Int32List placeholderAt;

  MeasuredParagraph run() {
    _resolveCharacters();
    final lines = <LineInfo>[];
    final boxes = List<LayoutRect>.filled(
      spec.placeholders.length,
      const LayoutRect(0, 0, 0, 0),
    );
    var top = 0.0;
    var lineStart = 0;
    var x = 0.0;
    var lastBreak = -1;
    var i = 0;
    while (i < n) {
      final c = text.codeUnitAt(i);
      if (c == _newline) {
        top = _emit(lines, boxes, lineStart, i + 1, top, hard: true);
        lineStart = i + 1;
        x = 0;
        lastBreak = -1;
        i++;
        continue;
      }
      final adv = advance[i];
      if (c != _space && i > lineStart && x + adv > width + _epsilon) {
        final brk = lastBreak > lineStart ? lastBreak : i;
        top = _emit(lines, boxes, lineStart, brk, top, hard: false);
        lineStart = brk;
        x = 0;
        lastBreak = -1;
        i = brk;
        continue;
      }
      x += adv;
      i++;
      if (i < n && _canBreakBefore(i)) lastBreak = i;
    }
    top = _emit(lines, boxes, lineStart, n, top, hard: false);
    return _FakeParagraph(
      spec,
      width,
      _q(top),
      lines,
      boxes,
      _minIntrinsic(),
      _maxIntrinsic(),
      advance,
      bidi,
    );
  }

  void _resolveCharacters() {
    var spaced = false;
    for (final run in spec.runs) {
      final end = math.min(run.end, n);
      if (end - run.start == 1) spaced = true;
      for (var k = math.max(run.start, 0); k < end; k++) {
        styleAt[k] = run.style;
      }
    }
    var nextPlaceholder = 0;
    for (var k = 0; k < n; k++) {
      final c = text.codeUnitAt(k);
      placeholderAt[k] = -1;
      if (c == _softHyphen ||
          c == _newline ||
          c == _leftToRightMark ||
          c == _rightToLeftMark) {
        advance[k] = 0;
      } else if (c == _objectReplacement) {
        if (nextPlaceholder < spec.placeholders.length) {
          placeholderAt[k] = nextPlaceholder;
          advance[k] = spec.placeholders[nextPlaceholder].width;
          nextPlaceholder++;
        } else {
          advance[k] = 0;
        }
      } else {
        final s = styleAt[k];
        advance[k] =
            0.5 * s.fontSize +
            s.letterSpacing +
            (c == _space ? s.wordSpacing : 0);
      }
    }
    if (spaced) _resolveInlineSpaces();
  }

  /// O espaço de um elemento em linha (sempre sozinho num trecho) não tem
  /// glifo: avança só o `letterSpacing`.
  void _resolveInlineSpaces() {
    for (final run in spec.runs) {
      final k = run.start;
      if (run.end - k != 1 || k >= n) continue;
      final c = text.codeUnitAt(k);
      if (c == kInlineSpace || c == kInlineSpaceStart) {
        advance[k] = run.style.letterSpacing;
      }
    }
  }

  /// Há oportunidade de quebra entre `p − 1` e `p` (`0 < p < n`)?
  bool _canBreakBefore(int p) {
    final prev = text.codeUnitAt(p - 1);
    final next = text.codeUnitAt(p);
    if (next == _space || next == _newline || prev == _newline) return false;
    if (prev == _space || prev == _softHyphen) return next != kInlineSpace;
    if (_noBreakBefore(next)) return false;
    if (prev == _objectReplacement || next == _objectReplacement) return true;
    return (_isCjk(prev) || _isCjk(next) || _noBreakBefore(prev)) &&
        prev != kInlineSpace &&
        next != kInlineSpace;
  }

  /// Largura visível de `[start, end)`: sem espaços nem `\n` finais.
  double _visibleWidth(int start, int end) {
    var contentEnd = end;
    while (contentEnd > start) {
      final c = text.codeUnitAt(contentEnd - 1);
      if (c != _space && c != _newline) break;
      contentEnd--;
    }
    var w = 0.0;
    for (var k = start; k < contentEnd; k++) {
      w += advance[k];
    }
    return w;
  }

  /// Acrescenta a linha `[start, end)` com topo [top]; devolve o topo da
  /// seguinte.
  double _emit(
    List<LineInfo> lines,
    List<LayoutRect> boxes,
    int start,
    int end,
    double top, {
    required bool hard,
  }) {
    var ascent = 0.0;
    var descent = 0.0;
    if (start == end) {
      final s = start < n ? styleAt[start] : spec.baseStyle;
      ascent = _ascentOf(s);
      descent = _lineHeightOf(s) - ascent;
    }
    for (var k = start; k < end; k++) {
      final s = styleAt[k];
      final a = _ascentOf(s);
      ascent = math.max(ascent, a);
      descent = math.max(descent, _lineHeightOf(s) - a);
      final ph = placeholderAt[k];
      if (ph >= 0) {
        final p = spec.placeholders[ph];
        ascent = math.max(ascent, p.baselineOffset);
        descent = math.max(descent, p.height - p.baselineOffset);
      }
    }
    final lineWidth = _visibleWidth(start, end);
    final left = _alignOffset(lineWidth);
    var x = left;
    for (var k = start; k < end; k++) {
      final ph = placeholderAt[k];
      if (ph >= 0) {
        final p = spec.placeholders[ph];
        boxes[ph] = LayoutRect(
          _q(x),
          _q(top + ascent - p.baselineOffset),
          p.width,
          p.height,
        );
      }
      x += advance[k];
    }
    final height = _q(ascent + descent);
    lines.add(
      LineInfo(
        start: start,
        end: end,
        top: _q(top),
        height: height,
        baseline: _q(top + ascent),
        left: _q(left),
        width: _q(lineWidth),
        hardBreak: hard,
      ),
    );
    return _q(top + height);
  }

  double _alignOffset(double lineWidth) {
    var free = width - lineWidth;
    if (!free.isFinite || free < 0) free = 0;
    final ltr = spec.direction == TextDirectionSpec.ltr;
    return switch (spec.align) {
      TextAlignSpec.left => 0,
      TextAlignSpec.right => free,
      TextAlignSpec.center => free / 2,
      TextAlignSpec.justify || TextAlignSpec.start => ltr ? 0 : free,
      TextAlignSpec.end => ltr ? free : 0,
    };
  }

  /// Maior trecho entre oportunidades de quebra (ou quebras forçadas).
  double _minIntrinsic() {
    var best = 0.0;
    var segStart = 0;
    for (var p = 1; p <= n; p++) {
      final atEnd = p == n;
      if (atEnd || text.codeUnitAt(p - 1) == _newline || _canBreakBefore(p)) {
        best = math.max(best, _visibleWidth(segStart, p));
        segStart = p;
      }
    }
    return _q(best);
  }

  /// Maior linha entre quebras forçadas.
  double _maxIntrinsic() {
    var best = 0.0;
    var segStart = 0;
    for (var p = 1; p <= n; p++) {
      if (p == n || text.codeUnitAt(p - 1) == _newline) {
        best = math.max(best, _visibleWidth(segStart, p));
        segStart = p;
      }
    }
    return _q(best);
  }
}

/// Texto do parágrafo [p] medido pelo [FakeTextMeasurer] (o
/// `ParagraphSpec.text`, com U+FFFC nos placeholders), ou `null` se [p] veio
/// de outro medidor. Usado pelo verificador de conservação
/// (`conservation.dart`) para achar o texto gerado nas linhas pintadas.
String? fakeParagraphText(MeasuredParagraph p) =>
    p is _FakeParagraph ? p.spec.text : null;

final class _FakeParagraph implements MeasuredParagraph {
  _FakeParagraph(
    this.spec,
    this._width,
    this._height,
    this._lines,
    this._placeholderBoxes,
    this._minIntrinsicWidth,
    this._maxIntrinsicWidth,
    this._advance,
    this._bidi,
  );

  @override
  final ParagraphSpec spec;

  /// Avanço de cada unidade UTF-16 (a grade de [offsetAt] e [boxesFor]).
  final Float64List _advance;

  /// Modo bidi ([FakeTextMeasurer.bidi]).
  final bool _bidi;
  final double _width;
  final double _height;
  final List<LineInfo> _lines;
  final List<LayoutRect> _placeholderBoxes;
  final double _minIntrinsicWidth;
  final double _maxIntrinsicWidth;

  /// Falso depois de um [FakeTextMeasurer.relayout] (só com asserts).
  bool _valid = true;

  void _checkValid() {
    assert(_valid, 'MeasuredParagraph usado depois de relayout');
  }

  @override
  double get width {
    _checkValid();
    return _width;
  }

  @override
  double get height {
    _checkValid();
    return _height;
  }

  @override
  List<LayoutRect> get placeholderBoxes {
    _checkValid();
    return _placeholderBoxes;
  }

  /// As de [placeholderBoxes]: o falso não estica o `justify`.
  @override
  List<LayoutRect> get paintedPlaceholderBoxes => placeholderBoxes;

  @override
  double get minIntrinsicWidth {
    _checkValid();
    return _minIntrinsicWidth;
  }

  @override
  double get maxIntrinsicWidth {
    _checkValid();
    return _maxIntrinsicWidth;
  }

  @override
  int get lineCount {
    _checkValid();
    return _lines.length;
  }

  @override
  LineInfo lineAt(int index) {
    _checkValid();
    return _lines[index];
  }

  @override
  int lineNumberAt(int offset) {
    _checkValid();
    var lo = 0;
    var hi = _lines.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_lines[mid].start <= offset) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// A linha que contém o [y] (acima da primeira, a primeira; abaixo da
  /// última, a última).
  int _lineAtY(double y) {
    var lo = 0;
    var hi = _lines.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      final l = _lines[mid];
      if (y < l.top + l.height) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    return lo;
  }

  @override
  int offsetAt(double x, double y) {
    _checkValid();
    final line = _lines[_lineAtY(y)];
    var end = line.end;
    if (line.hardBreak && end > line.start) end--;
    final lefts = _visualLefts(line);
    if (lefts != null) return _visualOffsetAt(line, end, lefts, x);
    var at = line.left;
    for (var k = line.start; k < end; k++) {
      final adv = _advance[k];
      if (x < at + adv / 2) return k;
      at += adv;
    }
    return end;
  }

  @override
  List<LayoutRect> boxesFor(int start, int end) {
    _checkValid();
    final out = <LayoutRect>[];
    for (final line in _lines) {
      final s = math.max(start, line.start);
      final e = math.min(end, line.end);
      if (s >= e) continue;
      final lefts = _visualLefts(line);
      if (lefts != null) {
        _visualBoxes(out, line, s, e, lefts);
        continue;
      }
      var x = line.left;
      for (var k = line.start; k < s; k++) {
        x += _advance[k];
      }
      var w = 0.0;
      for (var k = s; k < e; k++) {
        w += _advance[k];
      }
      out.add(LayoutRect(_q(x), line.top, _q(w), line.height));
    }
    return out;
  }

  @override
  ({int start, int end}) wordBoundaryAt(int offset) {
    _checkValid();
    final text = spec.text;
    if (offset < 0 || offset >= text.length) {
      final at = offset.clamp(0, text.length);
      return (start: at, end: at);
    }
    for (final w in _word.allMatches(text)) {
      if (w.start > offset) break;
      if (offset < w.end) return (start: w.start, end: w.end);
    }
    return (start: offset, end: offset + 1);
  }

  /// Borda esquerda de cada caractere da [line] (índice `k − line.start`)
  /// no modo bidi, ou `null` se a linha não tem faixa da direita para a
  /// esquerda (a grade comum vale).
  Float64List? _visualLefts(LineInfo line) {
    if (!_bidi) return null;
    final text = spec.text;
    var any = false;
    for (var k = line.start; k < line.end; k++) {
      if (_isRtl(text.codeUnitAt(k))) {
        any = true;
        break;
      }
    }
    if (!any) return null;
    final lefts = Float64List(line.end - line.start);
    var x = line.left;
    var k = line.start;
    while (k < line.end) {
      if (!_isRtl(text.codeUnitAt(k))) {
        lefts[k - line.start] = x;
        x += _advance[k];
        k++;
        continue;
      }
      var runEnd = k;
      var w = 0.0;
      while (runEnd < line.end && _isRtl(text.codeUnitAt(runEnd))) {
        w += _advance[runEnd];
        runEnd++;
      }
      // Da direita para a esquerda: o 1º caractere lógico na ponta direita.
      var right = x + w;
      for (var j = k; j < runEnd; j++) {
        right -= _advance[j];
        lefts[j - line.start] = right;
      }
      x += w;
      k = runEnd;
    }
    return lefts;
  }

  /// [offsetAt] numa linha com faixa da direita para a esquerda: a borda
  /// lógica do caractere sob [x] do lado mais próximo (o centro vale o fim
  /// lógico); fora da linha, a borda lógica da ponta visual.
  int _visualOffsetAt(LineInfo line, int end, Float64List lefts, double x) {
    final text = spec.text;
    var leftmost = -1;
    var rightmost = -1;
    for (var k = line.start; k < end; k++) {
      final adv = _advance[k];
      if (adv <= 0) continue;
      final left = lefts[k - line.start];
      final rtl = _isRtl(text.codeUnitAt(k));
      if (x >= left && x < left + adv) {
        final middle = left + adv / 2;
        if (rtl) return x > middle ? k : k + 1;
        return x < middle ? k : k + 1;
      }
      if (leftmost < 0 || left < lefts[leftmost - line.start]) leftmost = k;
      if (rightmost < 0 || left > lefts[rightmost - line.start]) {
        rightmost = k;
      }
    }
    if (leftmost < 0) return line.start;
    if (x < lefts[leftmost - line.start]) {
      return _isRtl(text.codeUnitAt(leftmost)) ? leftmost + 1 : leftmost;
    }
    return _isRtl(text.codeUnitAt(rightmost)) ? rightmost : end;
  }

  /// Caixas de `[s, e)` (dentro da [line]) no modo bidi: uma por faixa de
  /// direção, da esquerda para a direita.
  void _visualBoxes(
    List<LayoutRect> out,
    LineInfo line,
    int s,
    int e,
    Float64List lefts,
  ) {
    final text = spec.text;
    final boxes = <LayoutRect>[];
    var k = s;
    while (k < e) {
      final rtl = _isRtl(text.codeUnitAt(k));
      var j = k;
      var w = 0.0;
      while (j < e && _isRtl(text.codeUnitAt(j)) == rtl) {
        w += _advance[j];
        j++;
      }
      final left = lefts[(rtl ? j - 1 : k) - line.start];
      boxes.add(LayoutRect(_q(left), line.top, _q(w), line.height));
      k = j;
    }
    boxes.sort((a, b) => a.left.compareTo(b.left));
    out.addAll(boxes);
  }

  @override
  void dispose() {
    _checkValid();
  }
}

/// Faixa de direita para a esquerda do modo bidi: U+0590–U+08FF.
bool _isRtl(int c) => c >= 0x0590 && c <= 0x08FF;

/// Palavra do medidor falso: letras e dígitos, com `'` entre letras.
final RegExp _word = RegExp(
  r"[\p{L}\p{N}]+(?:(?<=\p{L})'(?=\p{L})[\p{L}\p{N}]+)*",
  unicode: true,
);
