/// Medidor de texto real, sobre o `ui.Paragraph` do Flutter (SkParagraph,
/// HarfBuzz e ICU). Um dos dois únicos arquivos do Galley que importam
/// `dart:ui`; o algoritmo de layout só conhece [TextMeasurer].
///
/// Montagem: um `ui.ParagraphBuilder` por parágrafo, com `pushStyle` por
/// trecho ([TextRunSpec]; fora deles, o estilo base), a família pedida em
/// `fontFamily` e as demais em `fontFamilyFallback` (sempre explícitas: o
/// fallback do sistema não é determinístico), `addPlaceholder` na linha de
/// base em cada U+FFFC (o U+FFFC não vai ao texto: o próprio placeholder
/// ocupa uma unidade, então os offsets são os do [ParagraphSpec]) e o
/// entrelinhamento distribuído por igual
/// (`TextLeadingDistribution.even`).
///
/// Normalizações sobre o que o motor devolve (contrato de [TextMeasurer] e
/// paridade com o medidor falso):
/// - `justify` é medido como `start` ([LineInfo.width] natural); o parágrafo
///   de pintura justificado é montado à parte por quem pinta. A geometria
///   (`boxesFor`, `offsetAt`) usa um parágrafo justificado próprio, montado
///   na primeira consulta e aceito pelo mesmo [sameBreaks] da pintura: as
///   caixas e os toques batem com os glifos esticados;
/// - em largura infinita, o parágrafo é montado alinhado à esquerda (com
///   `start` em `rtl`, `center` ou `right`, o motor não devolve linha
///   nenhuma) e [LineInfo.left] = 0, como no falso;
/// - o início de cada linha sai de busca binária com `getLineNumberAt`
///   (`getLineBoundary` é O(n) por chamada); `getLineNumberAt` devolve
///   `null` no fim do texto, que vale a última linha;
/// - as linhas são contíguas: o topo da linha `i` é o fundo
///   (`baseline + descent`) da anterior, o da primeira é 0 (com um
///   placeholder alto na primeira linha, `baseline − ascent` dá −0,27) e o
///   fundo da última é a altura do parágrafo; a linha de base é a do motor;
/// - `hardBreak` só nas linhas que terminam numa quebra forçada (o motor
///   marca também a última linha);
/// - texto vazio (o motor não devolve linhas) → uma linha vazia com a
///   altura do parágrafo;
/// - `wordSpacing` só no U+0020: o motor soma também em U+0009, U+000D,
///   U+1680, U+2000–U+2006, U+2008–U+200A, U+205F e U+3000 (não em U+00A0,
///   U+2007 e U+202F), que recebem um estilo com `wordSpacing` 0 (cada
///   troca de estilo parte o run do HarfBuzz ali: sem kerning nem ligadura
///   através desses espaços, o que não muda a largura medida).
///
/// Diferenças conhecidas para o falso: em `rtl`, a posição de um
/// placeholder sai espelhada pela reordenação bidi (o falso só desloca
/// `left`), mas a ordem de vários placeholders entre si não se inverte; a
/// primeira caixa alta na primeira linha começa em `baseline − altura`
/// (−0,27 px), não em 0.
///
/// No Flutter ≥ 3.50, um U+00AD numa quebra desenha um hífen fora da
/// largura medida (`Hyphens.manual`); o layout de linhas remonta toda
/// linha que termina em U+00AD com `-` explícito, e quem pinta não desenha
/// essa linha a partir do pedaço base.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/domain/css_value.dart'
    show CssKeywords;
import 'package:meta/meta.dart';

