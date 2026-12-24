/// Parágrafo de layout (spec §8.3): de um [InlineContentBox] (Task 3) com
/// os estilos do SP4, monta o [ParagraphSpec] que o medidor mede — trechos
/// com estilo, recuo da primeira linha, `vertical-align`, ruby, caixas
/// atômicas e hifenização inserida — e o [SourceMap] que liga cada posição
/// do texto ao nó da `DocumentTree`.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/layout_style.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/domain/computed_style.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/properties.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';
import 'package:galley/src/features/style/domain/value_computer.dart'
    show ValueComputer;

/// Fontes do leitor para o layout.
///
/// As famílias calculadas já vêm do SP4 com os nomes internos do livro e as
/// genéricas mapeadas pelas preferências (`ReaderPreferences.
/// genericFamilies`, F-13): aqui só se **acrescentam** as famílias de
/// reserva ([fallbackFamilies]) no fim, para glifos que faltem.
final class FontContext {
  /// Contexto com [fallbackFamilies] em ordem de preferência.
  const FontContext({this.fallbackFamilies = const []});

  /// Famílias de reserva, acrescentadas no fim de toda lista.
  final List<String> fallbackFamilies;

  /// Nomes das famílias de [families] (genéricas pelo nome, `serif`...)
  /// seguidos de [fallbackFamilies], sem repetir nomes.
  List<String> familiesFor(CssFontFamilies families) {
    final out = <String>[];
    for (final f in families.families) {
      if (!out.contains(f.name)) out.add(f.name);
    }
    for (final f in fallbackFamilies) {
      if (!out.contains(f)) out.add(f);
    }
    return List.unmodifiable(out);
  }

  @override
  bool operator ==(Object other) {
    if (other is! FontContext) return false;
    final a = other.fallbackFamilies;
    if (a.length != fallbackFamilies.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != fallbackFamilies[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(fallbackFamilies);
}

/// Ligação entre o texto de um [InlineParagraph] e a `DocumentTree`.
///
/// Os U+00AD inseridos pela hifenização, o U+FFFC do recuo, o espaço de um
/// elemento em linha ([kInlineSpace]) e o texto gerado (`::before`/`::after`)
/// não vêm do documento: valem como o caractere seguinte que vem. O U+FFFC
/// de ruby, `vertical-align` ou caixa atômica vale como o elemento (deslocamento 0); a quebra `<br>`, como o `br`
/// (deslocamento 0, com o fim no nó seguinte, como os outros elementos).
///
/// As posições de origem crescem em ordem de documento ao longo do texto
/// (nó em pré-ordem, depois deslocamento), o que permite [offsetOf] por
/// busca binária.
final class SourceMap {
  SourceMap._(
    this._ignored,
    this._pieceLogical,
    this._pieceNode,
    this._pieceStart,
    this._pieceFixed,
    this._pieceEnd,
    this._logicalCount,
    this._length,
    this._fallbackNode,
  );

  /// Posições (no texto do parágrafo) que não vêm do documento, crescentes.
  final Int32List _ignored;

  /// Trechos contíguos: início lógico (contando só os caracteres que vêm do
  /// documento), nó, deslocamento no nó e se todo o trecho vale o mesmo
  /// deslocamento (`1`, para elemento ou expansão de `text-transform`).
  final Int32List _pieceLogical;
  final Int32List _pieceNode;
  final Int32List _pieceStart;
  final Uint8List _pieceFixed;

  /// Primeiro nó depois da subárvore do elemento de um U+FFFC (−1 nos
  /// demais trechos).
  final Int32List _pieceEnd;
  final int _logicalCount;

  /// Comprimento do texto do parágrafo.
  final int _length;

  /// Nó de um parágrafo sem nenhum caractere do documento (o bloco).
  final int _fallbackNode;

  /// Mapa de um texto que é, caractere a caractere, o do nó de texto
  /// [node] a partir do deslocamento 0, com [length] unidades (o layout
  /// simples do paginador).
  factory SourceMap.textNode(int node, int length) => SourceMap._(
    Int32List(0),
    Int32List.fromList(length > 0 ? const [0] : const []),
    Int32List.fromList(length > 0 ? [node] : const []),
    Int32List.fromList(length > 0 ? const [0] : const []),
    Uint8List.fromList(length > 0 ? const [0] : const []),
    Int32List.fromList(length > 0 ? const [-1] : const []),
    length,
    length,
    node,
  );

  /// Comprimento do texto do parágrafo que o mapa liga.
  int get length => _length;

  /// Bytes dos arranjos do mapa (o que uma página que o guarda retém além
  /// do objeto; contador de memória do SP7).
  int get retainedBytes =>
      _ignored.lengthInBytes +
      _pieceLogical.lengthInBytes +
      _pieceNode.lengthInBytes +
      _pieceStart.lengthInBytes +
      _pieceFixed.lengthInBytes +
      _pieceEnd.lengthInBytes;

  /// Nó da `DocumentTree` do caractere em [offset] (texto, ou o elemento de
  /// um U+FFFC / `br`).
  int nodeAt(int offset) {
    final piece = _pieceAt(offset);
    return piece < 0 ? _fallbackNode : _pieceNode[piece];
  }

  /// `true` se o caractere em [offset] vem do documento (não é U+00AD
  /// inserido pela hifenização, U+FFFC do recuo nem texto gerado).
  bool fromDocument(int offset) {
    if (offset < 0 || offset >= _length || _logicalCount == 0) return false;
    final k = _lowerBound(_ignored, offset);
    return k >= _ignored.length || _ignored[k] != offset;
  }

  /// Deslocamento, no texto do nó [nodeAt], do caractere em [offset].
  int nodeOffsetAt(int offset) {
    final logical = _logicalAt(offset);
    if (logical < 0) return 0;
    final piece = _pieceOfLogical(logical);
    if (_pieceFixed[piece] != 0) return _pieceStart[piece];
    return _pieceStart[piece] + logical - _pieceLogical[piece];
  }

  /// Posição de origem logo depois do caractere em [offset] (o fim,
  /// excluído, de uma faixa que o inclui): no texto, o caractere seguinte
  /// do nó; num U+FFFC de elemento ou num `br`, o primeiro nó depois da
  /// subárvore (deslocamento 0); numa expansão, o deslocamento seguinte.
  ({int node, int offset}) sourceEndAt(int offset) {
    final logical = _logicalAt(offset);
    if (logical < 0) return (node: _fallbackNode, offset: 0);
    final piece = _pieceOfLogical(logical);
    final end = _pieceEnd[piece];
    if (end >= 0) return (node: end, offset: 0);
    final node = _pieceNode[piece];
    if (_pieceFixed[piece] != 0) {
      return (node: node, offset: _pieceStart[piece] + 1);
    }
    return (
      node: node,
      offset: _pieceStart[piece] + logical - _pieceLogical[piece] + 1,
    );
  }

  /// Posição no texto do parágrafo da posição de origem ([node],
  /// [nodeOffset]): o **próximo ponto visível** — o primeiro caractere que
  /// vem de uma posição a partir dela. Uma âncora vazia, um nó oculto
  /// (`display: none`) ou um espaço colapsado caem no caractere seguinte;
  /// dentro de um ruby, `sup` ou caixa atômica, no U+FFFC dele; depois de
  /// tudo, o fim do texto. Num elemento (U+FFFC ou `br`), todo
  /// deslocamento vale o 0.
  int offsetOf(int node, int nodeOffset) {
    final n = _pieceNode.length;
    var lo = 0;
    var hi = n;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      final pn = _pieceNode[mid];
      final before =
          pn < node || (pn == node && _pieceStart[mid] <= nodeOffset);
      if (before) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final piece = lo - 1;
    if (piece >= 0) {
      final start = _pieceLogical[piece];
      final pieceStart = _pieceStart[piece];
      if (_pieceFixed[piece] != 0) {
        final end = _pieceEnd[piece];
        final covers = end >= 0
            ? node < end
            : _pieceNode[piece] == node && nodeOffset == pieceStart;
        if (covers) return _paragraphOffsetOf(start);
      } else if (_pieceNode[piece] == node) {
        final length =
            (piece + 1 < n ? _pieceLogical[piece + 1] : _logicalCount) - start;
        if (nodeOffset - pieceStart < length) {
          return _paragraphOffsetOf(start + nodeOffset - pieceStart);
        }
      }
    }
    // Próximo trecho visível.
    if (piece + 1 >= n) return _length;
    return _paragraphOffsetOf(_pieceLogical[piece + 1]);
  }

  /// Os trechos contíguos de nó dos caracteres que vêm do documento em
  /// `[from, to]` ([from] e [to] vêm do documento, `from ≤ to`): chama
  /// [emit] com o nó, o deslocamento inicial e o final (excluído) no nó e a
  /// posição no texto do primeiro caractere de cada trecho.
  ///
  /// Um trecho novo a cada troca de nó e a cada salto no texto do nó; uma
  /// expansão (trecho de deslocamento fixo) repete o deslocamento e não
  /// parte o trecho. É o mesmo que percorrer caractere a caractere com
  /// [nodeAt] e [nodeOffsetAt], mas por trecho do mapa: cada caractere de
  /// um trecho não fixo é o seguinte do nó, então só o primeiro de cada
  /// trecho pode abrir outro.
  void forEachRun(
    int from,
    int to,
    void Function(int node, int start, int end, int at) emit,
  ) {
    final first = _logicalAt(from);
    final last = _logicalAt(to);
    final pieces = _pieceLogical.length;
    var piece = _pieceOfLogical(first);
    var node = _pieceNode[piece];
    var start = _pieceFixed[piece] != 0
        ? _pieceStart[piece]
        : _pieceStart[piece] + first - _pieceLogical[piece];
    var end = start;
    var at = from;
    var logical = first;
    while (logical <= last) {
      final next = piece + 1 < pieces
          ? _pieceLogical[piece + 1]
          : _logicalCount;
      if (next <= logical) {
        piece++;
        continue;
      }
      final b = math.min(last, next - 1);
      final n = _pieceNode[piece];
      final fixed = _pieceFixed[piece] != 0;
      final off = fixed
          ? _pieceStart[piece]
          : _pieceStart[piece] + logical - _pieceLogical[piece];
      if (n != node || off > end) {
        emit(node, start, math.max(start, end), at);
        node = n;
        start = off;
        end = off + 1;
        at = _paragraphOffsetOf(logical);
      } else if (off + 1 > end) {
        end = off + 1;
      }
      final lastOff = fixed ? off : off + b - logical;
      if (lastOff + 1 > end) end = lastOff + 1;
      logical = b + 1;
      piece++;
    }
    emit(node, start, math.max(start, end), at);
  }

  int _logicalAt(int offset) {
    if (_logicalCount == 0) return -1;
    final logical = offset - _lowerBound(_ignored, offset);
    return logical.clamp(0, _logicalCount - 1);
  }

  int _pieceAt(int offset) {
    final logical = _logicalAt(offset);
    return logical < 0 ? -1 : _pieceOfLogical(logical);
  }

  int _pieceOfLogical(int logical) {
    var lo = 0;
    var hi = _pieceLogical.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_pieceLogical[mid] <= logical) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo - 1;
  }

  /// Posição no texto do [logical]-ésimo caractere que vem do documento.
  int _paragraphOffsetOf(int logical) {
    // `_ignored[k] − k` é não decrescente: conta os ignorados antes dele.
    var lo = 0;
    var hi = _ignored.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_ignored[mid] - mid <= logical) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return logical + lo;
  }

  static int _lowerBound(Int32List list, int value) {
    var lo = 0;
    var hi = list.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (list[mid] < value) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }
}

/// Base e anotação de um ruby, já como parágrafos (medidos em linha única),
/// e a ligação do texto da base com o documento (a anotação é texto gerado).
typedef RubyText = ({
  ParagraphSpec base,
  SourceMap baseSource,
  ParagraphSpec annotation,
});

/// Tamanho de uma caixa atômica em linha (imagem, `inline-block`), dado
/// pelo chamador; [baseline] é a distância do topo à linha de base.
typedef AtomicSize = ({double width, double height, double baseline}) Function(
  AtomicSegment segment,
);

/// Parágrafo de layout pronto para medir.
///
/// Cada U+FFFC de [spec] tem um placeholder; o `ref` dele aponta para:
/// [atomics] (`image`/`inlineBlock`), [rubies] e [rubyTexts] (`ruby`) ou
/// [shifted] (`verticalAlign`); os do recuo e do espaço em linha são −1.
final class InlineParagraph {
  /// Cria o parágrafo; use [buildInlineParagraph].
  InlineParagraph({
    required this.spec,
    required this.source,
    required this.atomics,
    required this.rubies,
    required this.rubyTexts,
    required this.shifted,
    required this.shiftedSources,
    required this.indent,
    this.firstLineStyle,
    this.noWrap = false,
  });

