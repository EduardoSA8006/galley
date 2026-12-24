/// Layout das linhas de um parágrafo (spec §8.3 e §8.12, itens 1–4): o
/// parágrafo de layout ([InlineParagraph]) é medido pelo [TextMeasurer] e
/// partido em **fronteira de linha** sempre que a largura disponível muda
/// (float), quando uma linha hifenizada não cabe com o hífen ou quando o
/// bloco é grande demais para uma medição só. O restante, a partir do início
/// da linha seguinte, vira um parágrafo novo ("pedaço") com a direção
/// declarada explicitamente — o mecanismo único do §8.12.1.
///
/// Pintura (Task 8, F-17): cada [LaidLine] aponta para a linha
/// [LaidLine.lineInPiece] do pedaço [LaidLine.piece]. As linhas **sem**
/// [LaidLine.remountedPiece] de um mesmo pedaço, contíguas, formam um item
/// de pintura só, com o pedaço desenhado na origem
/// `(left − info.left, top − info.top)` (`info` = a linha no pedaço; o
/// deslocamento é o mesmo para todas as linhas de um pedaço). Uma linha com
/// [LaidLine.remountedPiece] existe também no pedaço base, mas é pintada só
/// pelo pedaço remontado (uma linha, alinhado à esquerda, medido sem limite
/// de largura), com a origem `(left, baseline − linha0.baseline)`. A
/// cobertura se confere por [LaidLine.sourceStart]/[LaidLine.sourceEnd]:
/// as linhas cobrem o texto sem buraco nem repetição, então nada é pintado
/// duas vezes.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:galley/src/features/layout/domain/attached_note.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/overflow_word.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:meta/meta.dart' show internal;

/// Tamanho padrão (em unidades UTF-16) acima do qual um parágrafo é medido
/// em pedaços: ≈ 1.000 palavras. O paginador recalibra (Task 12).
const int kDefaultChunkChars = 6000;

/// Faixa horizontal disponível para uma linha, em coordenadas do bloco.
final class LineSlot {
  /// Faixa que começa em [left] com [width] px.
  const LineSlot(this.left, this.width);

  /// Borda esquerda.
  final double left;

  /// Largura disponível.
  final double width;

  @override
  bool operator ==(Object other) =>
      other is LineSlot && other.left == left && other.width == width;

  @override
  int get hashCode => Object.hash(left, width);

  @override
  String toString() => 'LineSlot($left, $width)';
}

/// Faixa disponível para uma linha cujo topo está em [top] (coordenadas do
/// parágrafo) e que deve ter cerca de `lineHeightHint` de altura. Os floats
/// (Task 9) encurtam a faixa enquanto a linha os cruza.
typedef LineSlots = LineSlot Function(double top, double lineHeightHint);

/// Uma linha posicionada. Coordenadas relativas ao topo-esquerda do bloco.
final class LaidLine {
  /// Linha [lineInPiece] do pedaço [piece], cobrindo
  /// `[sourceStart, sourceEnd)` do texto do [InlineParagraph].
  const LaidLine({
    required this.piece,
    required this.lineInPiece,
    required this.sourceStart,
    required this.sourceEnd,
    required this.top,
    required this.height,
    required this.baseline,
    required this.left,
    required this.width,
    this.hyphenated = false,
    this.remountedPiece,
  });

  /// Índice, em [ParagraphLayout.pieces], do pedaço em que a linha foi
  /// medida (o base, também quando ela é remontada).
  final int piece;

  /// Índice da linha dentro do [piece].
  final int lineInPiece;

  /// Início no texto do [InlineParagraph].
  final int sourceStart;

  /// Fim exclusivo no texto do [InlineParagraph] (inclui os espaços finais,
  /// o `\n` de uma quebra forçada e o U+00AD de uma linha hifenizada, se ela
  /// termina num); é o [sourceStart] da linha seguinte.
  final int sourceEnd;

  /// Topo da linha.
  final double top;

  /// Altura da linha.
  final double height;

  /// Linha de base, medida do topo do bloco.
  final double baseline;

  /// Borda esquerda do conteúdo visível.
  final double left;

  /// Largura do conteúdo visível: a natural; numa linha remontada, a do
  /// pedaço remontado (com o hífen e o esticamento do `justify`).
  final double width;

  /// A linha termina num U+00AD, ou na sílaba de uma palavra que não cabe
  /// nela, e é pintada com `-`.
  final bool hyphenated;

  /// Pedaço de uma linha só que substitui esta linha na pintura (linha
  /// hifenizada, ou linha refeita de um bloco `justify`); `null` = pintada
  /// pelo [piece].
  final int? remountedPiece;

  @override
  String toString() =>
      'LaidLine(piece $piece:$lineInPiece, [$sourceStart, $sourceEnd), '
      'top $top, height $height, left $left, width $width'
      '${hyphenated ? ', hífen' : ''}'
      '${remountedPiece == null ? '' : ', remontada $remountedPiece'})';
}

/// Resultado de [layoutParagraph].
final class ParagraphLayout {
  /// Layout com [pieces] e [lines].
  ParagraphLayout(List<MeasuredParagraph> pieces, List<LaidLine> lines)
    : pieces = List.unmodifiable(pieces),
      lines = List.unmodifiable(lines);

  /// Os parágrafos medidos: os pedaços do bloco e os das linhas remontadas.
  final List<MeasuredParagraph> pieces;

  /// As linhas, em ordem.
  final List<LaidLine> lines;

  bool _disposed = false;

  /// Altura ocupada pelas linhas (0 sem linhas).
  double get height => lines.isEmpty ? 0 : lines.last.top + lines.last.height;

  /// Libera os pedaços (idempotente).
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final p in pieces) {
      p.dispose();
    }
  }
}