/// [TextMeasurer] sobre `ui.Paragraph`.
final class FlutterTextMeasurer implements TextMeasurer {
  /// Medidor sem estado (as fontes vêm do registro global do motor).
  const FlutterTextMeasurer();

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    final w = _sanitizeWidth(width);
    final align = effectiveAlign(spec, w);
    final paragraph = buildParagraph(spec, align);
    paragraph.layout(ui.ParagraphConstraints(width: w));
    return FlutterMeasuredParagraph._(spec, paragraph, w, align);
  }

  /// Reaproveita o `ui.Paragraph` de [previous] (o shaping fica guardado:
  /// ~12× mais barato que remontar) e invalida [previous]. Só remonta quando
  /// o alinhamento efetivo muda (largura finita ↔ infinita).
  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) {
    if (previous is! FlutterMeasuredParagraph) {
      throw ArgumentError.value(
        previous,
        'previous',
        'não foi medido por um FlutterTextMeasurer',
      );
    }
    if (!previous._valid || previous._disposed) {
      throw StateError('MeasuredParagraph já invalidado ou descartado');
    }
    // T16 M5: [previous] fica inválido antes do layout novo. Se este
    // lançar, [previous] não é mais usável nem libera o `ui.Paragraph`
    // (o `dispose` dele pula quando inválido): aceito, o motor só lança
    // aqui sem memória.
    previous._valid = false;
    previous._disposeGeometry();
    final spec = previous.spec;
    final w = _sanitizeWidth(width);
    final align = effectiveAlign(spec, w);
    var paragraph = previous._paragraph;
    if (align != previous._align) {
      paragraph.dispose();
      paragraph = buildParagraph(spec, align);
    }
    paragraph.layout(ui.ParagraphConstraints(width: w));
    return FlutterMeasuredParagraph._(spec, paragraph, w, align);
  }
}

/// Parágrafo medido pelo [FlutterTextMeasurer].
final class FlutterMeasuredParagraph implements MeasuredParagraph {
  FlutterMeasuredParagraph._(this.spec, this._engine, this._width, this._align);

  /// O parágrafo que foi medido.
  @override
  final ParagraphSpec spec;

  final ui.Paragraph _engine;
  final double _width;
  final ui.TextAlign _align;

  /// Acessos ao `ui.Paragraph` do motor (todas as instâncias; cada consulta
  /// passa por [_paragraph]): o custo determinístico de [lineAt] e dos
  /// outros getters nos testes.
  @visibleForTesting
  static int engineCalls = 0;

  /// O `ui.Paragraph` do motor, contado em [engineCalls].
  ui.Paragraph get _paragraph {
    engineCalls++;
    return _engine;
  }

  /// Falso depois de um [FlutterTextMeasurer.relayout] sobre esta instância.
  bool _valid = true;
  bool _disposed = false;

  List<ui.LineMetrics>? _metrics;
  List<LineInfo?>? _lines;
  Int32List? _starts;
  List<LayoutRect>? _boxes;
  List<LayoutRect>? _paintedBoxes;

  /// O parágrafo justificado da geometria ([offsetAt], [boxesFor]): montado
  /// na primeira consulta de um `justify` em largura finita, como o da
  /// pintura; `null` se não se aplica ou se as quebras dele divergem das
  /// medidas (a pintura cai no `start`, e a geometria também).
  ui.Paragraph? _justified;
  bool _justifiedChecked = false;

  /// Montagens do parágrafo justificado da geometria (todas as
  /// instâncias): o custo que a paginação não deve pagar sem precisar.
  @visibleForTesting
  static int justifiedBuilds = 0;

  /// O `ui.Paragraph` das consultas de geometria: o que a pintura desenha.
  ui.Paragraph get _geometry {
    if (!_justifiedChecked) {
      _justifiedChecked = true;
      if (spec.align == TextAlignSpec.justify && _width.isFinite) {
        justifiedBuilds++;
        final p = buildParagraph(spec, ui.TextAlign.justify);
        try {
          p.layout(ui.ParagraphConstraints(width: _width));
          if (sameBreaks(p, this)) {
            _justified = p;
          } else {
            p.dispose();
          }
        } catch (_) {
          p.dispose();
          rethrow;
        }
      }
    }
    return _justified ?? _paragraph;
  }

  void _disposeGeometry() {
    _justified?.dispose();
    _justified = null;
  }

  /// O `ui.Paragraph` medido, para a pintura (alinhado como o [spec], com
  /// `justify` como `start`).
  ///
  /// Fronteira com a pintura: lança [StateError] depois de [dispose] ou de
  /// um relayout (não só em modo debug), em vez de devolver um
  /// `ui.Paragraph` descartado.
  ui.Paragraph get paragraph {
    if (_disposed || !_valid) {
      throw StateError(
        _disposed
            ? 'MeasuredParagraph usado depois de dispose'
            : 'MeasuredParagraph usado depois de relayout',
      );
    }
    return _paragraph;
  }

  void _checkValid() {
    assert(_valid, 'MeasuredParagraph usado depois de relayout');
    assert(!_disposed, 'MeasuredParagraph usado depois de dispose');
  }

  List<ui.LineMetrics> get _lineMetrics =>
      _metrics ??= _paragraph.computeLineMetrics();

  @override
  double get width {
    _checkValid();
    return _width;
  }