  /// O parágrafo a medir.
  final ParagraphSpec spec;

  /// Texto do [spec] ↔ posições do documento.
  final SourceMap source;

  /// Caixas atômicas em linha, na ordem dos placeholders delas.
  final List<AtomicSegment> atomics;

  /// Rubis, na ordem dos placeholders deles.
  final List<RubySegment> rubies;

  /// Base e anotação de cada ruby (paralelo a [rubies]), para a pintura.
  final List<RubyText> rubyTexts;

  /// Trechos com `vertical-align` deslocado (`super`, `sub`, comprimento),
  /// cada um um parágrafo de uma linha pintado dentro do seu placeholder.
  final List<ParagraphSpec> shifted;

  /// Ligação do texto de cada trecho de [shifted] com o documento
  /// (paralelo a ele).
  final List<SourceMap> shiftedSources;

  /// Deslocamento que o bloco aplica à primeira linha: o `text-indent`
  /// **negativo** (o positivo já está no placeholder `indent`); 0 sem recuo
  /// negativo.
  final double indent;

  /// Estilo do `::first-line` do bloco, para a primeira linha (Task 6);
  /// `null` sem pseudo-elemento ou se a caixa não abre o bloco.
  final TextStyleSpec? firstLineStyle;

  /// O mesmo parágrafo quebrando linhas ([noWrap] falso): o layout de
  /// blocos não deixa a linha passar da área (o texto não pode sair da
  /// página); [noWrap] segue valendo para as larguras intrínsecas.
  ///
  /// Os U+00A0 em [spaces] (os que eram espaço no documento — `nowrap` e
  /// `pre` trocam o espaço por U+00A0) voltam a ser espaço: a linha quebra
  /// primeiro neles (como `pre-wrap`) e, no meio de uma palavra, só quando
  /// ela sozinha não cabe. Um U+00A0 do próprio documento segue inquebrável.
  InlineParagraph wrapping(bool Function(int offset) spaces) {
    final text = spec.text;
    final units = text.codeUnits.toList();
    var changed = false;
    for (var i = 0; i < units.length; i++) {
      if (units[i] == _nbsp && spaces(i)) {
        units[i] = _space;
        changed = true;
      }
    }
    final s = !changed
        ? spec
        : ParagraphSpec(
            text: String.fromCharCodes(units),
            runs: spec.runs,
            placeholders: spec.placeholders,
            direction: spec.direction,
            align: spec.align,
            baseStyle: spec.baseStyle,
          );
    return InlineParagraph(
      spec: s,
      source: source,
      atomics: atomics,
      rubies: rubies,
      rubyTexts: rubyTexts,
      shifted: shifted,
      shiftedSources: shiftedSources,
      indent: indent,
      firstLineStyle: firstLineStyle,
    );
  }

  /// O mesmo parágrafo com o recuo positivo da primeira linha (o
  /// placeholder `indent`) de no máximo [max] px; ele mesmo se já cabe.
  InlineParagraph withPositiveIndentAtMost(double max) {
    final ps = spec.placeholders;
    final i = ps.indexWhere((p) => p.kind == PlaceholderKind.indent);
    if (i < 0 || ps[i].width <= max) return this;
    final old = ps[i];
    final list = [...ps];
    list[i] = PlaceholderSpec(
      width: max < 0 ? 0 : max,
      height: old.height,
      baselineOffset: old.baselineOffset,
      kind: old.kind,
      ref: old.ref,
    );
    return InlineParagraph(
      spec: ParagraphSpec(
        text: spec.text,
        runs: spec.runs,
        placeholders: List.unmodifiable(list),
        direction: spec.direction,
        align: spec.align,
        baseStyle: spec.baseStyle,
      ),
      source: source,
      atomics: atomics,
      rubies: rubies,
      rubyTexts: rubyTexts,
      shifted: shifted,
      shiftedSources: shiftedSources,
      indent: indent,
      firstLineStyle: firstLineStyle,
      noWrap: noWrap,
    );
  }