/// Faz o layout das linhas de [p] a partir de [fromSourceOffset] (início de
/// linha no texto de [p]), até o fim do texto ou [maxLines] linhas.
///
/// Algoritmo (§8.12.1–4):
/// 1. o restante é medido na largura do slot da linha corrente;
/// 2. aceitam-se linhas enquanto o slot da próxima ([slots] no topo dela,
///    com a altura medida) for igual; quando muda, o restante, a partir do
///    início dessa linha, vira um pedaço novo na largura nova;
/// 3. uma linha que termina em U+00AD (sem ser o fim do texto): se
///    `largura + largura('-') ≤ slot`, só ela é remontada com `-`
///    ([specFrom] com `suffix: '-'`), justificada por `wordSpacing =
///    (slot − larguraRemontada) / espaços` num bloco `justify`; se não
///    couber, ela é refeita na largura `slot − hífen` e o restante segue
///    pelo passo 2 (num bloco `justify`, a linha refeita também é remontada,
///    para chegar à borda);
/// 4. com mais de [chunkChars] unidades pela frente, mede-se só até o
///    primeiro espaço depois de [chunkChars] (ou o próprio limite, se não
///    houver espaço perto), aceitam-se as linhas menos a última (as três
///    últimas, se o pedaço não termina num espaço) e o restante segue pelo
///    passo 2; um pedaço sem linha que se aceite dobra o limite;
/// 5. toda iteração avança ao menos uma linha não vazia (slot menor que um
///    caractere, conteúdo sem ponto de quebra);
/// 6. `::first-line` ([InlineParagraph.firstLineStyle]) e o `text-indent`
///    negativo ([InlineParagraph.indent]) só valem a partir do início do
///    bloco: a linha 0 é medida com o estilo do pseudo aplicado (e na
///    largura do slot mais o recuo) e só ela é aceita; o restante, sem o
///    estilo, é o pedaço seguinte — duas medições no total.
///
/// Uma palavra que não cabe na linha, e que o medidor parte entre dois
/// caracteres, é partida por [overflow]: até a última sílaba que cabe com o
/// `-` (sem U+00AD no texto: [LaidLine.hyphenated] com o fim da linha na
/// letra seguinte); sem sílaba que caiba ali, antes da palavra; sem padrões,
/// entre caracteres, sem deixar uma letra sozinha. Sem [overflow], ou se ele
/// devolve `null`, fica o corte do medidor. A escolha só depende do começo
/// da linha e do slot, então não muda com o pedaço medido. Um grafema nunca
/// é partido.
///
/// Ao lado de uma nota (`vertical-align`) o medidor sempre permite quebra; a
/// linha que a separaria do texto a que está colada termina na quebra
/// anterior, e a palavra desce com ela. Se as duas não cabem numa linha, a
/// palavra é partida por [overflow].
///
/// [InlineParagraph.noWrap]: mede sem limite de largura (só as quebras
/// forçadas valem); a linha pode passar do slot. O alinhamento das linhas
/// é calculado aqui (o pedaço é medido alinhado à esquerda).
///
/// O primeiro slot de cada pedaço é consultado com a altura da linha
/// anterior como dica (no início, a altura de `line-height` do estilo do
/// bloco) e reconsultado uma vez com a altura medida.
///
/// Texto vazio → nenhuma linha.
///
/// Para o layout em unidades com custo previsível (Task 12): com
/// [maxMeasurements] = 1, só a primeira medição (e as remedições de um
/// corte dentro dela) é aceita — a unidade mede uma janela e para; com
/// [firstWindowChars], a primeira janela é essa (limitada a [chunkChars])
/// em vez de ~16 linhas estimadas — a continuação de um parágrafo grande
/// mede um pedaço inteiro de uma vez, sem descartar o fim de janelas
/// menores. Toda chamada aceita ao menos uma linha (passo 5).
ParagraphLayout layoutParagraph(
  InlineParagraph p, {
  required TextMeasurer measurer,
  required LineSlots slots,
  int fromSourceOffset = 0,
  int maxLines = 1 << 30,
  int chunkChars = kDefaultChunkChars,
  int maxMeasurements = 1 << 30,
  int? firstWindowChars,
  OverflowRules? overflow,
}) => _LineLayouter(
  p,
  measurer,
  slots,
  maxLines,
  math.max(1, chunkChars),
  maxMeasurements: math.max(1, maxMeasurements),
  firstWindowChars: firstWindowChars,
  overflow: overflow,
).run(fromSourceOffset);

/// Sub-parágrafo de [p] com o texto `[sourceStart, sourceEnd)` (até o fim
/// sem [sourceEnd]), seguido de [suffix] no estilo do caractere em
/// [sourceEnd] (o U+00AD de uma linha hifenizada; o último caractere no fim
/// do texto). Mantém os trechos de estilo, os placeholders cujos U+FFFC
/// estão no intervalo, o alinhamento e a **direção** de [p] (sempre
/// explícita, para o bidi de cada pedaço ser o do bloco). [wordSpacing] é
/// somado ao `word-spacing` de todos os estilos.
ParagraphSpec specFrom(
  InlineParagraph p,
  int sourceStart, {
  int? sourceEnd,
  String? suffix,
  double? wordSpacing,
}) => _SpecSource(p.spec).sub(
  sourceStart,
  sourceEnd ?? p.spec.text.length,
  suffix: suffix,
  wordSpacing: wordSpacing ?? 0,
);

// ------------------------------------------------------------------ interno

const int _space = 0x20;
const int _softHyphen = 0xAD;
const int _objectReplacement = 0xFFFC;
const double _epsilon = 1e-6;

/// Janela da primeira medição, em linhas estimadas (parágrafos comuns cabem
/// numa medição só).
const int _firstWindowLines = 16;

/// Janela depois de um corte interno, em linhas estimadas.
const int _cutWindowLines = 2;

/// Recorta sub-parágrafos de um [ParagraphSpec] sem varrer o texto a cada
/// vez: as posições dos U+FFFC são indexadas uma vez.
final class _SpecSource {
  _SpecSource(this.spec) : _objects = _objectPositions(spec.text);

  final ParagraphSpec spec;

  /// Posições dos U+FFFC, crescentes (o k-ésimo usa o placeholder k).
  final Int32List _objects;

  static Int32List _objectPositions(String text) {
    final out = <int>[];
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == _objectReplacement) out.add(i);
    }
    return Int32List.fromList(out);
  }

  /// Estilo do caractere em [offset].
  TextStyleSpec styleAt(int offset) {
    final runs = spec.runs;
    final k = _firstRunEndingAfter(offset);
    if (k < runs.length && runs[k].start <= offset) return runs[k].style;
    return spec.baseStyle;
  }

  /// Primeiro trecho com `end > offset`.
  int _firstRunEndingAfter(int offset) {
    final runs = spec.runs;
    var lo = 0;
    var hi = runs.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (runs[mid].end <= offset) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  int _lowerBound(int value) {
    var lo = 0;
    var hi = _objects.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_objects[mid] < value) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// Tipo do placeholder em [offset]; `null` se não há um ali.
  PlaceholderKind? kindAt(int offset) {
    final k = _lowerBound(offset);
    return k < _objects.length &&
            _objects[k] == offset &&
            k < spec.placeholders.length
        ? spec.placeholders[k].kind
        : null;
  }

  ParagraphSpec sub(
    int start,
    int end, {
    String? suffix,
    int? suffixStyleAt,
    double wordSpacing = 0,
    TextStyleSpec Function(TextStyleSpec)? map,
    TextAlignSpec? align,
  }) {
    final n = spec.text.length;
    start = start.clamp(0, n);
    end = end.clamp(start, n);
    TextStyleSpec style(TextStyleSpec s) {
      var out = wordSpacing == 0 ? s : _withWordSpacing(s, wordSpacing);
      if (map != null) out = map(out);
      return out;
    }

    final runs = <TextRunSpec>[];
    final source = spec.runs;
    for (
      var k = _firstRunEndingAfter(start);
      k < source.length && source[k].start < end;
      k++
    ) {
      final r = source[k];
      final s = math.max(r.start, start);
      final e = math.min(r.end, end);
      if (e <= s) continue;
      var mapped = style(r.style);
      if (map != null) {
        final c = spec.text.codeUnitAt(s);
        if (c == kInlineSpace || c == kInlineSpaceStart) {
          // O espaço de um elemento em linha não é o `letter-spacing` do
          // texto: o `::first-line` não o troca.
          mapped = _copy(mapped, letterSpacing: r.style.letterSpacing);
        }
      }
      runs.add(TextRunSpec(s - start, e - start, mapped));
    }
    var text = spec.text.substring(start, end);
    if (suffix != null && suffix.isNotEmpty) {
      final at = suffixStyleAt ?? (end < n ? end : math.max(end - 1, 0));
      final suffixStyle = n == 0 ? spec.baseStyle : styleAt(at);
      runs.add(
        TextRunSpec(
          text.length,
          text.length + suffix.length,
          style(suffixStyle),
        ),
      );
      text += suffix;
    }
    final total = spec.placeholders.length;
    final p0 = math.min(_lowerBound(start), total);
    final p1 = math.min(_lowerBound(end), total);
    return ParagraphSpec(
      text: text,
      runs: runs,
      placeholders: p0 == 0 && p1 == total
          ? spec.placeholders
          : spec.placeholders.sublist(p0, p1),
      direction: spec.direction,
      align: align ?? spec.align,
      baseStyle: style(spec.baseStyle),
    );
  }
}