  @override
  double get height {
    _checkValid();
    return _paragraph.height;
  }

  @override
  int get lineCount {
    _checkValid();
    return math.max(1, _lineMetrics.length);
  }

  @override
  LineInfo lineAt(int index) {
    final count = lineCount;
    RangeError.checkValidIndex(index, this, 'index', count);
    final lines = _lines ??= List<LineInfo?>.filled(count, null);
    return lines[index] ??= _computeLine(index);
  }

  @override
  int lineNumberAt(int offset) {
    final count = lineCount;
    if (offset <= 0 || _lineMetrics.isEmpty) return 0;
    if (offset >= spec.text.length) return count - 1;
    final n = _paragraph.getLineNumberAt(offset) ?? count - 1;
    return n.clamp(0, count - 1);
  }

  @override
  List<LayoutRect> get placeholderBoxes {
    _checkValid();
    return _boxes ??= _placeholderBoxesOf(_paragraph);
  }

  @override
  List<LayoutRect> get paintedPlaceholderBoxes {
    _checkValid();
    if (_paintedBoxes case final boxes?) return boxes;
    final g = _geometry;
    return _paintedBoxes = identical(g, _engine)
        ? placeholderBoxes
        : mergePaintedPlaceholderBoxes(
            _rawPlaceholderBoxes(g),
            placeholderBoxes,
          );
  }

  /// As caixas que [p] devolve, na ordem dele (podem ser menos que os
  /// placeholders do [spec]).
  List<LayoutRect> _rawPlaceholderBoxes(ui.Paragraph p) => [
    for (final b in p.getBoxesForPlaceholders())
      LayoutRect(b.left, b.top, b.right - b.left, b.bottom - b.top),
  ];

  /// As caixas dos placeholders de [p], uma por placeholder do [spec].
  List<LayoutRect> _placeholderBoxesOf(ui.Paragraph p) {
    final boxes = _rawPlaceholderBoxes(p);
    return List<LayoutRect>.unmodifiable([
      for (var i = 0; i < spec.placeholders.length; i++)
        if (i < boxes.length) boxes[i] else const LayoutRect(0, 0, 0, 0),
    ]);
  }

  @override
  int offsetAt(double x, double y) {
    _checkValid();
    return _geometry.getPositionForOffset(ui.Offset(x, y)).offset;
  }

  @override
  List<LayoutRect> boxesFor(int start, int end) {
    _checkValid();
    return [
      for (final b in _geometry.getBoxesForRange(start, end))
        LayoutRect(b.left, b.top, b.right - b.left, b.bottom - b.top),
    ];
  }

  @override
  ({int start, int end}) wordBoundaryAt(int offset) {
    _checkValid();
    final r = _paragraph.getWordBoundary(ui.TextPosition(offset: offset));
    return (start: r.start, end: r.end);
  }

  @override
  double get minIntrinsicWidth {
    _checkValid();
    return _paragraph.minIntrinsicWidth;
  }

  @override
  double get maxIntrinsicWidth {
    _checkValid();
    return _paragraph.maxIntrinsicWidth;
  }

  /// Libera o `ui.Paragraph` (idempotente). Depois de um relayout, o
  /// `ui.Paragraph` é do novo resultado: esta instância não o libera.
  @override
  void dispose() {
    if (_disposed) return;
    assert(_valid, 'MeasuredParagraph descartado depois de relayout');
    _disposed = true;
    _disposeGeometry();
    if (_valid) _paragraph.dispose();
  }

  // ------------------------------------------------------------ interno

  LineInfo _computeLine(int index) {
    final metrics = _lineMetrics;
    final n = spec.text.length;
    if (metrics.isEmpty) {
      return LineInfo(
        start: 0,
        end: n,
        top: 0,
        height: _paragraph.height,
        baseline: _paragraph.alphabeticBaseline,
        left: _emptyLeft(),
        width: 0,
        hardBreak: false,
      );
    }
    final last = metrics.length - 1;
    final m = metrics[index];
    final top = index == 0 ? 0.0 : _bottom(metrics[index - 1]);
    final bottom = index == last ? _paragraph.height : _bottom(m);
    return LineInfo(
      start: _lineStart(index),
      end: index == last ? n : _lineStart(index + 1),
      top: top,
      height: math.max(0, bottom - top),
      baseline: m.baseline,
      left: m.left,
      width: m.width,
      hardBreak: index < last && m.hardBreak,
    );
  }

  static double _bottom(ui.LineMetrics m) => m.baseline + m.descent;