  /// O mesmo parágrafo com o recuo negativo da primeira linha [indent]
  /// (limitado pelo layout à área de conteúdo).
  InlineParagraph withIndent(double indent) => InlineParagraph(
    spec: spec,
    source: source,
    atomics: atomics,
    rubies: rubies,
    rubyTexts: rubyTexts,
    shifted: shifted,
    shiftedSources: shiftedSources,
    indent: indent,
    firstLineStyle: firstLineStyle,
    noWrap: noWrap,
  );

  /// O bloco não quebra linhas sozinho (`white-space: nowrap` ou `pre`):
  /// só as quebras forçadas valem; o layout de linhas mede sem limite de
  /// largura (o conteúdo que passa do slot é cortado pelo clip da página).
  final bool noWrap;
}

/// O `vertical-align` de [style] desloca o trecho em linha (`super`, `sub`
/// ou comprimento): ele vira um [PlaceholderKind.verticalAlign].
bool shiftsInline(ComputedStyle style) {
  final v = style[PropertyId.verticalAlign];
  if (v is CssKeyword) {
    return v.id == CssKeywords.superKeyword || v.id == CssKeywords.sub;
  }
  return v is CssLength;
}

/// Monta o parágrafo de layout de [box] com os estilos de [styled] sobre
/// [tree].
///
/// - `white-space`: `normal`/`nowrap`/`pre-line` colapsam espaço (tab e LF
///   viram espaço, exceto o LF de `pre-line`; sequências viram um; espaço
///   no início e no fim do bloco, e em volta de quebras, some; espaço
///   depois de espaço entre trechos some); `pre`/`pre-wrap`/`break-spaces`
///   mantêm tudo; `nowrap`/`pre` trocam o espaço por U+00A0. `<br>` → `\n`.
///   `text-transform` é aplicado aqui.
/// - Recuo (`text-indent`, % de [containingWidth]) só se a caixa abre o
///   bloco: U+FFFC inicial com placeholder `indent`; negativo → largura 0 e
///   [InlineParagraph.indent] negativo.
/// - `vertical-align: super`/`sub`/comprimento: o trecho é medido à parte
///   (largura e altura de uma linha) e embutido como placeholder
///   `verticalAlign` com a base a `ascent + fs/3`, `ascent − fs/5` ou
///   `ascent + valor` (fs = tamanho da fonte do pai); `top`, `middle`,
///   `bottom` e `text-*` valem como `baseline`. Dentro do trecho, outro
///   deslocamento vale como `baseline`.
/// - `padding` e `margin` laterais de elemento em linha: espaço no começo e no
///   fim do elemento ([kInlineSpace]), nunca em cada linha.
///   O do começo que passa de metade de [columnWidth] (a coluna de texto da
///   página; [containingWidth], se ausente) é descartado.
/// - Ruby: placeholder com `max(base, anotação)` de largura, a soma das
///   alturas e a base a `altura da anotação + ascent da base`.
/// - Caixas atômicas: placeholder com o tamanho de [atomicSize] (0×0 sem
///   ele).
/// - Hifenização: com `hyphens: auto`, U+00AD inseridos por trecho de texto
///   pelo hifenizador do idioma do elemento (`xml:lang`/`lang` mais
///   próximo; senão [bookLanguage]; sem idioma, nada) vindo de
///   [hyphenation] (sem ele, `auto` vale como `manual`); `none` tira os
///   U+00AD do texto. Não hifeniza texto que não quebra (`nowrap`, `pre`).
///   A palavra que não cabe na linha é partida depois, no layout de linhas
///   (`overflow` de `layoutParagraph`), com qualquer `hyphens`.
///
/// `vw`/`vh` (também dentro de `calc()`) em `text-indent`,
/// `letter-spacing`, `word-spacing` e `vertical-align` são sobre
/// [viewportWidth] × [viewportHeight] — as mesmas bases do SP4 (a página
/// do `StyleEnvironment`).
///
/// Um U+FFFC do próprio texto do livro (ou de texto gerado) vira U+FFFD:
/// no texto do parágrafo, todo U+FFFC é um placeholder.
///
/// Uma quebra forçada no fim da caixa (`<br>` final, `\n` final de `pre`)
/// só termina a linha corrente, sem linha vazia (como no navegador); duas
/// seguidas geram uma linha vazia.
///
/// Simplificações: a decoração de texto se propaga só dos elementos em
/// linha abertos na caixa (e do bloco); `%` de `word-spacing` é sobre 1/4
/// em (a largura típica do espaço).
InlineParagraph buildInlineParagraph(
  InlineContentBox box,
  StyledDocument styled,
  DocumentTree tree, {
  required double containingWidth,
  double? columnWidth,
  required double viewportWidth,
  required double viewportHeight,
  required FontContext fonts,
  required TextMeasurer measurer,
  String? bookLanguage,
  HyphenationContext? hyphenation,
  required DiagnosticSink sink,
  AtomicSize? atomicSize,
  void Function(int node)? onLimited,
}) {
  final ctx = _Context(
    tree: tree,
    styled: styled,
    fonts: fonts,
    measurer: measurer,
    bookLanguage: bookLanguage,
    hyphenation: hyphenation,
    sink: sink,
    atomicSize: atomicSize,
    blockNode: box.node,
    containingWidth: containingWidth,
    columnWidth: columnWidth ?? containingWidth,
    viewportWidth: viewportWidth,
    viewportHeight: viewportHeight,
  );
  var paragraph = ctx.build(box, containingWidth);
  if (ctx.mixesStarts) {
    // Um espaço de começo largo demais derruba os do parágrafo inteiro, já
    // escritos ou não: senão os versos de uma estrofe alternam de lado.
    paragraph = (ctx..restartWithoutStarts()).build(box, containingWidth);
  }
  if (ctx.spacingLimited) onLimited?.call(box.node);
  return paragraph;
}

/// Menor `letter-spacing`, em em (Ruling T17b): heurística — sem as
/// métricas dos glifos não dá para garantir avanço ≥ 0 em cada glifo; −0,4
/// em mantém os títulos apertados reais (−0,3 em, Ruling T17c: nada muda
/// em conteúdo normal) e impede o caso extremo (−100 px) de levar a linha
/// a largura negativa. Registrado em docs/PENDENCIAS.md.
const double kMinLetterSpacingEm = -0.4;

/// Avanço suposto do espaço, em em, para limitar o `word-spacing`: espaço
/// + `letter-spacing` + `word-spacing` nunca abaixo de 0 (Ruling T17b).
const double kSpaceAdvanceEm = 0.25;

// ------------------------------------------------------------------ interno

const int _space = 0x20;
const int _tab = 0x09;
const int _lf = 0x0A;
const int _cr = 0x0D;
const int _ff = 0x0C;
const int _nbsp = 0xA0;
const int _shy = 0x00AD;
const int _objectReplacement = 0xFFFC;

/// U+FFFD: substitui um U+FFFC que vem do texto do livro.
const int _replacement = 0xFFFD;

/// Estado compartilhado por um parágrafo e os seus sub-parágrafos (ruby,
/// `vertical-align`).
final class _Context {
  _Context({
    required this.tree,
    required this.styled,
    required this.fonts,
    required this.measurer,
    required this.bookLanguage,
    required this.hyphenation,
    required this.sink,
    required this.atomicSize,
    required this.blockNode,
    required this.containingWidth,
    required this.columnWidth,
    required this.viewportWidth,
    required this.viewportHeight,
  }) : blockStyleIndex = _styleIndexOf(styled, blockNode),
       _xmlLang = tree.names.lookup(Namespaces.xml, 'lang'),
       _htmlLang = tree.names.lookup(Namespaces.none, 'lang');

  final DocumentTree tree;
  final StyledDocument styled;
  final FontContext fonts;
  final TextMeasurer measurer;
  final String? bookLanguage;
  final HyphenationContext? hyphenation;
  final DiagnosticSink sink;
  final AtomicSize? atomicSize;

  /// Elemento do bloco.
  final int blockNode;

  /// Largura do bloco que contém o parágrafo (0 ao medir as intrínsecas).
  final double containingWidth;

  /// Largura da coluna de texto da página.
  final double columnWidth;

  /// Base de `vw` (a mesma do SP4: a largura da página do
  /// `StyleEnvironment`).
  final double viewportWidth;

  /// Base de `vh`.
  final double viewportHeight;

  /// [v] em px (`%` sobre [percentBase], `vw`/`vh` sobre a página); 0 se
  /// não for comprimento ou não for finito.
  double length(CssValue v, double percentBase) {
    final px = resolveLength(
      v,
      percentBase: percentBase,
      viewportWidth: viewportWidth,
      viewportHeight: viewportHeight,
    );
    return px.isFinite ? px : 0;
  }