TextStyleSpec _withWordSpacing(TextStyleSpec s, double extra) =>
    _copy(s, wordSpacing: s.wordSpacing + extra);

TextStyleSpec _copy(
  TextStyleSpec s, {
  List<String>? fontFamilies,
  double? fontSize,
  int? fontWeight,
  bool? italic,
  double? letterSpacing,
  double? wordSpacing,
  double? lineHeight,
  bool setLineHeight = false,
  int? decorationLines,
  int? decorationStyle,
  int? styleRef,
  List<String>? fontFeatures,
  String? locale,
  bool setLocale = false,
}) => TextStyleSpec(
  fontFamilies: fontFamilies ?? s.fontFamilies,
  fontSize: fontSize ?? s.fontSize,
  fontWeight: fontWeight ?? s.fontWeight,
  italic: italic ?? s.italic,
  letterSpacing: letterSpacing ?? s.letterSpacing,
  wordSpacing: wordSpacing ?? s.wordSpacing,
  lineHeight: setLineHeight ? lineHeight : s.lineHeight,
  decorationLines: decorationLines ?? s.decorationLines,
  decorationStyle: decorationStyle ?? s.decorationStyle,
  styleRef: styleRef ?? s.styleRef,
  fontFeatures: fontFeatures ?? s.fontFeatures,
  locale: setLocale ? locale : s.locale,
);