  /// Primeiro offset da linha [index]: o menor `o` com
  /// `getLineNumberAt(o) ≥ index` (`null` no fim vale "depois de tudo").
  int _lineStart(int index) {
    if (index == 0) return 0;
    final starts = _starts ??= Int32List(_lineMetrics.length)
      ..fillRange(0, _lineMetrics.length, -1);
    final cached = starts[index];
    if (cached >= 0) return cached;
    final after = _lineMetrics.length;
    var lo = 1;
    var hi = spec.text.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if ((_paragraph.getLineNumberAt(mid) ?? after) >= index) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    return starts[index] = lo;
  }

  /// `left` da linha vazia, pela regra do falso.
  double _emptyLeft() {
    final free = _width.isFinite ? _width : 0.0;
    final ltr = spec.direction == TextDirectionSpec.ltr;
    return switch (_align) {
      ui.TextAlign.left || ui.TextAlign.justify => 0,
      ui.TextAlign.right => free,
      ui.TextAlign.center => free / 2,
      ui.TextAlign.start => ltr ? 0 : free,
      ui.TextAlign.end => ltr ? free : 0,
    };
  }
}

// ------------------------------------------------------------ montagem

double _sanitizeWidth(double width) => width.isNaN || width < 0 ? 0 : width;

/// Alinhamento com que o [FlutterTextMeasurer] monta [spec] medido em
/// [width] (o mesmo que a pintura deve passar a [buildParagraph] para as
/// linhas baterem com as medidas): `justify` vale `start` (a medida usa a
/// largura natural; o parágrafo justificado de pintura é montado à parte
/// com `ui.TextAlign.justify`); em largura infinita, alinhado à esquerda,
/// porque com `start` em `rtl`, `center` ou `right` o motor não devolve
/// linha nenhuma. O medidor passa [width] já saneada (NaN ou negativa → 0).
@internal
ui.TextAlign effectiveAlign(ParagraphSpec spec, double width) {
  if (!width.isFinite) return ui.TextAlign.left;
  return switch (spec.align) {
    TextAlignSpec.left => ui.TextAlign.left,
    TextAlignSpec.right => ui.TextAlign.right,
    TextAlignSpec.center => ui.TextAlign.center,
    TextAlignSpec.justify || TextAlignSpec.start => ui.TextAlign.start,
    TextAlignSpec.end => ui.TextAlign.end,
  };
}

/// As linhas de [p] começam nos mesmos offsets que as de [m] (o critério
/// do medidor: o início da linha `i` é o menor offset `o` com
/// `getLineNumberAt(o) ≥ i`). É o teste com que a pintura e a geometria
/// aceitam o parágrafo justificado de um `justify` medido como `start`.
@internal
bool sameBreaks(ui.Paragraph p, MeasuredParagraph m) {
  final count = p.computeLineMetrics().length;
  final n = m.lineCount;
  if (count != n) return count == 0 && n == 1;
  for (var i = 1; i < n; i++) {
    final start = m.lineAt(i).start;
    if ((p.getLineNumberAt(start) ?? count) < i) return false;
    if (start > 0 && (p.getLineNumberAt(start - 1) ?? count) >= i) {
      return false;
    }
  }
  return true;
}

const ui.TextHeightBehavior _evenLeading = ui.TextHeightBehavior(
  leadingDistribution: ui.TextLeadingDistribution.even,
);

const int _objectReplacement = 0xFFFC;

/// Cor ARGB do estilo computado [styleRef] (ver `TextStyleSpec.styleRef`).
typedef StyleColor = int Function(int styleRef);

int _black(int styleRef) => 0xFF000000;

/// Monta (sem medir) o `ui.Paragraph` de [spec] alinhado por [align]: um
/// `pushStyle` por trecho, placeholders na linha de base e entrelinhamento
/// por igual — a montagem do [FlutterTextMeasurer], reaproveitada pela
/// pintura (Task 14) com as cores do capítulo. [textColor] e
/// [decorationColor] dão a cor de cada trecho pelo `styleRef` dele (padrão:
/// preto; a cor não muda nenhuma métrica). Quem chama faz o `layout`.
@internal
ui.Paragraph buildParagraph(
  ParagraphSpec spec,
  ui.TextAlign align, {
  StyleColor textColor = _black,
  StyleColor decorationColor = _black,
}) {
  final base = spec.baseStyle;
  final builder = ui.ParagraphBuilder(
    ui.ParagraphStyle(
      textAlign: align,
      textDirection: spec.direction == TextDirectionSpec.ltr
          ? ui.TextDirection.ltr
          : ui.TextDirection.rtl,
      fontFamily: base.fontFamilies.isEmpty ? null : base.fontFamilies.first,
      fontSize: _nonNegative(base.fontSize),
      fontWeight: _weight(base.fontWeight),
      fontStyle: base.italic ? ui.FontStyle.italic : ui.FontStyle.normal,
      height: _lineHeight(base.lineHeight),
      textHeightBehavior: _evenLeading,
      locale: _locale(base.locale),
    ),
  );
  _ParagraphWriter(spec, builder, textColor, decorationColor).write();
  return builder.build();
}