  /// O espaço [width] no começo da linha ou no meio dela, somados os
  /// elementos aninhados, foi pensado para uma página mais larga: passa de
  /// metade da coluna, ou não cabe no bloco (uma célula estreita). É
  /// descartado inteiro (uma parte dele só estreitaria o texto), com os
  /// outros do parágrafo.
  bool dropsInlineSpace(double width) =>
      _marks & _dropsStarts != 0 ||
      width > columnWidth / 2 + 1e-6 ||
      (_hasColumn && width >= containingWidth);

  /// O maior espaço no fim de um elemento em linha: a largura do bloco, que
  /// só faz o que vem depois começar na linha seguinte (metade da página, ao
  /// medir as larguras intrínsecas).
  double get maxInlineEndSpace =>
      _hasColumn ? containingWidth : math.max(0, viewportWidth) / 2;

  bool get _hasColumn => containingWidth > 0 && containingWidth.isFinite;

  /// O parágrafo é da direita para a esquerda.
  bool get rtl => _direction(styleAt(blockStyleIndex)) == TextDirectionSpec.rtl;

  /// `padding` + `margin` do começo ([end] falso) ou do fim de um elemento em
  /// linha com o estilo [s], em px: o lado vem da direção do próprio
  /// elemento. Nunca negativo (a `margin` negativa só desconta do `padding`)
  /// nem, no fim, maior que [maxInlineEndSpace].
  double inlineSpace(ComputedStyle s, {required bool end}) {
    final left = end == (_direction(s) == TextDirectionSpec.rtl);
    final padding = s[left ? PropertyId.paddingLeft : PropertyId.paddingRight];
    final margin = s[left ? PropertyId.marginLeft : PropertyId.marginRight];
    final space =
        math.max(0.0, length(padding, containingWidth)) +
        length(margin, containingWidth);
    if (!end || space <= maxInlineEndSpace) return math.max(0, space);
    _marks |= _limited;
    return maxInlineEndSpace;
  }

  /// Estilo do bloco ou −1 (vale o estilo inicial).
  final int blockStyleIndex;

  final int? _xmlLang;
  final int? _htmlLang;

  /// Algum `letter-spacing`/`word-spacing` negativo, ou espaço lateral de
  /// elemento em linha maior que o limite, foi reduzido ou descartado.
  bool get spacingLimited => _marks & _limited != 0;

  /// Um campo só para as quatro marcas: há um contexto por parágrafo, e o
  /// de uma tabela grande tem dezenas de milhares.
  int _marks = 0;
  static const int _limited = 1;

  /// Algum espaço de começo ficou.
  static const int _keptStart = 2;

  /// Algum espaço de começo foi descartado.
  static const int _droppedStart = 4;

  /// Descarta todo espaço de começo ([dropsInlineSpace]).
  static const int _dropsStarts = 8;

  /// Espaços de começo mantidos e descartados no mesmo parágrafo.
  bool get mixesStarts =>
      _marks & (_keptStart | _droppedStart) == _keptStart | _droppedStart;

  // Vazias em quase todo parágrafo: só são criadas com [_append].
  List<AtomicSegment> atomics = const [];
  List<RubySegment> rubies = const [];
  List<RubyText> rubyTexts = const [];
  List<ParagraphSpec> shifted = const [];
  List<SourceMap> shiftedSources = const [];

  static List<T> _append<T>(List<T> list, T item) =>
      list.isEmpty ? [item] : (list..add(item));

  static List<T> _frozen<T>(List<T> list) =>
      list.isEmpty ? const [] : List.unmodifiable(list);

  /// Esquece o que [build] juntou, para montar o parágrafo de novo sem os
  /// espaços de começo ([_dropsStarts]).
  void restartWithoutStarts() {
    _marks = _limited | _dropsStarts;
    atomics = const [];
    rubies = const [];
    rubyTexts = const [];
    shifted = const [];
    shiftedSources = const [];
  }

  final Map<int, String?> _declaredLang = {};
  final Map<(int, int, String?), TextStyleSpec> _specs = {};

  static ComputedStyle? _initial;

  static int _styleIndexOf(StyledDocument styled, int node) {
    if (node < 0 || node >= styled.elementStyles.length) return -1;
    return styled.elementStyles[node];
  }

  ComputedStyle styleAt(int index) {
    if (index >= 0) return styled.styles[index];
    if (blockStyleIndex >= 0) return styled.styles[blockStyleIndex];
    return _initial ??= ComputedStyle(ValueComputer.initialValues);
  }

  /// `xml:lang`/`lang` declarado no elemento mais próximo (aparado; `''` =
  /// idioma desconhecido declarado), ou `null` sem declaração. Guarda o
  /// resultado em todo o caminho percorrido: custo amortizado linear.
  String? _declared(int element) {
    final path = <int>[];
    String? found;
    for (
      var n = element;
      n >= 0 && tree.kindOf(n) == NodeKind.element;
      n = tree.parentOf(n)
    ) {
      if (_declaredLang.containsKey(n)) {
        found = _declaredLang[n];
        break;
      }
      path.add(n);
      final xml = _xmlLang;
      final html = _htmlLang;
      final value =
          (xml == null ? null : tree.attributeById(n, xml)) ??
          (html == null ? null : tree.attributeById(n, html));
      if (value != null) {
        found = value.trim();
        break;
      }
    }
    for (final n in path) {
      _declaredLang[n] = found;
    }
    return found;
  }

  /// Idioma efetivo de [element]: o declarado; sem declaração, o do livro;
  /// `lang=""` → nenhum.
  String? languageOf(int element) {
    final declared = element < 0 ? null : _declared(element);
    if (declared == null) return bookLanguage;
    return declared.isEmpty ? null : declared;
  }

  /// Estilo de medição do estilo [styleIndex] (−1 = o do bloco), com a
  /// referência a ele (`styleRef`) para a cor (N1).
  TextStyleSpec specOf(int styleIndex, int decoration, String? lang) {
    final key = (styleIndex, decoration, lang);
    return _specs[key] ??= _buildSpec(
      styleAt(styleIndex),
      styleIndex >= 0 ? styleIndex : blockStyleIndex,
      decoration,
      lang,
    );
  }

  TextStyleSpec _buildSpec(
    ComputedStyle s,
    int styleRef,
    int decoration,
    String? lang,
  ) {
    final fontSize = _px(s[PropertyId.fontSize]);
    final weight = s[PropertyId.fontWeight];
    final style = _keyword(s[PropertyId.fontStyle]);
    final lineHeight = s[PropertyId.lineHeight];
    // Espaçamentos negativos limitados: nenhum avanço de glifo ou de espaço
    // abaixo de 0 (senão a linha teria largura negativa e o texto sairia da
    // caixa dela — Ruling T17b).
    final size = fontSize.isFinite && fontSize > 0 ? fontSize : 0.0;
    var letterSpacing = length(s[PropertyId.letterSpacing], fontSize);
    final minLetter = kMinLetterSpacingEm * size;
    if (letterSpacing < minLetter) {
      letterSpacing = minLetter;
      _marks |= _limited;
    }
    var wordSpacing = length(s[PropertyId.wordSpacing], fontSize / 4);
    final minWord = math.min(0.0, -(kSpaceAdvanceEm * size + letterSpacing));
    if (wordSpacing < minWord) {
      wordSpacing = minWord;
      _marks |= _limited;
    }
    return TextStyleSpec(
      fontFamilies: fonts.familiesFor(
        s[PropertyId.fontFamily] as CssFontFamilies,
      ),
      fontSize: fontSize,
      fontWeight: switch (weight) {
        CssNumber(:final value) => value.round().clamp(1, 1000),
        CssKeyword(id: CssKeywords.bold) => 700,
        _ => 400,
      },
      italic: style == CssKeywords.italic || style == CssKeywords.oblique,
      letterSpacing: letterSpacing,
      wordSpacing: wordSpacing,
      lineHeight: switch (lineHeight) {
        CssNumber(:final value) => value,
        CssLength(:final px) when fontSize > 0 => px / fontSize,
        _ => null,
      },
      decorationLines: decoration,
      decorationStyle: _keyword(s[PropertyId.textDecorationStyle]),
      styleRef: styleRef,
      fontFeatures: _features(s),
      locale: lang,
    );
  }

  // ------------------------------------------------------------ montagem