bool _sameList(List<String> a, List<String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Aplica o `::first-line` aos estilos da linha 0: cada propriedade em que
/// o pseudo difere do estilo do bloco vale em todos os trechos (aproxima a
/// herança do CSS; um elemento em linha que declare o mesmo valor do bloco
/// perde para o pseudo). `text-transform` do pseudo não é aplicado (o texto
/// já está montado). A cor não é comparada (o layout não tem cor): os
/// trechos no estilo do bloco passam a apontar o estilo do pseudo
/// (`styleRef`), e os de elementos em linha mantêm o deles.
TextStyleSpec Function(TextStyleSpec) _firstLineMapper(
  TextStyleSpec block,
  TextStyleSpec first,
) {
  final families = _sameList(first.fontFamilies, block.fontFamilies)
      ? null
      : first.fontFamilies;
  final features = _sameList(first.fontFeatures, block.fontFeatures)
      ? null
      : first.fontFeatures;
  final cache = <TextStyleSpec, TextStyleSpec>{};
  return (s) => cache[s] ??= _copy(
    s,
    fontFamilies: families,
    fontSize: first.fontSize != block.fontSize ? first.fontSize : null,
    fontWeight: first.fontWeight != block.fontWeight ? first.fontWeight : null,
    italic: first.italic != block.italic ? first.italic : null,
    letterSpacing: first.letterSpacing != block.letterSpacing
        ? first.letterSpacing
        : null,
    wordSpacing: first.wordSpacing != block.wordSpacing
        ? first.wordSpacing
        : null,
    setLineHeight: first.lineHeight != block.lineHeight,
    lineHeight: first.lineHeight,
    decorationLines: first.decorationLines != block.decorationLines
        ? first.decorationLines
        : null,
    decorationStyle: first.decorationStyle != block.decorationStyle
        ? first.decorationStyle
        : null,
    // Cor (N1, sem cor no layout): os trechos com o estilo do próprio
    // bloco passam ao do pseudo; os de elementos em linha ficam com o deles
    // (independe do tema: a decisão não olha a cor).
    styleRef: s.styleRef == block.styleRef ? first.styleRef : null,
    fontFeatures: features,
    setLocale: first.locale != block.locale,
    locale: first.locale,
  );
}

/// Classe bidi aproximada de um ponto de código, só o que a marca de
/// contexto da linha remontada precisa: forte da esquerda para a direita,
/// forte da direita para a esquerda, número, ou o resto (neutros, marcas,
/// controles), que se pula.
enum _Strong { ltr, rtl, number, neutral }

/// O primeiro caractere forte de [text] é da direita para a esquerda
/// (`false` sem nenhum): a direção de um texto solto, sem marcação.
@internal
bool startsRightToLeft(String text) {
  for (final cp in text.runes) {
    switch (_strongClass(cp)) {
      case _Strong.rtl:
        return true;
      case _Strong.ltr:
        return false;
      case _Strong.number || _Strong.neutral:
        continue;
    }
  }
  return false;
}

/// [_Strong] de [cp] (UAX #9, classes L, R/AL, EN/AN; aproximado por
/// blocos — os fortes RTL pelos blocos hebraico, árabe, siríaco, thaana,
/// n'ko e afins; os neutros pelos blocos de pontuação e símbolos).
_Strong _strongClass(int cp) {
  if (cp >= 0x30 && cp <= 0x39) return _Strong.number;
  if ((cp >= 0x41 && cp <= 0x5A) || (cp >= 0x61 && cp <= 0x7A)) {
    return _Strong.ltr;
  }
  if (cp < 0xC0) {
    return cp == 0xAA || cp == 0xB5 || cp == 0xBA
        ? _Strong.ltr
        : _Strong.neutral;
  }
  if (cp == 0x200E) return _Strong.ltr;
  if (cp == 0x200F) return _Strong.rtl;
  if ((cp >= 0x0600 && cp <= 0x0605) ||
      (cp >= 0x0660 && cp <= 0x066C) ||
      (cp >= 0x06F0 && cp <= 0x06F9)) {
    return _Strong.number;
  }
  if (cp == 0x060C) return _Strong.neutral;
  if ((cp >= 0x0590 && cp <= 0x08FF) ||
      (cp >= 0xFB1D && cp <= 0xFDFF) ||
      (cp >= 0xFE70 && cp <= 0xFEFE) ||
      (cp >= 0x10800 && cp <= 0x10FFF) ||
      (cp >= 0x1E800 && cp <= 0x1EFFF)) {
    // Os sinais combinantes desses blocos são NSM: pulados.
    if ((cp >= 0x0591 &&
            cp <= 0x05C7 &&
            cp != 0x05BE &&
            cp != 0x05C0 &&
            cp != 0x05C3 &&
            cp != 0x05C6) ||
        (cp >= 0x064B && cp <= 0x065F) ||
        cp == 0x0670) {
      return _Strong.neutral;
    }
    return _Strong.rtl;
  }
  if (cp == 0xD7 || cp == 0xF7) return _Strong.neutral;
  if ((cp >= 0x02B9 && cp <= 0x036F) ||
      (cp >= 0x2000 && cp <= 0x2BFF) ||
      (cp >= 0x2E00 && cp <= 0x2E7F) ||
      (cp >= 0x3000 && cp <= 0x303F) ||
      (cp >= 0xFE00 && cp <= 0xFE6F) ||
      (cp >= 0xFF00 && cp <= 0xFF20) ||
      (cp >= 0xFFF0 && cp <= 0xFFFF) ||
      (cp >= 0x1F000 && cp <= 0x1FAFF)) {
    return _Strong.neutral;
  }
  return _Strong.ltr;
}

/// Fim escolhido para uma linha: a medida dela até ali e, se termina numa
/// sílaba, a largura do hífen.
typedef _Cut = ({int at, LineInfo info, double? hyphen});

/// Largura (ou altura) utilizável: NaN e negativos valem 0.
double _sanitize(double width) => width.isNaN || width < 0 ? 0 : width;

final class _LineLayouter {
  _LineLayouter(
    this.p,
    this.measurer,
    this.slots,
    this.maxLines,
    this.chunk, {
    this.maxMeasurements = 1 << 30,
    this.firstWindowChars,
    this.overflow,
  }) : src = _SpecSource(p.spec),
       text = p.spec.text,
       n = p.spec.text.length,
       _hint = _sanitize(
         (p.spec.baseStyle.lineHeight ?? 1.2) * p.spec.baseStyle.fontSize,
       );

  final InlineParagraph p;
  final TextMeasurer measurer;
  final LineSlots slots;
  final int maxLines;
  final int chunk;
  final int maxMeasurements;
  final int? firstWindowChars;
  final OverflowRules? overflow;
  final _SpecSource src;
  final String text;
  final int n;

  /// Há texto com `vertical-align`, que o medidor separa do que o cerca.
  bool get _noted => p.shifted.isNotEmpty;

  final List<MeasuredParagraph> pieces = [];
  final List<LaidLine> lines = [];
  final Map<TextStyleSpec, double> _hyphenWidths = {};
  double top = 0;
  double _hint;
  TextStyleSpec Function(TextStyleSpec)? _firstLineMap;

  bool get _ltr => p.spec.direction == TextDirectionSpec.ltr;

  /// Limite da próxima medição: começa em [_firstWindowLines] linhas
  /// estimadas; depois de cada corte interno volta a [_cutWindowLines]; e
  /// dobra a cada medição truncada consumida sem corte, até [chunk]. O
  /// resultado é o mesmo de medir até [chunk]: de uma medição truncada só
  /// se aceitam as linhas que o texto que falta não muda ([_settled]).
  /// Assim o texto medido fica perto de 1× mesmo com cortes seguidos (linha
  /// refeita, float).
  int? _window;

  /// Parágrafo medido ainda fora de [pieces] (descartado se algo lançar).
  MeasuredParagraph? _pending;

  ParagraphLayout run(int from) {
    try {
      var start = from.clamp(0, n);
      final firstWindow = firstWindowChars;
      _window = firstWindow == null
          ? _windowOf(_firstWindowLines)
          : math.min(chunk, math.max(32, firstWindow));
      var steps = 0;
      while (start < n && lines.length < maxLines && steps < maxMeasurements) {
        steps++;
        final next = _step(start);
        if (next > start) {
          start = next;
        } else {
          start = _forceOne(start);
          _cut();
        }
      }
    } catch (_) {
      _pending?.dispose();
      for (final piece in pieces) {
        piece.dispose();
      }
      rethrow;
    }
    return ParagraphLayout(pieces, lines);
  }

  /// Slot saneado: `left` não finito vale 0; largura NaN ou ≤ 0 vale 0
  /// (o medidor põe ao menos um caractere por linha); infinita fica
  /// infinita (medida sem limite, alinhada aqui).
  LineSlot _slot(double top, double hint) {
    final s = slots(top, hint);
    final left = s.left.isFinite ? s.left : 0.0;
    final width = _sanitize(s.width);
    if (left == s.left && width == s.width) return s;
    return LineSlot(left, width);
  }

  /// Houve um corte interno: a próxima medição usa a janela curta.
  void _cut() => _window = _windowOf(_cutWindowLines);

  /// Janela de cerca de [count] linhas (pela última linha aceita, ou pela
  /// largura do slot e o avanço médio do estilo do bloco), limitada a
  /// [chunk].
  int _windowOf(int count) {
    final last = lines.isEmpty ? null : lines.last;
    var perLine = last == null ? 0 : last.sourceEnd - last.sourceStart;
    if (perLine <= 0) {
      final s = p.spec.baseStyle;
      final advance = 0.5 * s.fontSize + s.letterSpacing;
      final width = _sanitize(slots(top, _hint).width);
      final estimate = advance > 0 ? width / advance : double.infinity;
      perLine = estimate.isFinite ? estimate.ceil() : chunk;
    }
    return math.min(chunk, math.max(32, count * perLine));
  }

  int _add(MeasuredParagraph m) {
    pieces.add(m);
    return pieces.length - 1;
  }

  // ------------------------------------------------------------ medição

  /// Fim do trecho medido a partir de [start] com limite [limit]: o
  /// primeiro espaço depois do limite (incluído) ou o próprio limite.
  int _chunkEnd(int start, int limit) {
    if (n - start <= limit) return n;
    final from = start + limit;
    final stop = math.min(n, from + math.max(16, limit >> 5));
    for (var i = from; i < stop; i++) {
      if (text.codeUnitAt(i) == _space) return i + 1;
    }
    var end = from;
    // Não separa um par substituto.
    final c = text.codeUnitAt(end - 1);
    if (c >= 0xD800 && c <= 0xDBFF) end++;
    return end;
  }

  /// Quantas linhas de [m], o texto até [end], não mudam com o texto que
  /// falta. A última pode crescer. Se [end] parte uma palavra, as três
  /// últimas podem mudar: o motor começa na linha corrente só a palavra que
  /// não cabe numa linha inteira, e desce as outras para a seguinte. Ele
  /// mede a palavra sem o último caractere, então desce também a que passa
  /// da linha só por ele. O pedaço de uma palavra longa pode ser um desses
  /// dois casos sem que ela seja: desce, e ocupa uma linha ou, passando por
  /// um caractere, duas. A linha de antes é a terceira, e mudaria. Um pedaço
  /// maior já começa onde a palavra inteira começaria.
  int _settled(MeasuredParagraph m, int end, {required bool unbounded}) {
    if (end >= n) return m.lineCount;
    final whole = unbounded || text.codeUnitAt(end - 1) == _space;
    return m.lineCount - (whole ? 1 : 3);
  }

  double _hyphenWidth(TextStyleSpec style) => _hyphenWidths[style] ??= () {
    final m = measurer.layout(
      ParagraphSpec(
        text: '-',
        runs: [TextRunSpec(0, 1, style)],
        direction: p.spec.direction,
        baseStyle: style,
      ),
      double.infinity,
    );
    try {
      return m.lineAt(0).width;
    } finally {
      m.dispose();
    }
  }();

  /// Deslocamento do alinhamento de uma linha de [lineWidth] num slot de
  /// [width] (para linhas cujo pedaço foi medido alinhado à esquerda).
  double _alignOffset(double width, double lineWidth) {
    var free = width - lineWidth;
    if (!free.isFinite || free < 0) free = 0;
    return switch (p.spec.align) {
      TextAlignSpec.left => 0,
      TextAlignSpec.right => free,
      TextAlignSpec.center => free / 2,
      TextAlignSpec.justify || TextAlignSpec.start => _ltr ? 0 : free,
      TextAlignSpec.end => _ltr ? free : 0,
    };
  }

  // -------------------------------------------------------------- passos

  /// Mede a partir de [start] e aceita linhas; devolve o início da próxima
  /// linha a medir.
  int _step(int start) {
    final first = start == 0 && (p.firstLineStyle != null || p.indent < 0);
    if (first) _cut();
    TextStyleSpec Function(TextStyleSpec)? map;
    if (first && p.firstLineStyle != null) {
      map = _firstLineMap ??= _firstLineMapper(
        p.spec.baseStyle,
        p.firstLineStyle!,
      );
    }
    final indent = first && p.indent < 0 ? -p.indent : 0.0;

    var limit = _window!;
    var slot = _slot(top, _hint);
    var retried = false;
    MeasuredParagraph m;
    int usable;
    bool unbounded;
    while (true) {
      unbounded = p.noWrap || slot.width.isInfinite;
      final end = _chunkEnd(start, limit);
      final spec = src.sub(
        start,
        end,
        map: map,
        align: unbounded ? TextAlignSpec.left : null,
      );
      m = _pending = measurer.layout(
        spec,
        unbounded ? double.infinity : slot.width + indent,
      );
      usable = _settled(m, end, unbounded: unbounded);
      if (usable <= 0) {
        _pending = null;
        m.dispose();
        limit *= 2;
        continue;
      }
      if (!retried) {
        retried = true;
        final again = _slot(top, m.lineAt(0).height);
        if (again != slot) {
          _pending = null;
          m.dispose();
          slot = again;
          continue;
        }
      }
      break;
    }
    _pending = null;
    final piece = _add(m);
    if (first) usable = 1;
    final width = slot.width + indent;
    final left = slot.left - (indent > 0 && _ltr ? indent : 0);
    final truncated = start + m.lineAt(m.lineCount - 1).end < n;

    for (var i = 0; i < usable; i++) {
      final info = m.lineAt(i);
      final lineStart = start + info.start;
      if (lines.length >= maxLines) return lineStart;
      if (i > 0 && _slot(top, info.height) != slot) {
        _cut();
        return lineStart;
      }
      final lineEnd = start + info.end;
      if (_onlyShy(lineStart, lineEnd)) {
        // Linha só com U+00AD (slot menor que um caractere): nunca vira
        // uma linha só com "-"; avança o mínimo de um caractere visível.
        final next = _forceOne(lineStart);
        _cut();
        return next;
      }
      if (!unbounded && _endsWithShy(lineEnd)) {
        final hyphen = _hyphenWidth(_styleFor(lineEnd - 1, map));
        if (info.width + hyphen <= width + _epsilon) {
          _remount(
            piece,
            i,
            info,
            lineStart,
            lineEnd,
            left,
            width,
            map,
            natural: info.width + hyphen,
            hyphenated: true,
          );
          continue;
        }
        final next = _redo(lineStart, lineEnd, left, width, hyphen, map);
        _cut();
        return next;
      }
      if (_noted && !unbounded) {
        final end = _keepNote(piece, i, lineStart, lineEnd, left, width, map);
        if (end != null) {
          _cut();
          return end;
        }
      }
      if (!unbounded && _holdsOnlySpace(lineStart, lineEnd)) {
        final end = _fillBlank(piece, i, lineStart, lineEnd, left, width, map);
        if (end != null) {
          _cut();
          return end;
        }
      }
      final opening = !unbounded && _holdsOnlyOpening(lineStart, lineEnd);
      if (!unbounded && (opening || _breaksInside(lineEnd))) {
        final end = _rebreak(
          piece,
          i,
          lineStart,
          lineEnd,
          left,
          width,
          map,
          opening: opening,
        );
        // No mesmo lugar, com hífen: o resto do pedaço vale.
        if (end == lineEnd) continue;
        if (end != null) {
          _cut();
          return end;
        }
      }
      _plain(piece, i, info, lineStart, lineEnd, left, width, unbounded);
    }
    if (first) {
      // Só a linha 0 foi aceita; o resto do bloco começa como um bloco novo.
      _window = _windowOf(_firstWindowLines);
    } else if (truncated) {
      // Janela consumida sem corte: dobra.
      _window = math.min(chunk, 2 * _window!);
    }
    return start + m.lineAt(usable - 1).end;
  }

  /// O medidor partiu em [end] uma palavra, um grafema ou o espaço de um
  /// elemento em linha. No caso comum o último caractere, um espaço ou uma
  /// quebra forçada, decide.
  bool _breaksInside(int end) =>
      end < n &&
      text.codeUnitAt(end - 1) != _space &&
      text.codeUnitAt(end - 1) != 0x0A &&
      (cutsWord(text, end) ||
          splitsGrapheme(text, end) ||
          _cutsInlineSpace(end));

  /// A linha acaba antes ou no meio do espaço de um elemento em linha, onde
  /// não há quebra possível.
  bool _cutsInlineSpace(int end) =>
      text.codeUnitAt(end - 1) == kInlineSpace ||
      text.codeUnitAt(end) == kInlineSpace ||
      _endsElement(end);

  /// Espaço do fim de um elemento em linha.
  bool _endsElement(int offset) => switch (text.codeUnitAt(offset)) {
    kInlineSpace =>
      offset == 0 || text.codeUnitAt(offset - 1) != kInlineSpaceStart,
    _objectReplacement => src.kindAt(offset) == PlaceholderKind.spaceEnd,
    _ => false,
  };

  /// Espaço de elemento em linha, do começo ou do fim.
  bool _isInlineSpace(int offset) => switch (text.codeUnitAt(offset)) {
    kInlineSpace || kInlineSpaceStart => true,
    _objectReplacement => switch (src.kindAt(offset)) {
      PlaceholderKind.spaceStart || PlaceholderKind.spaceEnd => true,
      _ => false,
    },
    _ => false,
  };

  /// O mesmo, ou o recuo do parágrafo: nada disso se vê.
  bool _isMark(int offset) =>
      _isInlineSpace(offset) ||
      (offset == 0 && src.kindAt(0) == PlaceholderKind.indent);

  /// A linha `[start, end)` só tem o recuo do parágrafo e espaço de elemento
  /// em linha, e a palavra que não coube tem um: sem ele, caberia.
  bool _holdsOnlySpace(int start, int end) {
    if (end >= n || !_isMark(start)) return false;
    var spaced = false;
    for (var i = start; i < end; i++) {
      if (!_isMark(i)) return false;
      spaced = spaced || _isInlineSpace(i);
    }
    final reach = math.min(n, end + _maxSpacedWord);
    for (var i = end; !spaced && i < reach; i++) {
      if (text.codeUnitAt(i) == _space) return false;
      spaced = _isInlineSpace(i);
    }
    return spaced;
  }

  static const int _maxSpacedWord = 128;

  /// Refaz a linha `[start, end)`, que ficou sem nada visível
  /// ([_holdsOnlySpace]): o motor quebra depois do recuo. Leva para ela o que
  /// cabe no resto da largura; devolve o fim dela, ou `null` se nada cabe.
  int? _fillBlank(
    int piece,
    int index,
    int start,
    int end,
    double left,
    double width,
    TextStyleSpec Function(TextStyleSpec)? map,
  ) {
    final rest = width - _measureLine(start, end, map).width;
    if (rest <= 0) return null;
    var chars = _windowOf(_cutWindowLines);
    int to;
    do {
      final limit = math.min(n, end + chars);
      final m = measurer.layout(src.sub(end, limit, map: map), rest);
      try {
        to = end + m.lineAt(0).end;
      } finally {
        m.dispose();
      }
      chars *= 2;
      if (to < limit || limit == n) break;
    } while (true);
    var shown = to;
    while (shown > end &&
        (text.codeUnitAt(shown - 1) == _space || _isMark(shown - 1))) {
      shown--;
    }
    if (shown == end) return null;
    var info = _measureLine(start, shown, map);
    // No resto da linha não cabe nem uma letra: o motor força uma.
    if (info.width > width + _epsilon) return null;
    if (_breaksInside(to)) {
      final other = _rebreak(piece, index, start, to, left, width, map);
      if (other != null) return other;
    }
    // Os espaços do fim que não cabem ficam pendurados.
    final whole = text.codeUnitAt(to - 1) == 0x0A ? to - 1 : to;
    if (whole > shown) {
      final all = _measureLine(start, whole, map);
      if (all.width <= width + _epsilon) {
        info = all;
        shown = whole;
      }
    }
    _remount(
      piece,
      index,
      info,
      start,
      to,
      left,
      width,
      map,
      natural: info.width,
      hyphenated: false,
      shownEnd: shown,
    );
    return to;
  }

  bool _holdsOnlyOpening(int start, int end) =>
      end < n &&
      text.codeUnitAt(end - 1) != _space &&
      holdsOnlyOpening(text, start, end);

  /// O maior fim em `[from, from + 64]` com que a linha a partir de [start]
  /// cabe em [width], entre grafemas; [from] se nenhum.
  int _lastFit(
    int start,
    int from,
    double width,
    TextStyleSpec Function(TextStyleSpec)? map,
  ) {
    final ends = [from];
    while (ends.last < n && ends.last - from < 64) {
      ends.add(graphemeEnd(text, ends.last));
    }
    var lo = 0;
    var hi = ends.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_measureLine(start, ends[mid], map).width <= width + _epsilon) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return ends[lo];
  }

  /// Refaz a linha `[start, end)`, cortada no meio de uma palavra (ver
  /// [layoutParagraph]) ou, com [opening], só com a pontuação que abre a
  /// palavra seguinte; devolve o fim dela, ou `null` se fica a do medidor.
  int? _rebreak(
    int piece,
    int index,
    int start,
    int end,
    double left,
    double width,
    TextStyleSpec Function(TextStyleSpec)? map, {
    bool opening = false,
  }) {
    void push(int to, LineInfo info, {double? hyphen, int? shown}) => _remount(
      piece,
      index,
      info,
      start,
      to,
      left,
      width,
      map,
      natural: info.width + (hyphen ?? 0),
      hyphenated: hyphen != null,
      shownEnd: shown,
    );

    if (!opening) {
      final at = inlineSpaceCut(
        text,
        start,
        end,
        endsElement: _endsElement,
        isMark: _isMark,
      );
      if (at != null) {
        // O espaço pendurado não é desenhado: a linha acaba no texto.
        final shown = math.min(at, end);
        push(at, _measureLine(start, shown, map), shown: shown);
        return at;
      }
    }
    var cut = _chooseCut(start, end, width, map, opening: opening);
    if (cut != null && _noted && _tearsNote(cut.at)) {
      cut = _cutBeforeNote(start, cut.at, width, map) ?? cut;
    }
    if (cut == null) return null;
    push(cut.at, cut.info, hyphen: cut.hyphen);
    return cut.at;
  }

  /// Onde a linha `[start, end)`, cortada no meio de uma palavra, deve
  /// terminar; `null` se em [end] mesmo. Com [attached], [end] é onde começa
  /// a nota colada à palavra, que desce com o fim dela.
  _Cut? _chooseCut(
    int start,
    int end,
    double width,
    TextStyleSpec Function(TextStyleSpec)? map, {
    bool opening = false,
    bool attached = false,
  }) {
    var cut = opening ? _lastFit(start, end, width, map) : end;
    if (opening && !cutsWord(text, cut)) return null;
    while (splitsGrapheme(text, cut)) {
      cut = graphemeStart(text, cut);
    }
    // O primeiro grafema da linha fica inteiro, mesmo passando dela.
    if (cut <= start) cut = graphemeEnd(text, start);
    final rule = attached
        ? overflow?.call(cut - 1)
        : cutsWord(text, cut)
        ? overflow?.call(cut)
        : null;
    if ((opening || attached) && rule == null) return null;
    if (rule != null) {
      final h = rule.hyphenator;
      final word = h == null ? null : syllablesAt(text, cut, h);
      if (word != null) {
        for (final point in word.points.reversed) {
          if (point > cut) continue;
          if (point <= start) break;
          final info = _measureLine(start, point, map);
          final hyphen = _hyphenWidth(_styleFor(point - 1, map));
          if (info.width + hyphen > width + _epsilon) continue;
          return (at: point, info: info, hyphen: hyphen);
        }
        if (opening) return null;
        // Só a notação colada ao fim (`[1]`) não cabe: a palavra fica inteira.
        final notation = word.notation;
        if (!attached && notation > start && notation <= cut) {
          return _cutAt(start, notation, map);
        }
        // Nenhuma cabe no que sobra da linha: a palavra começa na seguinte,
        // com a pontuação que a abre, se há mais do que ela na linha.
        for (final at in [beforeOpening(text, word.start), word.start]) {
          if (hasTextBefore(text, start, at)) return _cutAt(start, at, map);
        }
      }
      cut = characterCut(text, start, cut);
      if (opening && cut < end + 2) return null;
    }
    if (cut == end) return null;
    return _cutWithin(start, cut, width, map, attached: attached);
  }

  /// O corte em [at], no meio de uma palavra, recuado até a linha caber em
  /// [width]: numa escrita cursiva (árabe), a última letra antes do corte toma
  /// a forma final, mais larga que a que o medidor viu na palavra inteira.
  _Cut _cutWithin(
    int start,
    int at,
    double width,
    TextStyleSpec Function(TextStyleSpec)? map, {
    bool attached = false,
  }) {
    final first = _cutAt(start, at, map);
    var cut = first;
    for (var i = 0; i < _maxFitSteps; i++) {
      if (cut.info.width <= width + _epsilon) return cut;
      final to = graphemeStart(text, cut.at);
      if (to <= start || !hasTextBefore(text, start, to)) break;
      if (_noted && _tearsNote(to)) {
        return (attached ? null : _cutBeforeNote(start, to, width, map)) ??
            first;
      }
      cut = _cutAt(start, to, map);
    }
    return first;
  }

  static const int _maxFitSteps = 8;

  _Cut _cutAt(int start, int at, TextStyleSpec Function(TextStyleSpec)? map) =>
      (at: at, info: _measureLine(start, at, map), hyphen: null);

  // -------------------------------------------------------------- notas

  /// As notas ao lado das quais a linha termina em [end], sem espaço antes; no
  /// caso comum o último caractere, um espaço, decide.
  NoteCluster? _notesAt(int end) {
    if (end <= 0 || end >= n) return null;
    final before = text.codeUnitAt(end - 1);
    if (before == _space) return null;
    if (!_besideMark(before) && !_besideMark(text.codeUnitAt(end))) {
      return null;
    }
    return notesAt(text, end, src.kindAt);
  }

  /// A linha terminar em [end] separa uma nota do texto a que está colada.
  bool _tearsNote(int end) {
    final notes = _notesAt(end);
    return notes != null && tearsNotes(text, end, notes);
  }

  static bool _besideMark(int unit) =>
      unit == _objectReplacement ||
      unit == kInlineSpace ||
      unit == kInlineSpaceStart;

  /// Há algo que se vê em `[start, end)`: a linha pode terminar em [end].
  bool _showsSomething(int start, int end) {
    for (var i = start; i < end; i++) {
      final c = text.codeUnitAt(i);
      if (!isBreakingSpace(c) && c != _softHyphen && !_isMark(i)) return true;
    }
    return false;
  }

  /// Se a linha `[start, end)` separa uma nota da palavra dela, refaz a linha até a quebra anterior; devolve o fim dela,
  /// ou `null` se fica a do medidor.
  int? _keepNote(
    int piece,
    int index,
    int start,
    int end,
    double left,
    double width,
    TextStyleSpec Function(TextStyleSpec)? map,
  ) {
    final notes = _notesAt(end);
    if (notes == null || !mayTearNotes(text, end, notes)) return null;
    final cut = _cutKeepingNote(start, end, width, map);
    if (cut == null || cut.at == end) return null;
    _remount(
      piece,
      index,
      cut.info,
      start,
      cut.at,
      left,
      width,
      map,
      natural: cut.info.width + (cut.hyphen ?? 0),
      hyphenated: cut.hyphen != null,
    );
    return cut.at;
  }

  _Cut? _cutKeepingNote(
    int start,
    int end,
    double width,
    TextStyleSpec Function(TextStyleSpec)? map,
  ) {
    // O medidor diz onde quebraria se a nota fosse texto. Basta medir até o
    // fim da palavra.
    var to = end;
    while (to < n && to - end < _maxSpacedWord) {
      final c = text.codeUnitAt(to);
      if (c == 0x0A) break;
      to++;
      if (c == _space) break;
    }
    if (splitsGrapheme(text, to)) to = graphemeEnd(text, to);
    final joined = joinNotes(
      src.sub(start, to, map: map, align: TextAlignSpec.left),
    );
    // No máximo uma nova medida, com o espaço do hífen descontado.
    var limit = width;
    var retried = false;
    int at;
    while (true) {
      final m = measurer.layout(joined, limit);
      try {
        at = m.lineAt(0).end;
      } finally {
        m.dispose();
      }
      if (at >= joined.text.length) return null;
      final cutsHere =
          cutsWord(joined.text, at) || splitsGrapheme(joined.text, at);
      at += start;
      if (!_showsSomething(start, at) || _holdsOnlyOpening(start, at)) {
        // Só o recuo ou a pontuação que abre a palavra: ela fica na linha e é
        // partida antes da nota.
        at = math.max(at, end);
        break;
      }
      if (cutsHere || _tearsNote(at) || _cutsInlineSpace(at)) break;
      final cut = _cutAt(start, at, map);
      if (!_endsWithShy(at)) return cut;
      final hyphen = _hyphenWidth(_styleFor(at - 1, map));
      if (cut.info.width + hyphen <= width + _epsilon || retried) {
        return (at: at, info: cut.info, hyphen: hyphen);
      }
      retried = true;
      limit = _sanitize(width - hyphen);
    }
    // A palavra e a nota não cabem juntas numa linha: a palavra é partida.
    if (at < n && cutsWord(text, at) && overflow?.call(at) != null) {
      final cut = _chooseCut(start, at, width, map);
      if (cut != null) {
        if (!_tearsNote(cut.at)) return cut;
      } else if (!strandsLetter(text, start, at)) {
        return _cutWithin(start, at, width, map);
      }
    }
    return _cutBeforeNote(start, at, width, map);
  }

  /// Fim para a linha que começa em [start] e chega até a nota em [at], ou à
  /// palavra depois dela, sem separar as duas: o último espaço, ou uma sílaba
  /// da palavra antes da nota.
  _Cut? _cutBeforeNote(
    int start,
    int at,
    double width,
    TextStyleSpec Function(TextStyleSpec)? map,
  ) {
    final stop = math.max(start, at - _maxSpacedWord);
    for (var i = at; i > stop; i--) {
      if (text.codeUnitAt(i - 1) != _space) continue;
      if (_showsSomething(start, i)) return _cutAt(start, i, map);
      break;
    }
    for (var i = at; i > stop; i--) {
      if (text.codeUnitAt(i - 1) == _space) break;
      final notes = notesAt(text, i, src.kindAt);
      if (notes == null) continue;
      final from = notes.start;
      if (from <= start) break;
      final cut = _chooseCut(start, from, width, map, attached: true);
      // Uma linha só com U+00A0 ficaria vazia.
      if (cut != null &&
          cut.at < from &&
          !_tearsNote(cut.at) &&
          text.substring(start, cut.at).trim().isNotEmpty) {
        return cut;
      }
      i = from;
    }
    return null;
  }

  /// A linha `[start, end)` medida sozinha, sem limite de largura.
  LineInfo _measureLine(
    int start,
    int end,
    TextStyleSpec Function(TextStyleSpec)? map,
  ) {
    final m = measurer.layout(
      src.sub(start, end, map: map, align: TextAlignSpec.left),
      double.infinity,
    );
    try {
      return m.lineAt(0);
    } finally {
      m.dispose();
    }
  }

  bool _endsWithShy(int end) =>
      end > 0 && end < n && text.codeUnitAt(end - 1) == _softHyphen;

  /// `[start, end)` só tem U+00AD (e não é o fim do texto).
  bool _onlyShy(int start, int end) {
    if (end >= n || end <= start) return false;
    for (var k = start; k < end; k++) {
      if (text.codeUnitAt(k) != _softHyphen) return false;
    }
    return true;
  }

  /// Estilo, como desenhado, do caractere em [offset] (com o `::first-line`
  /// quando [map] é dado) — o mesmo da remontagem.
  TextStyleSpec _styleFor(
    int offset,
    TextStyleSpec Function(TextStyleSpec)? map,
  ) {
    final s = src.styleAt(offset);
    return map == null ? s : map(s);
  }

  void _push(LaidLine line) {
    lines.add(line);
    top = line.top + line.height;
    _hint = line.height;
  }

  void _plain(
    int piece,
    int index,
    LineInfo info,
    int sourceStart,
    int sourceEnd,
    double left,
    double width,
    bool unbounded,
  ) {
    _push(
      LaidLine(
        piece: piece,
        lineInPiece: index,
        sourceStart: sourceStart,
        sourceEnd: sourceEnd,
        top: top,
        height: info.height,
        baseline: top + info.baseline - info.top,
        left: left + (unbounded ? _alignOffset(width, info.width) : info.left),
        width: info.width,
      ),
    );
  }

  /// Remonta a linha `[sourceStart, sourceEnd)` da linha [index] do pedaço
  /// [piece] como um pedaço próprio: com `-` no lugar do U+00AD final
  /// ([hyphenated]) e, num bloco `justify`, com o `wordSpacing` que leva a
  /// largura [natural] até [width]. Com [shownEnd], só o texto até ele é
  /// desenhado.
  void _remount(
    int piece,
    int index,
    LineInfo info,
    int sourceStart,
    int sourceEnd,
    double left,
    double width,
    TextStyleSpec Function(TextStyleSpec)? map, {
    required double natural,
    required bool hyphenated,
    int? shownEnd,
  }) {
    // Sem os espaços finais (e sem o U+00AD de uma linha hifenizada; a
    // palavra partida por não caber não tem um, e o `-` leva o estilo da
    // última letra).
    final shy = hyphenated && _endsWithShy(sourceEnd);
    var contentEnd = shownEnd ?? (shy ? sourceEnd - 1 : sourceEnd);
    while (contentEnd > sourceStart &&
        text.codeUnitAt(contentEnd - 1) == _space) {
      contentEnd--;
    }
    var spaces = 0;
    for (var k = sourceStart; k < contentEnd; k++) {
      if (text.codeUnitAt(k) == _space) spaces++;
    }
    var wordSpacing = 0.0;
    // A última linha e a que acaba numa quebra forçada (com um espaço de
    // elemento pendurado) não são esticadas.
    final ends = sourceEnd >= n || text.codeUnitAt(sourceEnd - 1) == 0x0A;
    if (p.spec.align == TextAlignSpec.justify && spaces > 0 && !ends) {
      wordSpacing = math.max(0, (width - natural) / spaces);
    }
    // A linha remontada é um parágrafo bidi próprio: sem a marca, o fim
    // dela (o `-`, a pontuação final) seria resolvido contra o fim do
    // parágrafo (UAX #9, N1/N2) e não contra o texto que continua.
    final suffix = '${hyphenated ? '-' : ''}${_contextMark(contentEnd)}';
    final spec = src.sub(
      sourceStart,
      contentEnd,
      suffix: suffix.isEmpty ? null : suffix,
      suffixStyleAt: hyphenated && !shy ? contentEnd - 1 : null,
      wordSpacing: wordSpacing,
      map: map,
      align: TextAlignSpec.left,
    );
    final remounted = _add(measurer.layout(spec, double.infinity));
    final r = pieces[remounted].lineAt(0);
    _push(
      LaidLine(
        piece: piece,
        lineInPiece: index,
        sourceStart: sourceStart,
        sourceEnd: sourceEnd,
        top: top,
        height: info.height,
        baseline: top + info.baseline - info.top,
        left: left + _alignOffset(width, r.width),
        width: r.width,
        hyphenated: hyphenated,
        remountedPiece: remounted,
      ),
    );
  }

  /// Marca de direção que devolve a uma linha remontada o contexto que ela
  /// tem no parágrafo depois de [from] (o fim do conteúdo dela): U+200E
  /// (LRM) num parágrafo `rtl`, ou U+200F (RLM) num `ltr`, quando o
  /// primeiro caractere forte depois de [from] tem a direção oposta à do
  /// parágrafo — é o caso em que o `-` e a pontuação do fim da linha mudam
  /// de lado (N1: entre dois fortes iguais, o neutro fica com eles). Vazia
  /// quando o texto que segue tem a direção do parágrafo (o fim do
  /// parágrafo já resolve igual), quando não há forte depois ou quando um
  /// número vem antes (W2/W7 dependem do que o precede; fica como estava).
  String _contextMark(int from) {
    for (var k = from; k < n; k++) {
      var cp = text.codeUnitAt(k);
      if (cp >= 0xD800 && cp <= 0xDBFF && k + 1 < n) {
        // Par substituto: um ponto de código só (o baixo não é lido sozinho).
        cp =
            0x10000 + ((cp - 0xD800) << 10) + (text.codeUnitAt(k + 1) - 0xDC00);
        k++;
      }
      final strong = _strongClass(cp);
      if (strong == _Strong.neutral) continue;
      if (strong == _Strong.number) return '';
      final rtl = strong == _Strong.rtl;
      if (rtl == !_ltr) return '';
      return rtl ? '\u200F' : '\u200E';
    }
    return '';
  }

  /// A linha `[lineStart, lineEnd)` termina em U+00AD mas não cabe com o
  /// hífen: refeita em `width − hyphen`; devolve o fim da linha refeita.
  int _redo(
    int lineStart,
    int lineEnd,
    double left,
    double width,
    double hyphen,
    TextStyleSpec Function(TextStyleSpec)? map,
  ) {
    final spec = src.sub(lineStart, lineEnd, map: map);
    final m = measurer.layout(spec, _sanitize(width - hyphen));
    final piece = _add(m);
    final info = m.lineAt(0);
    final end = lineStart + info.end;
    if (_onlyShy(lineStart, end)) return _forceOne(lineStart);
    if (_noted) {
      final other = _keepNote(piece, 0, lineStart, end, left, width, map);
      if (other != null) return other;
    }
    if (_breaksInside(end)) {
      final other = _rebreak(piece, 0, lineStart, end, left, width, map);
      if (other != null) return other;
    }
    if (_endsWithShy(end)) {
      // Raro (estilos diferentes no fim): o hífen vale mesmo passando.
      final h = _hyphenWidth(_styleFor(end - 1, map));
      _remount(
        piece,
        0,
        info,
        lineStart,
        end,
        left,
        width,
        map,
        natural: info.width + h,
        hyphenated: true,
      );
    } else if (p.spec.align == TextAlignSpec.justify && end < n) {
      // O pedaço foi medido mais estreito: remonta para chegar à borda.
      _remount(
        piece,
        0,
        info,
        lineStart,
        end,
        left,
        width,
        map,
        natural: info.width,
        hyphenated: false,
      );
    } else {
      _push(
        LaidLine(
          piece: piece,
          lineInPiece: 0,
          sourceStart: lineStart,
          sourceEnd: end,
          top: top,
          height: info.height,
          baseline: top + info.baseline - info.top,
          left: left + _alignOffset(width, info.width),
          width: info.width,
        ),
      );
    }
    return end;
  }

  /// Salvaguarda: o medidor não avançou (ou deu uma linha só com U+00AD);
  /// aceita os U+00AD iniciais e um caractere (o grafema inteiro) como linha
  /// própria.
  int _forceOne(int start) {
    var end = start;
    while (end < n - 1 && text.codeUnitAt(end) == _softHyphen) {
      end++;
    }
    end = graphemeEnd(text, end);
    final slot = _slot(top, _hint);
    final m = measurer.layout(
      src.sub(start, end, align: TextAlignSpec.left),
      double.infinity,
    );
    final piece = _add(m);
    final info = m.lineAt(0);
    final width = slot.width;
    _push(
      LaidLine(
        piece: piece,
        lineInPiece: 0,
        sourceStart: start,
        sourceEnd: end,
        top: top,
        height: info.height,
        baseline: top + info.baseline - info.top,
        left: slot.left + _alignOffset(width, info.width),
        width: info.width,
      ),
    );
    return end;
  }
}