/// Escreve texto, estilos e placeholders de um [ParagraphSpec] no builder.
final class _ParagraphWriter {
  _ParagraphWriter(
    this.spec,
    this.builder,
    this.textColor,
    this.decorationColor,
  );

  final ParagraphSpec spec;
  final ui.ParagraphBuilder builder;
  final StyleColor textColor;
  final StyleColor decorationColor;
  final Map<TextStyleSpec, ui.TextStyle> _styles = {};
  final Map<TextStyleSpec, ui.TextStyle> _noWordSpacing = {};
  int _placeholder = 0;

  void write() {
    final n = spec.text.length;
    var pos = 0;
    for (final run in spec.runs) {
      final s = run.start.clamp(pos, n);
      final e = run.end.clamp(s, n);
      if (s > pos) _segment(pos, s, spec.baseStyle);
      if (e > s) _segment(s, e, run.style);
      pos = e;
    }
    if (pos < n) _segment(pos, n, spec.baseStyle);
  }

  void _segment(int start, int end, TextStyleSpec style) {
    final text = spec.text;
    builder.pushStyle(_styles[style] ??= _ui(style, style.wordSpacing));
    final splitSpaces = style.wordSpacing != 0;
    var from = start;
    var k = start;
    while (k < end) {
      final c = text.codeUnitAt(k);
      if (c == _objectReplacement) {
        if (k > from) builder.addText(text.substring(from, k));
        _addPlaceholder();
        k++;
        from = k;
      } else if (splitSpaces && _isOtherSpace(c)) {
        if (k > from) builder.addText(text.substring(from, k));
        var j = k + 1;
        while (j < end && _isOtherSpace(text.codeUnitAt(j))) {
          j++;
        }
        builder
          ..pushStyle(_noWordSpacing[style] ??= _ui(style, 0))
          ..addText(text.substring(k, j))
          ..pop();
        k = j;
        from = k;
      } else {
        k++;
      }
    }
    if (end > from) builder.addText(text.substring(from, end));
    builder.pop();
  }

  ui.TextStyle _ui(TextStyleSpec s, double wordSpacing) => _uiStyle(
    s,
    wordSpacing,
    ui.Color(textColor(s.styleRef)),
    ui.Color(decorationColor(s.styleRef)),
  );

  void _addPlaceholder() {
    final i = _placeholder++;
    if (i < spec.placeholders.length) {
      final p = spec.placeholders[i];
      final height = _nonNegative(p.height);
      builder.addPlaceholder(
        _nonNegative(p.width),
        height,
        ui.PlaceholderAlignment.baseline,
        baselineOffset: p.baselineOffset.isFinite ? p.baselineOffset : height,
        baseline: ui.TextBaseline.alphabetic,
      );
    } else {
      // U+FFFC sem placeholder: caixa vazia (como no falso), mantendo os
      // offsets.
      builder.addPlaceholder(
        0,
        0,
        ui.PlaceholderAlignment.baseline,
        baselineOffset: 0,
        baseline: ui.TextBaseline.alphabetic,
      );
    }
  }
}

/// Espaços em que o motor aplica `wordSpacing` além do U+0020 (medido no
/// Flutter 3.47.5).
bool _isOtherSpace(int c) =>
    c == 0x09 ||
    c == 0x0D ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x2006) ||
    (c >= 0x2008 && c <= 0x200A) ||
    c == 0x205F ||
    c == 0x3000;