  InlineParagraph build(InlineContentBox box, double containingWidth) {
    final block = styleAt(blockStyleIndex);
    final blockLang = languageOf(box.node);
    final blockDeco = _decorationOf(block);
    final baseStyle = specOf(blockStyleIndex, blockDeco, blockLang);
    final sink = _TextSink(track: true);

    var indent = 0.0;
    if (box.startsBlock) {
      final v = length(block[PropertyId.textIndent], containingWidth);
      if (v != 0) {
        sink
          ..unit(_objectReplacement, baseStyle)
          ..ignore()
          ..placeholders.add(
            PlaceholderSpec(
              width: v > 0 ? v : 0,
              height: 0,
              baselineOffset: 0,
              kind: PlaceholderKind.indent,
            ),
          );
        if (v < 0) indent = v;
      }
    }

    _Flow(this, sink, blockStyleIndex, blockDeco, box.node)
      ..run(box.segments, 0, box.segments.length, allowShift: true)
      ..finish();
    sink.dropTrailingLineFeed();

    final firstLineIndex = box.startsBlock ? box.firstLineStyle : null;
    return InlineParagraph(
      spec: sink.toSpec(
        direction: _direction(block),
        align: _align(block, box.node),
        baseStyle: baseStyle,
      ),
      source: sink.toSourceMap(box.node),
      atomics: _frozen(atomics),
      rubies: _frozen(rubies),
      rubyTexts: _frozen(rubyTexts),
      shifted: _frozen(shifted),
      shiftedSources: _frozen(shiftedSources),
      indent: indent,
      firstLineStyle: firstLineIndex == null
          ? null
          : specOf(firstLineIndex, blockDeco, blockLang),
      noWrap: switch (_keyword(block[PropertyId.whiteSpace])) {
        CssKeywords.nowrap || CssKeywords.pre => true,
        _ => false,
      },
    );
  }

  TextAlignSpec _align(ComputedStyle block, int node) {
    var id = _keyword(block[PropertyId.textAlign]);
    var direction = block;
    if (id == CssKeywords.matchParent) {
      final parent = tree.parentOf(node);
      final ps = _styleIndexOf(styled, parent);
      if (ps < 0) {
        id = CssKeywords.start;
      } else {
        direction = styled.styles[ps];
        id = _keyword(direction[PropertyId.textAlign]);
        final rtl = _direction(direction) == TextDirectionSpec.rtl;
        if (id == CssKeywords.start) {
          id = rtl ? CssKeywords.right : CssKeywords.left;
        } else if (id == CssKeywords.end) {
          id = rtl ? CssKeywords.left : CssKeywords.right;
        }
      }
    }
    return switch (id) {
      CssKeywords.end => TextAlignSpec.end,
      CssKeywords.left => TextAlignSpec.left,
      CssKeywords.right => TextAlignSpec.right,
      CssKeywords.center => TextAlignSpec.center,
      CssKeywords.justify => TextAlignSpec.justify,
      _ => TextAlignSpec.start,
    };
  }

  /// Primeiro nó (pré-ordem) depois da subárvore de [element].
  int subtreeEnd(int element) {
    for (var n = element; n >= 0; n = tree.parentOf(n)) {
      final next = tree.nextSiblingOf(n);
      if (next >= 0) return next;
    }
    return tree.nodeCount;
  }

  /// Mede [spec] numa linha só: largura, altura e ascent da 1ª linha.
  ({double width, double height, double ascent}) measureLine(
    ParagraphSpec spec,
  ) {
    final m = measurer.layout(spec, double.infinity);
    try {
      return (
        width: m.maxIntrinsicWidth,
        height: m.height,
        ascent: m.lineAt(0).baseline,
      );
    } finally {
      m.dispose();
    }
  }
}

TextDirectionSpec _direction(ComputedStyle s) =>
    _keyword(s[PropertyId.direction]) == CssKeywords.rtl
    ? TextDirectionSpec.rtl
    : TextDirectionSpec.ltr;

int _keyword(CssValue v) => v is CssKeyword ? v.id : -1;

double _px(CssValue v) => v is CssLength ? v.px : 0;

/// Máscara de `text-decoration-line`: 1 sublinhado, 2 sobrelinha, 4
/// tachado.
int _decorationOf(ComputedStyle s) {
  final v = s[PropertyId.textDecorationLine];
  var mask = 0;
  void add(CssValue item) {
    mask |= switch (_keyword(item)) {
      CssKeywords.underline => 1,
      CssKeywords.overline => 2,
      CssKeywords.lineThrough => 4,
      _ => 0,
    };
  }

  if (v is CssList) {
    v.items.forEach(add);
  } else {
    add(v);
  }
  return mask;
}

/// Recursos OpenType de `font-variant` e `font-variant-numeric`.
List<String> _features(ComputedStyle s) {
  final out = <String>[];
  void add(CssValue item) {
    switch (_keyword(item)) {
      case CssKeywords.smallCaps:
        out.add('smcp');
      case CssKeywords.allSmallCaps:
        out.addAll(const ['smcp', 'c2sc']);
      case CssKeywords.petiteCaps:
        out.add('pcap');
      case CssKeywords.allPetiteCaps:
        out.addAll(const ['pcap', 'c2pc']);
      case CssKeywords.unicase:
        out.add('unic');
      case CssKeywords.titlingCaps:
        out.add('titl');
      case CssKeywords.liningNums:
        out.add('lnum');
      case CssKeywords.oldstyleNums:
        out.add('onum');
      case CssKeywords.proportionalNums:
        out.add('pnum');
      case CssKeywords.tabularNums:
        out.add('tnum');
      case CssKeywords.diagonalFractions:
        out.add('frac');
      case CssKeywords.stackedFractions:
        out.add('afrc');
      case CssKeywords.ordinal:
        out.add('ordn');
      case CssKeywords.slashedZero:
        out.add('zero');
    }
  }

  for (final p in const [
    PropertyId.fontVariant,
    PropertyId.fontVariantNumeric,
  ]) {
    final v = s[p];
    if (v is CssList) {
      v.items.forEach(add);
    } else {
      add(v);
    }
  }
  return out.isEmpty ? const [] : List.unmodifiable(out);
}

/// Texto em montagem: unidades, trechos de estilo, placeholders e, se
/// [track], o mapa de origem.
final class _TextSink {
  _TextSink({required this.track});

  final bool track;
  final List<int> units = [];
  final List<TextRunSpec> runs = [];
  final List<PlaceholderSpec> placeholders = [];
  TextStyleSpec? _runStyle;
  int _runStart = 0;

  final List<int> _ignored = [];
  final List<int> _pieceLogical = [];
  final List<int> _pieceNode = [];
  final List<int> _pieceStart = [];
  final List<int> _pieceFixed = [];
  final List<int> _pieceEnd = [];
  int _logical = 0;

  int get length => units.length;

  /// Acrescenta a unidade [u] com [style]; em seguida chame [source] ou
  /// [ignore] (quando [track]).
  void unit(int u, TextStyleSpec style) {
    _openRun(style);
    units.add(u);
  }

  /// Acrescenta [width] px de espaço de um elemento em linha
  /// ([kInlineSpace]), num trecho próprio com a letra de [style]; com
  /// [opens], a linha pode quebrar antes dele ([kInlineSpaceStart]). Nada
  /// disso vem do documento.
  void space(
    double width,
    TextStyleSpec style,
    int decoration, {
    required bool opens,
  }) {
    TextStyleSpec spaced(double letterSpacing) => TextStyleSpec(
      fontFamilies: style.fontFamilies,
      fontSize: style.fontSize,
      fontWeight: style.fontWeight,
      italic: style.italic,
      letterSpacing: letterSpacing,
      lineHeight: style.lineHeight,
      decorationLines: decoration,
      decorationStyle: style.decorationStyle,
      styleRef: style.styleRef,
      locale: style.locale,
    );
    if (opens) {
      _closeRun();
      unit(kInlineSpaceStart, spaced(0));
      ignore();
    }
    _closeRun();
    unit(kInlineSpace, spaced(width));
    ignore();
    _closeRun();
  }

  /// O mesmo espaço num placeholder ([PlaceholderKind.spaceStart] ou, com
  /// [opens] falso, [PlaceholderKind.spaceEnd]).
  void spaceBox(double width, TextStyleSpec style, {required bool opens}) {
    unit(_objectReplacement, style);
    ignore();
    placeholders.add(
      PlaceholderSpec(
        width: width,
        height: 0,
        baselineOffset: 0,
        kind: opens ? PlaceholderKind.spaceStart : PlaceholderKind.spaceEnd,
      ),
    );
  }