ui.TextStyle _uiStyle(
  TextStyleSpec s,
  double wordSpacing,
  ui.Color color,
  ui.Color decorationColor,
) {
  final families = s.fontFamilies;
  return ui.TextStyle(
    color: color,
    decoration: _decoration(s.decorationLines),
    decorationColor: decorationColor,
    decorationStyle: _decorationStyle(s.decorationStyle),
    fontWeight: _weight(s.fontWeight),
    fontStyle: s.italic ? ui.FontStyle.italic : ui.FontStyle.normal,
    fontFamily: families.isEmpty ? null : families.first,
    fontFamilyFallback: families.length > 1 ? families.sublist(1) : null,
    fontSize: _nonNegative(s.fontSize),
    letterSpacing: _finite(s.letterSpacing),
    wordSpacing: _finite(wordSpacing),
    height: _lineHeight(s.lineHeight),
    locale: _locale(s.locale),
    fontFeatures: _features(s.fontFeatures),
  );
}

double _nonNegative(double v) => v.isFinite && v > 0 ? v : 0;

double _finite(double v) => v.isFinite ? v : 0;

double? _lineHeight(double? v) => v != null && v.isFinite && v > 0 ? v : null;

ui.FontWeight _weight(int w) => ui.FontWeight(w.clamp(1, 1000));

ui.TextDecoration? _decoration(int lines) {
  if (lines == 0) return null;
  return ui.TextDecoration.combine([
    if (lines & 1 != 0) ui.TextDecoration.underline,
    if (lines & 2 != 0) ui.TextDecoration.overline,
    if (lines & 4 != 0) ui.TextDecoration.lineThrough,
  ]);
}

ui.TextDecorationStyle _decorationStyle(int keyword) => switch (keyword) {
  CssKeywords.doubleKeyword => ui.TextDecorationStyle.double,
  CssKeywords.dotted => ui.TextDecorationStyle.dotted,
  CssKeywords.dashed => ui.TextDecorationStyle.dashed,
  CssKeywords.wavy => ui.TextDecorationStyle.wavy,
  _ => ui.TextDecorationStyle.solid,
};

List<ui.FontFeature>? _features(List<String> tags) {
  if (tags.isEmpty) return null;
  final out = <ui.FontFeature>[];
  for (final tag in tags) {
    if (_isFeatureTag(tag)) out.add(ui.FontFeature(tag));
  }
  return out.isEmpty ? null : out;
}

/// Tag OpenType: 4 caracteres ASCII imprimíveis.
bool _isFeatureTag(String tag) {
  if (tag.length != 4) return false;
  for (var i = 0; i < 4; i++) {
    final c = tag.codeUnitAt(i);
    if (c < 0x20 || c > 0x7E) return false;
  }
  return true;
}

final Map<String, ui.Locale?> _locales = {};

/// `pt-BR`, `zh-Hant-TW`, `ja_JP` → `ui.Locale`; tag malformada → `null`.
ui.Locale? _locale(String? tag) {
  if (tag == null || tag.isEmpty) return null;
  if (_locales.length > 256) _locales.clear();
  return _locales.putIfAbsent(tag, () => _parseLocale(tag));
}

ui.Locale? _parseLocale(String tag) {
  final parts = tag.replaceAll('_', '-').split('-');
  final language = parts.first.toLowerCase();
  if (language.length < 2 || language.length > 8 || !_isAlpha(language)) {
    return null;
  }
  String? script;
  String? country;
  for (var i = 1; i < parts.length; i++) {
    final p = parts[i];
    if (script == null && country == null && p.length == 4 && _isAlpha(p)) {
      script = p[0].toUpperCase() + p.substring(1).toLowerCase();
    } else if (country == null &&
        ((p.length == 2 && _isAlpha(p)) || (p.length == 3 && _isDigits(p)))) {
      country = p.toUpperCase();
    } else {
      break;
    }
  }
  return ui.Locale.fromSubtags(
    languageCode: language,
    scriptCode: script,
    countryCode: country,
  );
}

bool _isAlpha(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i) | 0x20;
    if (c < 0x61 || c > 0x7A) return false;
  }
  return true;
}

bool _isDigits(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c < 0x30 || c > 0x39) return false;
  }
  return true;
}

/// Caixas pintadas de [measured].length placeholders: a [painted] de mesmo
/// índice e, onde o parágrafo justificado devolveu menos caixas, a de
/// [measured] (o lugar da medida, não a origem).
@visibleForTesting
List<LayoutRect> mergePaintedPlaceholderBoxes(
  List<LayoutRect> painted,
  List<LayoutRect> measured,
) => List<LayoutRect>.unmodifiable([
  for (var i = 0; i < measured.length; i++)
    if (i < painted.length) painted[i] else measured[i],
]);