  void _closeRun() {
    final style = _runStyle;
    if (style == null) return;
    runs.add(TextRunSpec(_runStart, units.length, style));
    _runStyle = null;
  }

  /// Acrescenta de uma vez as unidades [all], todas com [style] (o estilo é
  /// checado uma vez); em seguida chame [source] ou [ignoreAt] por unidade
  /// (quando [track]).
  void unitsOf(List<int> all, TextStyleSpec style) {
    _openRun(style);
    units.addAll(all);
  }

  void _openRun(TextStyleSpec style) {
    final current = _runStyle;
    if (current == null) {
      _runStyle = style;
      _runStart = units.length;
    } else if (!identical(current, style) && current != style) {
      runs.add(TextRunSpec(_runStart, units.length, current));
      _runStyle = style;
      _runStart = units.length;
    }
  }

  // Cache do último trecho: nó e próximo deslocamento que o estende quando
  // não fixo; -1 = sem trecho extensível.
  int _extNode = -1;
  int _extNext = -1;

  /// A última unidade vem de ([node], [offset]); [fixed] = a posição não
  /// avança com o trecho (elemento, expansão).
  ///
  /// [subtreeEnd] (U+FFFC de um elemento) é o primeiro nó depois da
  /// subárvore dele: posições dentro dela caem no U+FFFC.
  void source(int node, int offset, {bool fixed = false, int subtreeEnd = -1}) {
    if (!track) return;
    if (!fixed) {
      // Sem [subtreeEnd], o cache guarda o teste de extensão do último
      // trecho (não fixo, mesmo nó, próximo deslocamento): faltar nele é
      // abrir trecho. Com [subtreeEnd] o trecho nunca estende e o cache
      // cai. `dropTrailingLineFeed` também o derruba (e hoje nenhum
      // chamador usa [source] depois dela).
      if (subtreeEnd < 0) {
        if (node == _extNode && offset == _extNext) {
          _extNext++;
          _logical++;
          return;
        }
        _extNode = node;
        _extNext = offset + 1;
      } else {
        _extNode = -1;
      }
      _addPiece(node, offset, 0, subtreeEnd);
      _logical++;
      return;
    }
    _extNode = -1;
    final n = _pieceNode.length;
    // Os caracteres de uma expansão (`ß` → `SS`) num trecho só: o
    // `offsetOf` dela cai no primeiro, e um intervalo não a corta.
    final extends_ =
        subtreeEnd < 0 &&
        n > 0 &&
        _pieceFixed[n - 1] != 0 &&
        _pieceEnd[n - 1] < 0 &&
        _pieceNode[n - 1] == node &&
        _pieceStart[n - 1] == offset;
    if (!extends_) _addPiece(node, offset, 1, subtreeEnd);
    _logical++;
  }

  void _addPiece(int node, int offset, int fixed, int subtreeEnd) {
    _pieceLogical.add(_logical);
    _pieceNode.add(node);
    _pieceStart.add(offset);
    _pieceFixed.add(fixed);
    _pieceEnd.add(subtreeEnd);
  }

  /// Tira um `\n` final (quebra forçada no fim do bloco não abre linha).
  void dropTrailingLineFeed() {
    if (units.isEmpty || units.last != _lf) return;
    final index = units.length - 1;
    units.removeLast();
    if (!track) return;
    if (_ignored.isNotEmpty && _ignored.last == index) {
      _ignored.removeLast();
      return;
    }
    _logical--;
    _extNode = -1;
    final n = _pieceLogical.length;
    if (n > 0 && _pieceLogical[n - 1] == _logical) {
      _pieceLogical.removeLast();
      _pieceNode.removeLast();
      _pieceStart.removeLast();
      _pieceFixed.removeLast();
      _pieceEnd.removeLast();
    }
  }

  /// A última unidade não vem do documento.
  void ignore() {
    if (track) _ignored.add(units.length - 1);
  }

  /// A unidade [index] não vem do documento.
  void ignoreAt(int index) {
    if (track) _ignored.add(index);
  }

  ParagraphSpec toSpec({
    required TextDirectionSpec direction,
    required TextAlignSpec align,
    required TextStyleSpec baseStyle,
  }) {
    final style = _runStyle;
    if (style != null && units.length > _runStart) {
      runs.add(TextRunSpec(_runStart, units.length, style));
    }
    _runStyle = null;
    return ParagraphSpec(
      text: String.fromCharCodes(units),
      runs: List.unmodifiable(runs),
      placeholders: List.unmodifiable(placeholders),
      direction: direction,
      align: align,
      baseStyle: baseStyle,
    );
  }

  SourceMap toSourceMap(int fallbackNode) => SourceMap._(
    Int32List.fromList(_ignored),
    Int32List.fromList(_pieceLogical),
    Int32List.fromList(_pieceNode),
    Int32List.fromList(_pieceStart),
    Uint8List.fromList(_pieceFixed),
    Int32List.fromList(_pieceEnd),
    _logical,
    units.length,
    fallbackNode,
  );
}

/// Espaço colapsável guardado até se saber se fica (não fica no fim do
/// bloco, antes de quebra nem depois de outro espaço).
typedef _Pending = ({int unit, TextStyleSpec style, int node, int offset});

/// Espaço lateral de elementos em linha de um [_Flow] que tem algum.
final class _EdgeSpaces {
  /// Do começo de elementos ainda sem conteúdo, em px: entra logo antes do
  /// primeiro caractere, depois do espaço em branco pendente.
  double start = 0;

  /// Decoração do espaço em [start].
  int decoration = 0;

  /// Soma dos espaços de fim seguidos que terminam em [closedAt].
  double closed = 0;
  int closedAt = -1;
}

/// Percorre segmentos escrevendo num [_TextSink], com o estado do colapso
/// de espaço e da pilha de elementos em linha.
final class _Flow {
  _Flow(this.ctx, this.out, int baseStyle, int baseDecoration, int baseElement)
    : _styles = [baseStyle],
      _elements = [baseElement],
      _decorations = [baseDecoration];

  final _Context ctx;
  final _TextSink out;

  /// Pilha dos elementos em linha abertos: estilo, elemento e decoração
  /// acumulada (a base é o bloco).
  final List<int> _styles;
  final List<int> _elements;
  final List<int> _decorations;

  _Pending? _pending;
  _EdgeSpaces? _edges;
  bool _atLineStart = true;
  bool _prevWordChar = false;

  int get _currentStyle => _styles.last;
  int get _currentDecoration => _decorations.last;

  TextStyleSpec _currentSpec() => ctx.specOf(
    _currentStyle,
    _currentDecoration,
    ctx.languageOf(_elements.last),
  );

  void run(
    List<InlineSegment> segments,
    int from,
    int to, {
    required bool allowShift,
  }) {
    for (var i = from; i < to; i++) {
      final s = segments[i];
      switch (s) {
        case TextSegment(:final node, :final start, :final end, :final style):
          final base = ctx.tree.textStartOf(node);
          _text(
            ctx.tree.text,
            base + start,
            base + end,
            style,
            ctx.tree.parentOf(node),
            node,
            start,
          );
        case GeneratedTextSegment(:final text, :final style, :final element):
          _text(text, 0, text.length, style, element, -1, 0);
        case AtomicSegment():
          _atomic(s);
        case RubySegment():
          _ruby(s);
        case LineBreakSegment(:final node):
          _pending = null;
          if (_edges != null) _flushSpace(closes: true);
          out.unit(_lf, _currentSpec());
          // Como os outros elementos (spec SP7 §8.2a): posição dentro do
          // `br` é `(br, 0)` e o fim dele é o nó seguinte.
          out.source(node, 0, fixed: true, subtreeEnd: ctx.subtreeEnd(node));
          _atLineStart = true;
          _prevWordChar = false;
        case InlineStart(:final element, :final style):
          if (allowShift && _isShifted(style)) {
            final end = _matchingEnd(segments, i, to, element);
            _shift(segments, i + 1, end, element, style);
            i = end;
          } else {
            _push(element, style);
          }
        case InlineEnd(:final element):
          if (_elements.length > 1 && _elements.last == element) {
            _styles.removeLast();
            _elements.removeLast();
            _decorations.removeLast();
          }
        case InlineSpace():
          _edgeSpace(s);
      }
    }
  }

  /// O espaço no começo ou no fim de um elemento em linha. O do começo
  /// espera o primeiro caractere ([_flushSpace]); no do fim, o espaço em
  /// branco pendente (`<i>a </i>b`) fica do lado de fora, onde a linha pode
  /// quebrar.
  void _edgeSpace(InlineSpace s) {
    final width = ctx.inlineSpace(ctx.styleAt(s.style), end: s.end);
    if (width <= 0) return;
    // A decoração do espaço é a de fora do elemento.
    final decoration = s.pseudo || _decorations.length < 2
        ? _currentDecoration
        : _decorations[_decorations.length - 2];
    final edges = _edges ??= _EdgeSpaces();
    if (!s.end || edges.start > 0 || out.length == 0) {
      // Num elemento vazio, um espaço só: o do fim soma com o do começo.
      if (edges.start == 0) edges.decoration = decoration;
      edges.start += width;
      return;
    }
    // Depois de uma quebra forçada, o fim é da linha que ela terminou.
    if (out.units.last == _lf) return;
    if (edges.closedAt != out.length) edges.closed = 0;
    final left = math.min(width, ctx.maxInlineEndSpace - edges.closed);
    if (left <= 0) return;
    final spec = ctx.specOf(s.style, 0, ctx.languageOf(s.element));
    if (ctx.rtl || _rtlBefore()) {
      out.spaceBox(left, spec, opens: false);
    } else {
      out.space(left, spec, decoration, opens: false);
    }
    edges
      ..closed += left
      ..closedAt = out.length;
  }

  /// Emite o espaço de começo guardado em [_edges], antes do texto [next].
  /// Com [closes], a linha acaba aqui: o espaço, de elementos vazios, é como
  /// o do fim do texto antes dele.
  void _flushSpace({List<int> next = const [], bool closes = false}) {
    final edges = _edges!;
    if (edges.start == 0) return;
    final width = edges.start;
    edges.start = 0;
    if (ctx.dropsInlineSpace(width)) {
      ctx._marks |= _Context._limited | _Context._droppedStart;
      return;
    }
    ctx._marks |= _Context._keptStart;
    final opens = !closes || out.length == 0 || out.units.last == _lf;
    if (ctx.rtl || next.take(_strongReach).any(_isRtl)) {
      out.spaceBox(width, _currentSpec(), opens: opens);
    } else {
      out.space(width, _currentSpec(), edges.decoration, opens: opens);
    }
  }

  /// Quantos caracteres olhar, ao lado de um espaço, por um da direita para a
  /// esquerda (pontuação e números podem vir antes dele).
  static const int _strongReach = 16;

  bool _rtlBefore() {
    final units = out.units;
    for (var i = units.length - 1; i >= 0; i--) {
      if (units.length - i > _strongReach) return false;
      if (_isRtl(units[i])) return true;
    }
    return false;
  }

  /// Unidade dos blocos hebraico, árabe, siríaco, thaana, n'ko e afins.
  static bool _isRtl(int c) =>
      (c >= 0x0590 && c <= 0x08FF) ||
      (c >= 0xFB1D && c <= 0xFDFF) ||
      (c >= 0xFE70 && c <= 0xFEFE);

  /// Fim do conteúdo: o espaço de elementos vazios no fim da linha.
  void finish() {
    if (_edges != null && out.length > 0 && out.units.last != _lf) {
      _flushSpace(closes: true);
    }
  }

  void _push(int element, int style) {
    _styles.add(style);
    _elements.add(element);
    _decorations.add(_currentDecoration | _decorationOf(ctx.styleAt(style)));
  }

  static int _matchingEnd(
    List<InlineSegment> segments,
    int start,
    int to,
    int element,
  ) {
    for (var j = start + 1; j < to; j++) {
      final s = segments[j];
      if (s is InlineEnd && s.element == element) return j;
    }
    return to;
  }

  bool _isShifted(int style) => shiftsInline(ctx.styleAt(style));

  void _flushPending() {
    final p = _pending;
    if (p == null) return;
    _pending = null;
    out.unit(p.unit, p.style);
    if (p.node < 0) {
      out.ignore();
    } else {
      out.source(p.node, p.offset);
    }
  }

  /// Emite um U+FFFC com [placeholder], vindo do elemento [element].
  void _object(PlaceholderSpec placeholder, int element) {
    _flushPending();
    if (_edges != null) _flushSpace();
    out
      ..unit(_objectReplacement, _currentSpec())
      ..placeholders.add(placeholder);
    if (element >= 0) {
      out.source(element, 0, fixed: true, subtreeEnd: ctx.subtreeEnd(element));
    } else {
      out.ignore();
    }
    _atLineStart = false;
    _prevWordChar = false;
  }

  void _atomic(AtomicSegment s) {
    final size = ctx.atomicSize?.call(s);
    final ref = ctx.atomics.length;
    ctx.atomics = _Context._append(ctx.atomics, s);
    _object(
      PlaceholderSpec(
        width: _finite(size?.width),
        height: _finite(size?.height),
        baselineOffset: _finite(size?.baseline),
        kind: s.box is ImageBox
            ? PlaceholderKind.image
            : PlaceholderKind.inlineBlock,
        ref: ref,
      ),
      s.box.node,
    );
  }

  static double _finite(double? v) => v != null && v.isFinite ? v : 0;

  /// Sub-parágrafo de uma linha sobre `segments[from, to)` com o estilo
  /// [style] (de [element]) aberto, e a ligação do texto dele com o
  /// documento (para as posições do que ele mostra).
  (ParagraphSpec, SourceMap) _subParagraph(
    List<InlineSegment> segments,
    int from,
    int to,
    int element,
    int style,
  ) {
    final sink = _TextSink(track: true);
    final flow =
        _Flow(ctx, sink, _currentStyle, _currentDecoration, _elements.last)
          .._push(element, style)
          .._prevWordChar = _prevWordChar;
    // Começa a sub-linha numa base inteira (outro deslocamento dentro dela
    // vale como `baseline`).
    flow.run(segments, from, to, allowShift: false);
    flow.finish();
    final spec = sink.toSpec(
      direction: TextDirectionSpec.ltr,
      align: TextAlignSpec.start,
      baseStyle: ctx.specOf(
        style,
        flow._decorations[1],
        ctx.languageOf(element),
      ),
    );
    return (spec, sink.toSourceMap(element));
  }

  void _shift(
    List<InlineSegment> segments,
    int from,
    int to,
    int element,
    int style,
  ) {
    final parentSize = _px(ctx.styleAt(_currentStyle)[PropertyId.fontSize]);
    final (spec, source) = _subParagraph(segments, from, to, element, style);
    final m = ctx.measureLine(spec);
    final v = ctx.styleAt(style)[PropertyId.verticalAlign];
    double baseline;
    if (v is CssKeyword && v.id == CssKeywords.superKeyword) {
      baseline = m.ascent + parentSize / 3;
    } else if (v is CssKeyword) {
      baseline = m.ascent - parentSize / 5;
    } else {
      final lh = spec.baseStyle;
      final lineHeight = (lh.lineHeight ?? 1.2) * lh.fontSize;
      baseline = m.ascent + ctx.length(v, lineHeight);
    }
    final ref = ctx.shifted.length;
    ctx.shifted = _Context._append(ctx.shifted, spec);
    ctx.shiftedSources = _Context._append(ctx.shiftedSources, source);
    _object(
      PlaceholderSpec(
        width: m.width,
        height: m.height,
        baselineOffset: baseline,
        kind: PlaceholderKind.verticalAlign,
        ref: ref,
      ),
      element,
    );
  }

  void _ruby(RubySegment s) {
    final rubyStyle = _Context._styleIndexOf(ctx.styled, s.element);
    final (base, baseSource) = _subParagraph(
      s.base,
      0,
      s.base.length,
      s.element,
      rubyStyle,
    );
    final annotationSink = _TextSink(track: false);
    _Flow(
      ctx,
      annotationSink,
      s.annotationStyle,
      _currentDecoration,
      s.element,
    )._text(
      s.annotation,
      0,
      s.annotation.length,
      s.annotationStyle,
      s.element,
      -1,
      0,
    );
    final annotation = annotationSink.toSpec(
      direction: TextDirectionSpec.ltr,
      align: TextAlignSpec.start,
      baseStyle: ctx.specOf(
        s.annotationStyle,
        _currentDecoration,
        ctx.languageOf(s.element),
      ),
    );
    final b = ctx.measureLine(base);
    final a = ctx.measureLine(annotation);
    final ref = ctx.rubies.length;
    ctx.rubies = _Context._append(ctx.rubies, s);
    ctx.rubyTexts = _Context._append(ctx.rubyTexts, (
      base: base,
      baseSource: baseSource,
      annotation: annotation,
    ));
    _object(
      PlaceholderSpec(
        width: math.max(b.width, a.width),
        height: b.height + a.height,
        baselineOffset: a.height + b.ascent,
        kind: PlaceholderKind.ruby,
        ref: ref,
      ),
      s.element,
    );
  }

  /// Trecho `source[start, end)` com o estilo [styleIndex], do elemento
  /// [element]; [node] ≥ 0 é o nó de texto (deslocamento [nodeStart] no
  /// início), −1 para texto gerado.
  void _text(
    String source,
    int start,
    int end,
    int styleIndex,
    int element,
    int node,
    int nodeStart,
  ) {
    final style = ctx.styleAt(styleIndex);
    final ws = _keyword(style[PropertyId.whiteSpace]);
    final transform = _keyword(style[PropertyId.textTransform]);
    final lang = ctx.languageOf(element);
    final spec = ctx.specOf(
      styleIndex,
      _currentDecoration | _decorationOf(style),
      lang,
    );
    final collapse =
        ws != CssKeywords.pre &&
        ws != CssKeywords.preWrap &&
        ws != CssKeywords.breakSpaces;
    final keepLf = ws != CssKeywords.normal && ws != CssKeywords.nowrap;
    final nbsp = ws == CssKeywords.nowrap || ws == CssKeywords.pre;
    final spaceUnit = nbsp ? _nbsp : _space;

    // Unidades do trecho e a origem de cada uma: `offset << 1 | fixo`, ou
    // −1 para o que não vem do documento.
    final units = <int>[];
    final origins = <int>[];
    var lineStart = _atLineStart;
    var prevSpace = _pending != null;
    var trailingSpace = false;

    for (var k = start; k < end; k++) {
      final c = source.codeUnitAt(k);
      final offset = node < 0 ? -1 : (nodeStart + k - start) << 1;
      if (c == _lf && keepLf) {
        if (trailingSpace) {
          units.removeLast();
          origins.removeLast();
        } else if (units.isEmpty) {
          _pending = null;
        }
        units.add(_lf);
        origins.add(offset < 0 ? -1 : offset);
        lineStart = true;
        prevSpace = false;
        trailingSpace = false;
        _prevWordChar = false;
        continue;
      }
      final isSpace =
          c == _space || c == _tab || c == _lf || c == _cr || c == _ff;
      if (collapse && isSpace) {
        if (lineStart || prevSpace) continue;
        units.add(spaceUnit);
        origins.add(offset);
        prevSpace = true;
        trailingSpace = true;
        _prevWordChar = false;
        continue;
      }
      lineStart = false;
      prevSpace = false;
      trailingSpace = false;
      if (c == _space && nbsp) {
        units.add(_nbsp);
        origins.add(offset);
        _prevWordChar = false;
        continue;
      }
      if (transform != CssKeywords.uppercase &&
          transform != CssKeywords.lowercase &&
          transform != CssKeywords.capitalize) {
        // Sem transformação: caminho rápido, sem alocar por caractere. Um
        // U+FFFC do livro vira U+FFFD: o U+FFFC é reservado aos
        // placeholders (cada um consome o próximo da lista).
        units.add(c == _objectReplacement ? _replacement : c);
        origins.add(offset);
        _prevWordChar = c >= 0xC0 || _isWordChar(c);
        continue;
      }
      // Par substituto inteiro para a transformação.
      var length = 1;
      if (c >= 0xD800 &&
          c <= 0xDBFF &&
          k + 1 < end &&
          (source.codeUnitAt(k + 1) & 0xFC00) == 0xDC00) {
        length = 2;
      }
      final original = source.substring(k, k + length);
      final transformed = _transform(original, transform);
      _prevWordChar = _isWordChar(c);
      if (transformed.length == length) {
        for (var u = 0; u < length; u++) {
          final t = transformed.codeUnitAt(u);
          units.add(t == _objectReplacement ? _replacement : t);
          origins.add(offset < 0 ? -1 : offset + (u << 1));
        }
      } else {
        for (var u = 0; u < transformed.length; u++) {
          final t = transformed.codeUnitAt(u);
          units.add(t == _objectReplacement ? _replacement : t);
          origins.add(offset < 0 ? -1 : offset | 1);
        }
      }
      k += length - 1;
    }

    _Pending? newPending;
    if (trailingSpace) {
      final origin = origins.removeLast();
      newPending = (
        unit: units.removeLast(),
        style: spec,
        node: origin < 0 ? -1 : node,
        offset: origin < 0 ? 0 : origin >> 1,
      );
    }

    _applyHyphens(style, ws, lang, units, origins);

    if (units.isNotEmpty) {
      _flushPending();
      if (_edges != null) _flushSpace(next: units);
      final base = out.length;
      out.unitsOf(units, spec);
      for (var u = 0; u < units.length; u++) {
        final origin = origins[u];
        if (origin < 0 || node < 0) {
          out.ignoreAt(base + u);
        } else {
          out.source(node, origin >> 1, fixed: origin & 1 != 0);
        }
      }
      _pending = newPending;
    } else if (_pending == null && newPending != null) {
      if (_edges != null) _flushSpace();
      _pending = newPending;
    }
    _atLineStart = lineStart;
  }

  /// `hyphens`: `none` tira os U+00AD; `auto` insere (origem −1).
  void _applyHyphens(
    ComputedStyle style,
    int ws,
    String? lang,
    List<int> units,
    List<int> origins,
  ) {
    final hyphens = _keyword(style[PropertyId.hyphens]);
    if (hyphens == CssKeywords.none) {
      var w = 0;
      for (var r = 0; r < units.length; r++) {
        if (units[r] == _shy) continue;
        units[w] = units[r];
        origins[w] = origins[r];
        w++;
      }
      units.length = w;
      origins.length = w;
      return;
    }
    if (hyphens != CssKeywords.auto || lang == null || units.isEmpty) return;
    if (ws == CssKeywords.nowrap || ws == CssKeywords.pre) return;
    final context = ctx.hyphenation;
    if (context == null) return;
    final h = context.hyphenatorFor(lang, ctx.sink);
    if (h == null) return;
    final text = String.fromCharCodes(units);
    final hyphenated = insertSoftHyphens(text, h);
    if (identical(hyphenated, text) || hyphenated.length == text.length) {
      return;
    }
    // Caminha em paralelo: um U+00AD da saída que não casa com a entrada
    // foi inserido (nunca fica antes de um U+00AD do texto, que faz a
    // palavra ser pulada).
    final newUnits = <int>[];
    final newOrigins = <int>[];
    var r = 0;
    for (var w = 0; w < hyphenated.length; w++) {
      final c = hyphenated.codeUnitAt(w);
      if (r < units.length && units[r] == c) {
        newUnits.add(c);
        newOrigins.add(origins[r]);
        r++;
      } else {
        newUnits.add(c);
        newOrigins.add(-1);
      }
    }
    units
      ..clear()
      ..addAll(newUnits);
    origins
      ..clear()
      ..addAll(newOrigins);
  }

  String _transform(String s, int transform) {
    switch (transform) {
      case CssKeywords.uppercase:
        return _upper(s, 'SS');
      case CssKeywords.lowercase:
        return s.toLowerCase();
      case CssKeywords.capitalize:
        return _prevWordChar ? s : _upper(s, 'Ss');
      default:
        return s;
    }
  }

  /// [s] em maiúsculas. O `toUpperCase` do Dart nativo só faz o mapeamento
  /// simples (`ß` fica `ß`); o CSS pede o completo (CSS Text 3 §2.1), e o
  /// `ß` → [sharpS] (`SS`; `Ss` no `capitalize`) é o caso que aparece em
  /// livros. Os demais do SpecialCasing (ligaduras, ʼn...) ficam no simples.
  static String _upper(String s, String sharpS) =>
      s == 'ß' ? sharpS : s.toUpperCase();

  /// Letra, dígito ou apóstrofo (continua a palavra para `capitalize`).
  static bool _isWordChar(int c) {
    if ((c >= 0x30 && c <= 0x39) ||
        (c >= 0x41 && c <= 0x5A) ||
        (c >= 0x61 && c <= 0x7A) ||
        c == 0x27 ||
        c == 0x2019) {
      return true;
    }
    if (c < 0xC0) return false;
    if (c >= 0xD800 && c <= 0xDFFF) return true;
    final s = String.fromCharCode(c);
    return s.toUpperCase() != s.toLowerCase();
  }
}
