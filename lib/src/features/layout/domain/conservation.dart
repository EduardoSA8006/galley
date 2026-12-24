/// Verificador de conservação de elementos (Task 21): nenhum elemento
/// visível pode sumir do layout.
///
/// Interno (`@internal`): não é API pública (não sai em `galley.dart`). Fica em `lib/` só
/// para os testes (`test/support/conservation.dart`) e o pacote de
/// benchmark (modo `wide`, job de PR — Task 20) usarem a mesma lógica; não
/// depende de `dart:ui`.
///
/// O que se espera vem de um percurso **independente da árvore de caixas**
/// sobre o `DocumentTree` (SP3) e o `StyledDocument` (SP4) — assim uma
/// perda no construtor de caixas também aparece —, que replica só as
/// decisões de visibilidade do construtor: `display: none` corta a
/// subárvore; `body` (ou o elemento raiz) é a raiz; `<svg>` é imagem (capa
/// se a única coisa visível é um `<image>`); `ruby` achata a base e junta os
/// `rt`/`rtc` na anotação (`rp` some); partes de tabela, `contents`,
/// colunas e `br`/`wbr` como no construtor.
///
/// Confere, por capítulo:
/// - **texto**: cada caractere não branco (fora de espaço, tab, LF, CR, FF)
///   de cada nó de texto visível é coberto por exatamente um
///   [PositionSpan] das páginas (buraco = 0, repetição = 2 ou mais; um
///   trecho idêntico — mesmo nó, intervalo e caixa — na mesma página conta
///   uma vez, como a linha hifenizada remontada). Só contam os trechos
///   dentro do recorte da página ([PageContent.clip], na vertical): um
///   trecho fora dele (fatia de float cortado) não aparece; um trecho
///   cortado na borda cobre (não é buraco), mas só um inteiro conta como
///   repetição. Além disso, cada trecho tem de cair numa linha **de fato
///   pintada** na mesma página (linha de um [TextLinesItem] — a remontada
///   de F-17 pinta só pelo pedaço remontado — cujo retângulo contém o
///   centro vertical do trecho e o cruza na horizontal): sem ela, o texto
///   não foi desenhado (`textUnpainted`). A mesma linha (parágrafo medido,
///   índice) pintada inteira mais de uma vez, na mesma página ou em outra,
///   é repetição. Não visível: pai com
///   `visibility: hidden/collapse`, `font-size: 0`, ou dentro de caixa de
///   tamanho zero por estilo (`overflow` ≠ `visible` com `width`,
///   `max-width`, `height` ou `max-height` 0);
/// - **imagens** (`<img>`, `<svg>`, capa SVG): um [PositionSpan] do
///   elemento e, se pintável (`<img>` ou capa), um [ImageItem] dentro dele
///   na mesma página. Imagem com `layout.imageUnreadable` vale pelo `alt`
///   (como texto gerado); sem `alt`, é exceção;
/// - **fundos e bordas** de blocos, `inline-block`, legendas, tabelas,
///   células (só o fundo com bordas colapsadas), linhas (só o fundo) e
///   imagens, **por nó** ([BoxDecorationItem.node]): cada caixa esperada tem
///   itens visíveis (no recorte) em páginas seguidas, sem buraco no meio
///   (um fragmento do meio que some é visto); um deles com a assinatura
///   dela (fundo, borda esquerda, borda direita — os lados que um corte de
///   página não muda); com borda de cima (de baixo), um com essa borda
///   dentro do recorte (o primeiro — o último — fragmento); e a soma das
///   alturas visíveis não menor que a altura mínima do estilo (bordas,
///   padding, `height`/`min-height`): uma página com um pedaço da caixa que
///   não saiu aparece. Tabela com bordas colapsadas:
///   além do fundo, as linhas de fora da grade dos lados em que a própria
///   tabela tem borda (a de baixo é o lado de baixo do trecho). Um bloco
///   vazio que colapsa as margens através de si (sem borda nem padding em
///   cima e embaixo, sem altura e sem nada visível dentro) tem altura 0 e
///   não pinta nada: não é cobrado;
/// - **marcadores de lista**: [ListMarkerItem] por estilo do item ≥ itens
///   de lista visíveis com marcador;
/// - **texto gerado** (`::before`/`::after`, `alt` em lugar da imagem,
///   anotação de ruby): aparece no texto das linhas pintadas (sem brancos e
///   sem caixa) ao menos tantas vezes quantas é esperado (ocorrências
///   contadas com hash deslizante, uma passada por comprimento distinto).
///   Um texto curto pode ser achado em outro lugar (`1` num número). Só com
///   [checkConservation]`(paragraphText:)` que lê o texto dos parágrafos —
///   o padrão lê os do medidor falso; com o medidor real fica de fora
///   ([ConservationReport.generatedChecked] `false`).
///
/// Na horizontal, todo trecho de texto, imagem e fundo/borda tem de estar
/// inteiro na página (com folga de arredondamento); cortado na borda conta
/// como não mostrado — salvo sob `layout.oversizedContent`.
///
/// Fundos e bordas de elementos **em linha** não são pintados pelo layout
/// (fora do escopo do SP5), então não são cobrados.
///
/// Exceções: um `layout.oversizedContent` (corte de último recurso) torna
/// exceções, listadas com o motivo, as faltas (não as repetições) **dentro
/// da faixa** que ele carrega na `location` (`nodeLocation` com
/// `&range=`: a linha, o átomo, ou a subárvore de uma linha/célula/tabela
/// cortada); sem faixa, só as do próprio nó; sem nó, nenhuma.
///
/// Custo: linear no tamanho do documento mais o das páginas, vezes o
/// número de comprimentos distintos dos textos gerados; as linhas e as
/// imagens de cada página são indexadas (ordenação e grade), sem
/// comparação de todos contra todos. Sem recursão.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/path/epub_path.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/layout/domain/box_builder.dart'
    show listMarker;
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_style.dart';
import 'package:galley/src/features/layout/domain/node_location.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/domain/computed_style.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/properties.dart';
import 'package:galley/src/features/style/domain/selector.dart'
    show PseudoElement;
import 'package:galley/src/features/style/domain/styled_document.dart';
import 'package:meta/meta.dart';

/// Tipo de uma falha de conservação.
@internal
enum ConservationKind {
  /// Caractere visível sem nenhum [PositionSpan].
  textHole,

  /// Caractere visível em mais de um [PositionSpan], ou a mesma linha
  /// pintada mais de uma vez.
  textRepeated,

  /// [PositionSpan] de texto sem linha pintada ([TextLinesItem]) que o
  /// contenha na mesma página.
  textUnpainted,

  /// Imagem sem [PositionSpan] ou sem [ImageItem].
  imageMissing,

  /// Caixa com fundo ou borda sem [BoxDecorationItem].
  decorationMissing,

  /// Item de lista sem [ListMarkerItem].
  markerMissing,

  /// Texto gerado (ou `alt`, ou anotação de ruby) fora das linhas pintadas.
  generatedMissing,
}

/// Uma falha (ou exceção) de conservação: o nó, o tipo e o motivo.
@internal
final class ConservationIssue {
  /// Cria a falha.
  const ConservationIssue(this.node, this.kind, this.reason);

  /// Nó da `DocumentTree` (o elemento, ou o nó de texto); −1 se não se
  /// sabe.
  final int node;

  /// O tipo.
  final ConservationKind kind;

  /// Descrição legível (com trecho do texto ou nome do elemento).
  final String reason;

  @override
  String toString() => '${kind.name} nó $node: $reason';
}

/// Resultado de [checkConservation].
@internal
final class ConservationReport {
  /// Cria o relatório.
  ConservationReport({
    required List<ConservationIssue> violations,
    required List<ConservationIssue> exceptions,
    required this.generatedChecked,
  }) : violations = List.unmodifiable(violations),
       exceptions = List.unmodifiable(exceptions);

  /// Falhas: elementos visíveis que sumiram (ou se repetiram).
  final List<ConservationIssue> violations;

  /// Faltas aceitas, cada uma com o motivo (corte de último recurso,
  /// imagem ilegível sem `alt`).
  final List<ConservationIssue> exceptions;

  /// Se o texto gerado foi conferido (precisa do texto dos parágrafos).
  final bool generatedChecked;

  /// `true` sem nenhuma falha.
  bool get ok => violations.isEmpty;

  /// As primeiras [max] falhas, uma por linha (para `reason:` de teste).
  String describe({int max = 20}) {
    final b = StringBuffer(
      '${violations.length} falha(s), ${exceptions.length} exceção(ões)',
    );
    for (final v in violations.take(max)) {
      b.write('\n  $v');
    }
    if (violations.length > max) {
      b.write('\n  ... mais ${violations.length - max}');
    }
    return b.toString();
  }

  @override
  String toString() => describe();
}

/// Confere que nada visível de [tree] (estilizado por [styled]) sumiu de
/// [pages] (as páginas do capítulo, em ordem) — ver o cabeçalho do
/// arquivo. [diagnostics] são os do layout do capítulo.
///
/// [documentPath] é o caminho do documento no EPUB, para resolver `src`
/// de imagens como o construtor de caixas (sem ele, todo `src` não vazio
/// sem esquema conta como resolvível). [paragraphText] lê o texto de um
/// parágrafo medido (padrão: o do medidor falso; `null` no real desliga a
/// conferência do texto gerado). [viewportWidth] × [viewportHeight] são a
/// base de `vw`/`vh` das larguras de borda.
///
/// Os itens não têm cor (N2): o fundo e as bordas de cada um são lidos em
/// [colors] pelo `styleRef` (padrão: `ChapterColors.of(styled, tree:)`) e
/// comparados com os calculados do nó.
@internal
ConservationReport checkConservation({
  required DocumentTree tree,
  required StyledDocument styled,
  required List<PageContent> pages,
  required List<Diagnostic> diagnostics,
  String? documentPath,
  String? Function(MeasuredParagraph paragraph)? paragraphText =
      fakeParagraphText,
  double viewportWidth = 448,
  double viewportHeight = 624,
  ChapterColors? colors,
}) => _Checker(
  tree,
  styled,
  pages,
  diagnostics,
  documentPath,
  paragraphText,
  viewportWidth,
  viewportHeight,
  colors ?? ChapterColors.of(styled, tree: tree),
).run();

// ------------------------------------------------------------------ interno

const int _zeroBox = 1;
const int _inRuby = 2;
const int _inAnnotation = 4;

bool _blank(int c) =>
    c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C;

const List<(int, int, int)> _sideProps = [
  (
    PropertyId.borderTopWidth,
    PropertyId.borderTopStyle,
    PropertyId.borderTopColor,
  ),
  (
    PropertyId.borderRightWidth,
    PropertyId.borderRightStyle,
    PropertyId.borderRightColor,
  ),
  (
    PropertyId.borderBottomWidth,
    PropertyId.borderBottomStyle,
    PropertyId.borderBottomColor,
  ),
  (
    PropertyId.borderLeftWidth,
    PropertyId.borderLeftStyle,
    PropertyId.borderLeftColor,
  ),
];

/// Imagem esperada.
final class _Image {
  _Image(this.node, this.path, this.paintable, this.alt);

  final int node;

  /// Caminho resolvido (`null` = desconhecido: sem [documentPath]).
  final String? path;
  final bool paintable;
  final String? alt;
}

/// Lado de borda esperado: largura, estilo e cor ARGB (`currentcolor`
/// resolvida).
typedef _Side = ({double width, int style, int color});

const _Side _noSide = (width: 0, style: 0, color: 0);

/// Caixa decorada esperada.
final class _Deco {
  _Deco(
    this.node,
    this.background,
    this.sides, {
    this.hasBackground = false,
    this.collapsed = false,
  });

  final int node;

  /// Cor ARGB do fundo, ou `null`.
  final int? background;

  /// O livro dá fundo à caixa: o item dela é cobrado mesmo quando o tema o
  /// deixa transparente ([background] `null`).
  final bool hasBackground;

  /// Os lados (topo, direita, baixo, esquerda). Tabela com bordas
  /// colapsadas ([collapsed]): os da própria tabela, que cobram as linhas
  /// de fora da grade.
  final List<_Side> sides;
  final bool collapsed;

  /// Cobrada (falso: bloco vazio de altura 0, ou imagem ilegível).
  bool expected = true;

  /// Bloco que pode ter altura 0 cujo único conteúdo são imagens sem
  /// `alt` destes caminhos: se todas são ilegíveis (`layout.imageUnreadable`,
  /// o layout não as desenha), ele fica vazio e não é cobrado.
  List<String>? onlyImages;

  /// Altura mínima da caixa de borda pelo estilo (bordas e padding de cima
  /// e de baixo, `height`/`min-height` em px): a soma das alturas visíveis
  /// dos itens dela não pode ser menor (pega página descartada inteira).
  double minHeight = 0;

  /// Tabela com bordas colapsadas cuja linha de baixo da grade tem
  /// largura (borda de baixo da tabela, da última linha, do grupo dela ou
  /// de uma célula dela).
  bool bottomLine = false;
}

/// Elemento aberto no percurso, para decidir na saída se um bloco que pode
/// ter altura 0 ficou vazio.
final class _Open {
  _Open(
    this.element,
    this.contentBefore,
    this.deco, {
    required this.content,
    required this.maybeBefore,
    required this.imagesBefore,
    required this.floatBefore,
    required this.isFloat,
    required this.clearBefore,
  });

  /// `_floatContent` do verificador na entrada, e se o elemento é float.
  final int floatBefore;
  final bool isFloat;

  /// `_clears` do verificador na entrada.
  final int clearBefore;

  /// `_maybe` e o tamanho de `_maybeImages` do verificador na
  /// entrada.
  final int maybeBefore;
  final int imagesBefore;

  final int element;

  /// O contador de conteúdo visível na entrada.
  final int contentBefore;

  /// A decoração esperada dele, se pode colapsar (`null` nos demais).
  final _Deco? deco;

  /// O elemento é conteúdo por si (tem altura ou borda/padding em cima ou
  /// embaixo, ou forma contexto próprio).
  final bool content;
}

/// Linha pintada de uma página: o parágrafo medido, o índice da linha e o
/// retângulo na página.
final class _PaintedLine {
  _PaintedLine(this.paragraph, this.index, this.rect);

  final MeasuredParagraph paragraph;
  final int index;
  final LayoutRect rect;
}

/// Texto gerado esperado.
final class _Generated {
  _Generated(this.node, this.text, this.what);

  final int node;
  final String text;
  final String what;
}

final class _Checker {
  _Checker(
    this.tree,
    this.styled,
    this.pages,
    this.diagnostics,
    this.documentPath,
    this.paragraphText,
    this.viewportWidth,
    this.viewportHeight,
    this.colors,
  ) : styles = styled.styles;

  final DocumentTree tree;
  final StyledDocument styled;
  final List<ComputedStyle> styles;
  final List<PageContent> pages;
  final List<Diagnostic> diagnostics;
  final String? documentPath;
  final String? Function(MeasuredParagraph)? paragraphText;
  final double viewportWidth;
  final double viewportHeight;

  /// Cores dos itens, pelo `styleRef` deles.
  final ChapterColors colors;

  /// Fundo que [d] pinta (ARGB), ou `null`.
  int? _paintedBackground(BoxDecorationItem d) =>
      d.hasBackground ? colors.background(d.styleRef) : null;

  /// [side] (o lado [i] de um item) é o esperado [x] (largura, estilo e
  /// cor); dois lados sem borda são iguais.
  bool _sameSide(BorderSide side, int i, _Side x) {
    if (side.width != x.width) return false;
    if (side.width == 0) return true;
    return side.style == x.style &&
        colors.borderColor(side.styleRef, i) == x.color;
  }

  /// Nós de texto a cobrir.
  final List<int> _texts = [];
  final List<_Image> _images = [];
  final List<_Deco> _decos = [];

  /// Itens de lista com marcador, por estilo.
  final Map<int, List<int>> _markers = {};
  final List<_Generated> _generated = [];

  final List<ConservationIssue> _violations = [];
  final List<ConservationIssue> _exceptions = [];

  /// Nós cortados por `layout.oversizedContent` sem faixa (só o próprio
  /// nó) → o motivo.
  final Map<int, String> _oversized = {};

  /// Faixas exatas cortadas (linha larga ou alta, conteúdo além de um
  /// teto) → o motivo: só o que está dentro delas é isento.
  final List<(NodeRange, String, bool)> _cutRanges = [];

  /// Índice de [_cutRanges] por posição (montado em [run]).
  late NodeRangeIndex _cutIndex;

  /// Nós com `layout.oversizedContent` sem faixa marcados como corte só
  /// horizontal (`&axis=x`).
  final Set<int> _horizontalNodes = {};

  /// Quantas coisas visíveis o percurso já registrou (texto, imagem, texto
  /// gerado, marcador, caixa com altura).
  int _content = 0;
  final List<_Open> _opened = [];

  /// Quantas das coisas de [_content] somem se as imagens sem `alt` de
  /// [_maybeImages] forem ilegíveis (as imagens e os blocos que só as têm).
  int _maybe = 0;
  final List<String> _maybeImages = [];

  /// Quantas das coisas de [_content] estão em floats (os floats e o
  /// conteúdo deles): não dão altura a um bloco que colapsa — como no
  /// layout, um bloco só com floats colapsa através de si.
  int _floatContent = 0;

  /// Quantos elementos e pseudo-elementos em fluxo (fora de floats) com
  /// `clear` já foram vistos: o `clear` faz o bloco que os contém crescer
  /// até o fim dos floats (Ruling T17e, I1) — com ele, o bloco não
  /// colapsa através dos floats.
  int _clears = 0;

  ConservationReport run() {
    for (final d in diagnostics) {
      if (d.code != DiagnosticCodes.layoutOversizedContent) continue;
      final node = nodeOfLocation(d.location);
      if (node == null) continue;
      final range = rangeOfLocation(d.location);
      final horizontal = isHorizontalCut(d.location);
      if (range != null) {
        _cutRanges.add((range, d.message, horizontal));
      } else {
        _oversized.putIfAbsent(node, () => d.message);
        if (horizontal) _horizontalNodes.add(node);
      }
    }
    _cutIndex = NodeRangeIndex([for (final (r, _, _) in _cutRanges) r]);
    _collect();
    _checkTexts();
    _checkPainted();
    _checkImages();
    _checkDecorations();
    _checkMarkers();
    final checked = _checkGenerated();
    return ConservationReport(
      violations: _violations,
      exceptions: _exceptions,
      generatedChecked: checked,
    );
  }

  /// Uma falta: exceção se [node] (ou um ancestral) foi cortado como
  /// último recurso, ou se a falta ([node], [offset] — no texto, o
  /// caractere; num elemento, o próprio nó) cai numa faixa cortada.
  void _missing(
    int node,
    ConservationKind kind,
    String reason, {
    int offset = 0,
  }) {
    final o = _cutOf(node) ?? _cutRangeOf(node, offset);
    if (o != null) {
      _exceptions.add(
        ConservationIssue(node, kind, '$reason (layout.oversizedContent: $o)'),
      );
    } else {
      _violations.add(ConservationIssue(node, kind, reason));
    }
  }

  /// O motivo da faixa cortada que contém ([node], [offset]), ou `null`.
  /// (Onda final A: saiu a regra que isentava um elemento em linha inteiro
  /// quando a faixa começava dentro dele — sem caso que a alcançasse: o
  /// fundo de um `span` vai na linha, não num `BoxDecorationItem`, e o
  /// texto gerado dele numa linha recortada continua pintado.)
  String? _cutRangeOf(int node, int offset) {
    if (_cutRanges.isEmpty) return null;
    final i = _cutIndex.firstContaining(node, offset);
    return i < 0 ? null : _cutRanges[i].$2;
  }

  /// O motivo do `layout.oversizedContent` sem faixa de [node] (só o
  /// próprio nó: a caixa dele, ou o texto, se é um nó de texto), ou `null`.
  /// Um corte que alcança a subárvore traz a faixa dela.
  String? _cutOf(int node) => node < 0 ? null : _oversized[node];

  // ----------------------------------------------------------- estilo

  ComputedStyle? _style(int element) {
    if (element < 0 || element >= styled.elementStyles.length) return null;
    final s = styled.elementStyles[element];
    return s < 0 ? null : styles[s];
  }

  static int _kw(ComputedStyle s, int property) {
    final v = s[property];
    return v is CssKeyword ? v.id : -1;
  }

  static bool _hidden(ComputedStyle s) {
    final v = _kw(s, PropertyId.visibility);
    return v == CssKeywords.hidden || v == CssKeywords.collapse;
  }

  double _px(CssValue v) => resolveLength(
    v,
    percentBase: double.nan,
    viewportWidth: viewportWidth,
    viewportHeight: viewportHeight,
  );

  bool _zero(CssValue v) => v is CssLength && _px(v) == 0;

  /// Caixa de tamanho zero por estilo: recorta o conteúdo e tem uma
  /// dimensão 0.
  bool _zeroSized(ComputedStyle s) {
    if (_kw(s, PropertyId.overflow) == CssKeywords.visible) return false;
    return _zero(s[PropertyId.width]) ||
        _zero(s[PropertyId.maxWidth]) ||
        _zero(s[PropertyId.height]) ||
        _zero(s[PropertyId.maxHeight]);
  }

  static int? _background(ComputedStyle? s) {
    if (s == null) return null;
    final v = s[PropertyId.backgroundColor];
    if (v is CssColor && (v.argb >>> 24) != 0) return v.argb;
    return null;
  }

  /// A decoração que o layout pintaria para [s] (como `_decoration`);
  /// [collapsed]: tabela com bordas colapsadas (os lados dela cobram as
  /// linhas de fora da grade).
  _Deco? _deco(
    int node,
    ComputedStyle s, {
    bool background = true,
    bool borders = true,
    bool collapsed = false,
  }) {
    final hasBackground =
        background && styled.hasBackground(styled.elementStyles[node]);
    final bg = hasBackground ? _background(s) : null;
    final sides = List<_Side>.filled(4, _noSide);
    final textColor = s[PropertyId.color];
    var any = false;
    if (borders || collapsed) {
      for (var i = 0; i < 4; i++) {
        final (w, st, c) = _sideProps[i];
        final px = _px(s[w]);
        final width = px.isFinite && px > 0 ? px : 0.0;
        if (width <= 0) continue;
        final color = s[c];
        final style = _kw(s, st);
        sides[i] = (
          width: width,
          style: style < 0 ? CssKeywords.none : style,
          color:
              borderArgb(color) ??
              (textColor is CssColor ? textColor.argb : 0xFF000000),
        );
        any = true;
      }
    }
    if (!hasBackground && !any) return null;
    final d = _Deco(
      node,
      bg,
      sides,
      hasBackground: hasBackground,
      collapsed: collapsed,
    );
    _decos.add(d);
    return d;
  }

  // --------------------------------------------------------- percurso

  String _name(int e) => '<${tree.localNameOf(e)}>';

  String _snippet(int textNode, int at) {
    final t = tree.textOf(textNode);
    final a = at - 15 < 0 ? 0 : at - 15;
    final b = at + 15 > t.length ? t.length : at + 15;
    return '"${t.substring(a, b).replaceAll('\n', ' ')}"';
  }

  String? _resolve(String href) {
    final base = documentPath;
    if (base == null) {
      return RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:').hasMatch(href) ? null : href;
    }
    return resolveHref(base, href)?.path;
  }

  void _collect() {
    var docElement = -1;
    for (var c = tree.firstChildOf(0); c != -1; c = tree.nextSiblingOf(c)) {
      if (tree.kindOf(c) == NodeKind.element) {
        docElement = c;
        break;
      }
    }
    if (docElement == -1) return;
    final rootStyle = _style(docElement);
    if (tree.namespaceOf(docElement) == Namespaces.svg &&
        tree.localNameOf(docElement) == 'svg') {
      if (rootStyle != null &&
          _kw(rootStyle, PropertyId.display) == CssKeywords.none) {
        return;
      }
      _svg(docElement, rootStyle);
      return;
    }
    var container = docElement;
    for (
      var c = tree.firstChildOf(docElement);
      c != -1;
      c = tree.nextSiblingOf(c)
    ) {
      if (tree.kindOf(c) == NodeKind.element &&
          tree.namespaceOf(c) == Namespaces.xhtml &&
          tree.localNameOf(c) == 'body') {
        container = c;
        break;
      }
    }
    final s = _style(container);
    if (s == null ||
        _kw(s, PropertyId.display) == CssKeywords.none ||
        (container != docElement &&
            rootStyle != null &&
            _kw(rootStyle, PropertyId.display) == CssKeywords.none)) {
      return;
    }
    // Fundo do `body` propagado para a página quando o `html` não tem.
    final html = container != docElement ? rootStyle : null;
    // Pelo livro, não pelo tema (como no layout): o fundo que o tema dá à
    // raiz e ao `body` é o da página, fora dos itens.
    final paints =
        html != null &&
        styled.hasBackground(styled.elementStyles[docElement]) &&
        styled.hasBackground(styled.elementStyles[container]);
    if (!_hidden(s)) _deco(container, s, background: paints);
    _pseudo(container);
    final rootFlags = _zeroSized(s) ? _zeroBox : 0;
    var flags = rootFlags;
    // Pré-ordem sem recursão: (nó, flags do contexto dos filhos).
    final path = <int>[];
    final pathFlags = <int>[];
    var n = tree.firstChildOf(container);
    while (true) {
      if (n == -1) {
        if (path.isEmpty) return;
        final p = path.removeLast();
        pathFlags.removeLast();
        flags = pathFlags.isEmpty ? rootFlags : pathFlags.last;
        _exit(p);
        n = tree.nextSiblingOf(p);
        continue;
      }
      final childFlags = _enter(n, flags);
      if (childFlags != null) {
        final c = tree.firstChildOf(n);
        if (c != -1) {
          path.add(n);
          pathFlags.add(childFlags);
          flags = childFlags;
          n = c;
          continue;
        }
        _exit(n);
      }
      n = tree.nextSiblingOf(n);
    }
  }

  /// Fim da subárvore de [n]: um bloco que pode ter altura 0 e ficou sem
  /// nada visível dentro não é cobrado; os demais contam como conteúdo do
  /// pai.
  void _exit(int n) {
    if (_opened.isEmpty || _opened.last.element != n) return;
    final o = _opened.removeLast();
    final inside = _content - o.contentBefore;
    if (!o.content && inside == 0) {
      o.deco?.expected = false;
      return;
    }
    final cleared = _clears != o.clearBefore;
    if (!o.content && !cleared && inside == _floatContent - o.floatBefore) {
      // Só floats dentro: o bloco colapsa (altura 0, sem pintura — P1);
      // o conteúdo dos floats é cobrado neles.
      o.deco?.expected = false;
      _content++;
      _floatContent++;
      return;
    }
    // Só floats e imagens sem `alt` (fora de floats): cobrado se alguma
    // imagem for legível.
    if (!o.content &&
        !cleared &&
        inside == _floatContent - o.floatBefore + _maybe - o.maybeBefore) {
      o.deco?.onlyImages = _maybeImages.sublist(o.imagesBefore);
      _maybe++;
    }
    _content++;
    if (o.isFloat) {
      // Tudo dentro do float é conteúdo de float: as imagens dele não
      // contam como as de quem o contém.
      _floatContent = o.floatBefore + inside + 1;
      _maybe = o.maybeBefore;
      _maybeImages.length = o.imagesBefore;
      // O `clear` dentro do float só afeta os floats dele.
      _clears = o.clearBefore;
    }
  }

  /// Comprimento de [v] (px) é 0 (`auto`, nenhum, 0); um percentual sem
  /// base conhecida conta como não zero.
  bool _zeroLength(CssValue v) {
    if (v is! CssLength) return true;
    final px = _px(v);
    return px.isFinite && px <= 0;
  }

  /// Altura mínima da caixa de borda por estilo (como `_minBorderBoxHeight`
  /// do layout, mais bordas e padding; percentual de padding conta 0).
  double _styleHeight(ComputedStyle s) {
    double len(int p) {
      final px = _px(s[p]);
      return px.isFinite && px > 0 ? px : 0;
    }

    final edges =
        len(PropertyId.borderTopWidth) +
        len(PropertyId.borderBottomWidth) +
        len(PropertyId.paddingTop) +
        len(PropertyId.paddingBottom);
    final borderBox = _kw(s, PropertyId.boxSizing) == CssKeywords.borderBox;
    var h = edges;
    for (final p in const [PropertyId.height, PropertyId.minHeight]) {
      final v = len(p);
      if (v <= 0) continue;
      final bb = borderBox ? (v > edges ? v : edges) : v + edges;
      if (bb > h) h = bb;
    }
    return h;
  }

  /// Altura mínima por estilo (`height`/`min-height` em px; percentual não
  /// vale, como no layout).
  bool _hasMinHeight(ComputedStyle s) {
    for (final p in const [PropertyId.height, PropertyId.minHeight]) {
      final px = _px(s[p]);
      if (px.isFinite && px > 0) return true;
    }
    return false;
  }

  /// Registra o que [n] deve mostrar; devolve as flags dos filhos, ou
  /// `null` para não descer.
  int? _enter(int n, int flags) {
    switch (tree.kindOf(n)) {
      case NodeKind.text:
        _text(n, flags);
        return null;
      case NodeKind.element:
        break;
      default:
        return null;
    }
    final s = _style(n);
    if (s == null) return flags; // sem estilo: transparente.
    final display = _kw(s, PropertyId.display);
    if (display == CssKeywords.none) return null;
    if (_clearsFloats(s)) _clears++;
    final childFlags = flags | (_zeroSized(s) ? _zeroBox : 0);
    final hidden = _hidden(s);
    final ns = tree.namespaceOf(n);
    final name = tree.localNameOf(n);
    if (flags & _inRuby != 0) {
      // Dentro de ruby (como `_ruby` do construtor): tudo em linha.
      final xhtml = ns == Namespaces.xhtml;
      if (xhtml && name == 'rp') return null;
      if ((xhtml && (name == 'rt' || name == 'rtc')) ||
          display == CssKeywords.rubyText ||
          display == CssKeywords.rubyTextContainer) {
        return childFlags | _inAnnotation;
      }
      if (flags & _inAnnotation != 0) return childFlags;
      if (xhtml && name == 'br') return null;
      if (xhtml && name == 'img') {
        final src = tree.attribute(n, Namespaces.none, 'src');
        final path = src == null || src.trim().isEmpty
            ? null
            : _resolve(src.trim());
        if (path != null && !hidden) {
          _images.add(
            _Image(n, path, true, tree.attribute(n, Namespaces.none, 'alt')),
          );
          _deco(n, s);
          _content++;
        }
        return null;
      }
      return childFlags;
    }

    final floatValue = _kw(s, PropertyId.float);
    var mapped = _mapDisplay(display);
    final isFloat =
        (floatValue == CssKeywords.left ||
            floatValue == CssKeywords.right ||
            floatValue == CssKeywords.inlineStart ||
            floatValue == CssKeywords.inlineEnd) &&
        !_isTableInternal(mapped) &&
        mapped != CssKeywords.contents;
    if (isFloat) {
      mapped = switch (mapped) {
        CssKeywords.inlineTable || CssKeywords.table => CssKeywords.table,
        CssKeywords.listItem => CssKeywords.listItem,
        CssKeywords.flowRoot => CssKeywords.flowRoot,
        _ => CssKeywords.block,
      };
    }

    if (ns == Namespaces.xhtml) {
      switch (name) {
        case 'br' || 'wbr':
          return null;
        case 'img':
          final src = tree.attribute(n, Namespaces.none, 'src');
          final alt = tree.attribute(n, Namespaces.none, 'alt');
          final path = src == null || src.trim().isEmpty
              ? null
              : _resolve(src.trim());
          if (hidden) return null;
          if (path == null) {
            if (alt != null && alt.trim().isNotEmpty) {
              _generated.add(_Generated(n, alt, 'alt de ${_name(n)}'));
              _content++;
            }
          } else {
            _images.add(_Image(n, path, true, alt));
            _deco(n, s);
            _content++;
            if (isFloat) {
              _floatContent++;
            } else if (alt == null || alt.trim().isEmpty) {
              _maybe++;
              _maybeImages.add(path);
            }
          }
          return null;
      }
    } else if (ns == Namespaces.svg) {
      if (name == 'svg') {
        if (!hidden) _svg(n, s);
        _content++;
        return null;
      }
      if (name == 'image') {
        if (!hidden) {
          final href = _svgHref(n);
          if (href != null) {
            _images.add(_Image(n, href, true, null));
            _deco(n, s);
          }
        }
        _content++;
        return null;
      }
    }

    switch (mapped) {
      case CssKeywords.contents:
        return childFlags;
      case CssKeywords.ruby:
        _content++;
        return childFlags | _inRuby;
      case CssKeywords.tableColumn || CssKeywords.tableColumnGroup:
        return null;
      case CssKeywords.table || CssKeywords.inlineTable:
        if (!hidden) {
          final collapsed = _collapsed(s);
          final d = _deco(n, s, borders: !collapsed, collapsed: collapsed);
          if (collapsed) {
            final bottom = _collapsedBottom(n, s);
            if (bottom && d == null) {
              _decos.add(
                _Deco(n, null, List.filled(4, _noSide), collapsed: true)
                  ..bottomLine = true,
              );
            } else {
              d?.bottomLine = bottom;
            }
          }
        }
        _content++;
        return childFlags;
      case CssKeywords.tableRowGroup ||
          CssKeywords.tableHeaderGroup ||
          CssKeywords.tableFooterGroup:
        return childFlags;
      case CssKeywords.tableRow:
        if (!hidden) _deco(n, s, borders: false);
        return childFlags;
      case CssKeywords.tableCell:
        if (!hidden) _deco(n, s, borders: !_collapsed(s));
        _pseudo(n);
        return childFlags;
      case CssKeywords.block ||
          CssKeywords.listItem ||
          CssKeywords.flowRoot ||
          CssKeywords.inlineBlock ||
          CssKeywords.tableCaption:
        final before = _content;
        _Deco? deco;
        if (!hidden) {
          deco = _deco(n, s)?..minHeight = _styleHeight(s);
          if (mapped == CssKeywords.listItem) {
            final marker = listMarker(s[PropertyId.listStyleType], 1);
            if (marker != null && marker.trim().isNotEmpty) {
              _markers.putIfAbsent(styled.elementStyles[n], () => []).add(n);
              _content++;
            }
          }
        }
        // Bloco que colapsa as margens através de si quando vazio (como
        // `_closeBlock`): sem contexto próprio, sem borda/padding em cima
        // e embaixo, sem altura mínima.
        final overflow = _kw(s, PropertyId.overflow);
        final collapsible =
            mapped != CssKeywords.flowRoot &&
            mapped != CssKeywords.inlineBlock &&
            mapped != CssKeywords.tableCaption &&
            !isFloat &&
            (overflow == CssKeywords.visible ||
                overflow == CssKeywords.clip ||
                overflow < 0) &&
            _zeroLength(s[PropertyId.borderTopWidth]) &&
            _zeroLength(s[PropertyId.borderBottomWidth]) &&
            _zeroLength(s[PropertyId.paddingTop]) &&
            _zeroLength(s[PropertyId.paddingBottom]) &&
            !_hasMinHeight(s);
        _opened.add(
          _Open(
            n,
            before,
            collapsible ? deco : null,
            // Float sem fundo nem borda e sem conteúdo não pinta nada nem
            // ocupa o fluxo: não é conteúdo do pai (o layout não segura
            // página por ele; P1, Ruling T17c).
            content: !collapsible && !(isFloat && deco == null),
            maybeBefore: _maybe,
            imagesBefore: _maybeImages.length,
            floatBefore: _floatContent,
            isFloat: isFloat,
            clearBefore: _clears,
          ),
        );
        _pseudo(n);
        return childFlags;
      default:
        _pseudo(n);
        return childFlags;
    }
  }

  /// [s] tem `clear` e não é float (um float com `clear` não faz o bloco
  /// crescer).
  bool _clearsFloats(ComputedStyle s) {
    final c = _kw(s, PropertyId.clear);
    if (c < 0 || c == CssKeywords.none) return false;
    final f = _kw(s, PropertyId.float);
    return f < 0 || f == CssKeywords.none;
  }

  bool _collapsed(ComputedStyle s) =>
      _kw(s, PropertyId.borderCollapse) == CssKeywords.collapse;

  /// Largura da borda de baixo de [s] > 0, e `hidden` (que no modelo
  /// colapsado suprime a linha).
  (bool, bool) _bottomOf(ComputedStyle? s) {
    if (s == null) return (false, false);
    final hidden = _kw(s, PropertyId.borderBottomStyle) == CssKeywords.hidden;
    final px = _px(s[PropertyId.borderBottomWidth]);
    return (!hidden && px.isFinite && px > 0, hidden);
  }

  /// A linha de baixo da grade da tabela colapsada [table] (estilo [s]) tem
  /// largura: a borda de baixo da tabela, da última linha (a do primeiro
  /// `tfoot`, que vai para o fim, ou a última dos demais grupos e linhas
  /// soltas), do grupo dela ou de uma célula dela — sem `hidden` na tabela,
  /// na linha ou no grupo. Percorre só os grupos, as linhas e as células.
  bool _collapsedBottom(int table, ComputedStyle s) {
    final (own, ownHidden) = _bottomOf(s);
    if (ownHidden) return false;
    var footer = -1;
    var lastRow = -1;
    var lastGroup = -1;
    var footerRow = -1;
    var header = -1;
    for (var c = tree.firstChildOf(table); c != -1; c = tree.nextSiblingOf(c)) {
      if (tree.kindOf(c) != NodeKind.element) continue;
      final cs = _style(c);
      if (cs == null) continue;
      final d = _kw(cs, PropertyId.display);
      if (d == CssKeywords.tableRow) {
        lastRow = c;
        lastGroup = -1;
        continue;
      }
      final isFooter = d == CssKeywords.tableFooterGroup;
      final isHeader = d == CssKeywords.tableHeaderGroup;
      if (!isFooter && !isHeader && d != CssKeywords.tableRowGroup) continue;
      var row = -1;
      for (var r = tree.firstChildOf(c); r != -1; r = tree.nextSiblingOf(r)) {
        if (tree.kindOf(r) != NodeKind.element) continue;
        final rs = _style(r);
        if (rs != null && _kw(rs, PropertyId.display) == CssKeywords.tableRow) {
          row = r;
        }
      }
      if (row == -1) continue;
      if (isFooter && footer == -1) {
        footer = c;
        footerRow = row;
      } else if (isHeader && header == -1) {
        // O primeiro `thead` vai para o topo: só é o último sem outros.
        header = c;
        if (lastRow == -1) {
          lastRow = row;
          lastGroup = c;
        }
      } else {
        lastRow = row;
        lastGroup = c;
      }
    }
    if (footer != -1) {
      lastRow = footerRow;
      lastGroup = footer;
    }
    if (lastRow == -1) return own;
    final (rowBottom, rowHidden) = _bottomOf(_style(lastRow));
    final (groupBottom, groupHidden) = lastGroup == -1
        ? (false, false)
        : _bottomOf(_style(lastGroup));
    if (rowHidden || groupHidden) return false;
    if (own || rowBottom || groupBottom) return true;
    for (
      var cell = tree.firstChildOf(lastRow);
      cell != -1;
      cell = tree.nextSiblingOf(cell)
    ) {
      if (tree.kindOf(cell) != NodeKind.element) continue;
      final cs = _style(cell);
      if (cs == null || _kw(cs, PropertyId.display) != CssKeywords.tableCell) {
        continue;
      }
      if (_bottomOf(cs).$1) return true;
    }
    return false;
  }

  void _text(int n, int flags) {
    final parent = tree.parentOf(n);
    final s = _style(parent);
    if (s == null) return;
    if (tree.textEndOf(n) == tree.textStartOf(n)) return;
    if (_hidden(s) || flags & _zeroBox != 0) return;
    final fs = s[PropertyId.fontSize];
    if (fs is CssLength && _px(fs) == 0) return;
    final t = tree.textOf(n);
    if (flags & _inAnnotation != 0) {
      if (t.trim().isNotEmpty) {
        _generated.add(_Generated(n, t, 'anotação de ruby'));
        _content++;
      }
      return;
    }
    _texts.add(n);
    for (var k = 0; k < t.length; k++) {
      if (!_blank(t.codeUnitAt(k))) {
        _content++;
        break;
      }
    }
  }

  void _pseudo(int element) {
    for (final kind in const [PseudoElement.before, PseudoElement.after]) {
      final text = styled.generatedTextOf(element, kind);
      if (text == null) continue;
      final style = styled.pseudoStyleOf(element, kind);
      if (style == null) continue;
      final ps = styles[style];
      if (_kw(ps, PropertyId.display) == CssKeywords.none) continue;
      // Clearfix: com qualquer `content` (também `""`), oculto ou não.
      if (_clearsFloats(ps)) _clears++;
      if (text.trim().isEmpty) continue;
      if (_hidden(ps)) continue;
      _generated.add(
        _Generated(element, text, '::${kind.name} de ${_name(element)}'),
      );
      _content++;
    }
  }

  /// `<svg>`: capa se a única coisa visível é um `<image>` com `href`
  /// (como `_svgImage` do construtor).
  void _svg(int svg, ComputedStyle? s) {
    var visible = 0;
    var image = -1;
    final stack = <int>[];
    for (var c = tree.firstChildOf(svg); c != -1; c = tree.nextSiblingOf(c)) {
      stack.add(c);
    }
    // A ordem não importa: só se conta.
    while (stack.isNotEmpty && visible <= 1) {
      final n = stack.removeLast();
      switch (tree.kindOf(n)) {
        case NodeKind.text:
          if (tree.textOf(n).trim().isNotEmpty) visible++;
        case NodeKind.element:
          final es = _style(n);
          if (es != null && _kw(es, PropertyId.display) == CssKeywords.none) {
            continue;
          }
          if (tree.namespaceOf(n) != Namespaces.svg) {
            visible++;
            continue;
          }
          switch (tree.localNameOf(n)) {
            case 'g' || 'a' || 'switch' || 'svg':
              for (
                var c = tree.firstChildOf(n);
                c != -1;
                c = tree.nextSiblingOf(c)
              ) {
                stack.add(c);
              }
            case 'defs' ||
                'title' ||
                'desc' ||
                'metadata' ||
                'style' ||
                'script' ||
                'clipPath' ||
                'mask' ||
                'pattern' ||
                'symbol' ||
                'marker' ||
                'filter' ||
                'linearGradient' ||
                'radialGradient':
              break;
            case 'image':
              visible++;
              image = n;
            default:
              visible++;
          }
        default:
          break;
      }
    }
    final href = visible == 1 && image != -1 ? _svgHref(image) : null;
    if (href != null) {
      _images.add(_Image(svg, href, true, null));
    } else {
      _images.add(_Image(svg, documentPath, false, null));
    }
    if (s != null) _deco(svg, s);
  }

  String? _svgHref(int image) {
    final href =
        tree.attribute(image, Namespaces.none, 'href') ??
        tree.attribute(image, Namespaces.xlink, 'href');
    if (href == null || href.trim().isEmpty) return null;
    return _resolve(href.trim());
  }

  static int _mapDisplay(int display) => switch (display) {
    CssKeywords.flex ||
    CssKeywords.grid ||
    CssKeywords.runIn => CssKeywords.block,
    CssKeywords.inlineFlex || CssKeywords.inlineGrid => CssKeywords.inlineBlock,
    CssKeywords.block ||
    CssKeywords.listItem ||
    CssKeywords.flowRoot ||
    CssKeywords.inlineBlock ||
    CssKeywords.table ||
    CssKeywords.inlineTable ||
    CssKeywords.tableRowGroup ||
    CssKeywords.tableHeaderGroup ||
    CssKeywords.tableFooterGroup ||
    CssKeywords.tableRow ||
    CssKeywords.tableCell ||
    CssKeywords.tableColumn ||
    CssKeywords.tableColumnGroup ||
    CssKeywords.tableCaption ||
    CssKeywords.contents ||
    CssKeywords.ruby => display,
    _ => CssKeywords.inline,
  };

  static bool _isTableInternal(int display) =>
      display == CssKeywords.tableRowGroup ||
      display == CssKeywords.tableHeaderGroup ||
      display == CssKeywords.tableFooterGroup ||
      display == CssKeywords.tableRow ||
      display == CssKeywords.tableCell ||
      display == CssKeywords.tableColumn ||
      display == CssKeywords.tableColumnGroup ||
      display == CssKeywords.tableCaption;

  // -------------------------------------------------------- conferência

  /// Como [r] aparece na página de recorte [clip] (na vertical; na
  /// horizontal tem de estar inteiro): 0 fora, 1 em parte (cortado na
  /// borda de cima ou de baixo), 2 inteiro.
  static int _shown(LayoutRect r, LayoutRect clip) {
    const eps = 0.5;
    // Na horizontal, inteiro na página (Task 21b, I2 e Ruling r6).
    if (!_crossesH(r, clip)) return 0;
    final top = r.top;
    final bottom = r.top + r.height;
    // Altura ~0 (fonte de 1e-9 px, `line-height: 0`): um ponto, mostrado só
    // em `[topo, pé)` — exatamente no pé do recorte ele é o topo da página
    // seguinte (o float cortado repete o conteúdo inteiro em cada página,
    // e a folga contaria o mesmo ponto nas duas; Ruling T17b).
    if (r.height < kPointHeight) {
      const tiny = kPointTolerance;
      return top >= clip.top - tiny && top < clip.bottom - tiny ? 2 : 0;
    }
    if (top >= clip.top - eps && bottom <= clip.bottom + eps) return 2;
    if (bottom > clip.top + eps && top < clip.bottom - eps) return 1;
    return 0;
  }

  /// [r] está inteiro no recorte [clip] na horizontal (com folga de
  /// arredondamento): um trecho ou uma caixa cortada na borda esquerda ou
  /// direita conta como não mostrada (Task 21b, Ruling r6) — o corte só
  /// vale sob `layout.oversizedContent`, que torna a falta exceção.
  static bool _crossesH(LayoutRect r, LayoutRect clip) {
    const eps = 0.5;
    return r.left >= clip.left - eps && r.left + r.width <= clip.right + eps;
  }

  void _checkTexts() {
    // Cobertura por nó: quantas vezes cada unidade UTF-16 aparece inteira
    // numa página ([full]) e se está coberta ([any]). Na vertical, um
    // trecho só conta como coberto se aparece inteiro em alguma página, ou
    // se as partes visíveis dele nas páginas (fatias de um float ou de uma
    // linha cortada no pé que continua no topo da seguinte), unidas na
    // altura do trecho, cobrem a altura dele: uma linha cortada na borda de cima ou de baixo, sem o resto em
    // outra página, é falta (a isenção é a faixa sob
    // `layout.oversizedContent`). Trecho fora do recorte da página não
    // conta.
    final full = <int, Uint8List>{};
    final any = <int, Uint8List>{};
    for (final n in _texts) {
      full[n] = Uint8List(tree.textEndOf(n) - tree.textStartOf(n));
      any[n] = Uint8List(tree.textEndOf(n) - tree.textStartOf(n));
    }
    // Partes visíveis de trechos cortados: (nó, início, fim) → (faixas
    // visíveis, relativas ao topo do trecho; altura do trecho). A mesma
    // parte vista duas vezes (duas páginas, ou dois lugares) conta uma.
    final parts = <(int, int, int), (List<(double, double)>, double)>{};
    void cover(int node, int start, int end) {
      final seenAny = any[node]!;
      final last = end < seenAny.length ? end : seenAny.length;
      for (var k = start < 0 ? 0 : start; k < last; k++) {
        seenAny[k] = 1;
      }
    }

    for (final page in pages) {
      final seen = <(int, int, int, double, double)>{};
      for (final p in page.positions) {
        final counts = full[p.node];
        if (counts == null || p.end <= p.start) continue;
        final shown = _shown(p.rect, page.clip);
        if (shown == 0) continue;
        if (!seen.add((p.node, p.start, p.end, p.rect.left, p.rect.top))) {
          continue;
        }
        if (shown == 1) {
          final top = math.max(p.rect.top, page.clip.top);
          final bottom = math.min(p.rect.bottom, page.clip.bottom);
          if (bottom <= top) continue;
          final key = (p.node, p.start, p.end);
          final (list, _) = parts[key] ??= (
            <(double, double)>[],
            p.rect.height,
          );
          list.add((top - p.rect.top, bottom - p.rect.top));
          continue;
        }
        cover(p.node, p.start, p.end);
        final end = p.end < counts.length ? p.end : counts.length;
        for (var k = p.start < 0 ? 0 : p.start; k < end; k++) {
          if (counts[k] < 255) counts[k]++;
        }
      }
    }
    for (final MapEntry(key: (node, start, end), value: (list, height))
        in parts.entries) {
      // Comprimento da união das faixas.
      list.sort((a, b) => a.$1.compareTo(b.$1));
      var union = 0.0;
      var lo = double.negativeInfinity;
      var hi = double.negativeInfinity;
      for (final (a, b) in list) {
        if (a > hi) {
          if (hi > lo) union += hi - lo;
          lo = a;
          hi = b;
        } else if (b > hi) {
          hi = b;
        }
      }
      if (hi > lo) union += hi - lo;
      if (union >= height - 0.5) {
        cover(node, start, end);
      }
    }
    for (final n in _texts) {
      final counts = full[n]!;
      final seenAny = any[n]!;
      final text = tree.textOf(n);
      var hole = -1;
      var exempt = -1;
      var repeated = -1;
      final cut = _cutOf(n) != null;
      for (var k = 0; k < counts.length; k++) {
        if (_blank(text.codeUnitAt(k))) continue;
        if (seenAny[k] == 0 && hole < 0) {
          // Isenção estreita: só o caractere dentro de uma faixa cortada
          // (ou no próprio nó cortado, sem faixa).
          if (cut || _cutRangeOf(n, k) != null) {
            if (exempt < 0) exempt = k;
          } else {
            hole = k;
          }
        }
        if (counts[k] > 1 && repeated < 0) repeated = k;
      }
      if (hole >= 0) {
        _violations.add(
          ConservationIssue(
            n,
            ConservationKind.textHole,
            'texto sem linha a partir de $hole: ${_snippet(n, hole)}',
          ),
        );
      } else if (exempt >= 0) {
        _missing(
          n,
          ConservationKind.textHole,
          'texto sem linha a partir de $exempt: ${_snippet(n, exempt)}',
          offset: exempt,
        );
      }
      if (repeated >= 0) {
        _violations.add(
          ConservationIssue(
            n,
            ConservationKind.textRepeated,
            'texto repetido em $repeated (${counts[repeated]}×): '
            '${_snippet(n, repeated)}',
          ),
        );
      }
    }
  }

  /// Cada trecho de texto visível cai numa linha pintada da mesma página;
  /// a mesma linha não é pintada inteira duas vezes.
  void _checkPainted() {
    if (_texts.isEmpty) return;
    final wanted = _texts.toSet();
    final unpaintedAt = <int, int>{};
    final unpainted = <int, String>{};
    // Linha pintada inteira: (parágrafo, índice) → vezes; e o nó achado.
    final paintedTimes = Map<MeasuredParagraph, Map<int, int>>.identity();
    final paintedNode = Map<MeasuredParagraph, Map<int, int>>.identity();
    for (var pi = 0; pi < pages.length; pi++) {
      final page = pages[pi];
      final lines = <_PaintedLine>[];
      for (final item in page.items) {
        if (item is! TextLinesItem) continue;
        if (item.paragraph < 0 || item.paragraph >= page.paragraphs.length) {
          continue;
        }
        final m = page.paragraphs[item.paragraph];
        final last = item.firstLine + item.lineCount;
        for (var i = item.firstLine; i < last && i < m.lineCount; i++) {
          final info = m.lineAt(i);
          final rect = LayoutRect(
            item.dx + info.left,
            item.dy + info.top,
            info.width < 0 ? 0 : info.width,
            info.height,
          );
          lines.add(_PaintedLine(m, i, rect));
          if (_shown(rect, page.clip) == 2) {
            final times = paintedTimes[m] ??= {};
            times[i] = (times[i] ?? 0) + 1;
          }
        }
      }
      lines.sort((a, b) => a.rect.top.compareTo(b.rect.top));
      var maxHeight = 0.0;
      for (final l in lines) {
        if (l.rect.height > maxHeight) maxHeight = l.rect.height;
      }
      final tops = Float64List(lines.length);
      for (var i = 0; i < lines.length; i++) {
        tops[i] = lines[i].rect.top;
      }
      for (final p in page.positions) {
        if (p.end <= p.start || !wanted.contains(p.node)) continue;
        if (_shown(p.rect, page.clip) == 0) continue;
        final line = _paintedAt(lines, tops, maxHeight, p.rect);
        if (line == null) {
          unpaintedAt.putIfAbsent(p.node, () => p.start);
          unpainted.putIfAbsent(
            p.node,
            () =>
                'trecho ${p.start}..${p.end} sem linha pintada na página '
                '$pi: ${_snippet(p.node, p.start)}',
          );
        } else {
          (paintedNode[line.paragraph] ??= {})[line.index] = p.node;
        }
      }
    }
    for (final MapEntry(key: n, value: reason) in unpainted.entries) {
      _missing(
        n,
        ConservationKind.textUnpainted,
        reason,
        offset: unpaintedAt[n] ?? 0,
      );
    }
    for (final MapEntry(key: m, value: times) in paintedTimes.entries) {
      for (final MapEntry(key: i, value: count) in times.entries) {
        if (count < 2) continue;
        final node = paintedNode[m]?[i] ?? -1;
        _violations.add(
          ConservationIssue(
            node,
            ConservationKind.textRepeated,
            'linha $i de um parágrafo pintada inteira $count×'
            '${node >= 0 ? ': ${_snippet(node, 0)}' : ''}',
          ),
        );
      }
    }
  }

  /// A linha pintada (de [lines], em ordem de [tops]) que contém o centro
  /// vertical de [r] e o cruza na horizontal, ou `null`.
  static _PaintedLine? _paintedAt(
    List<_PaintedLine> lines,
    Float64List tops,
    double maxHeight,
    LayoutRect r,
  ) {
    const eps = 0.5;
    final cy = r.top + r.height / 2;
    // Primeira linha com topo ≥ cy − maxHeight − eps (busca binária).
    var lo = 0;
    var hi = tops.length;
    final from = cy - maxHeight - eps;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (tops[mid] < from) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    for (var i = lo; i < lines.length && tops[i] <= cy + eps; i++) {
      final l = lines[i].rect;
      if (cy > l.top + l.height + eps) continue;
      if (r.left <= l.left + l.width + eps &&
          l.left <= r.left + r.width + eps) {
        return lines[i];
      }
    }
    return null;
  }

  void _checkImages() {
    final unreadable = <String>{};
    for (final d in diagnostics) {
      if (d.code != DiagnosticCodes.layoutImageUnreadable) continue;
      final i = d.message.indexOf(': ');
      if (i >= 0) unreadable.add(d.message.substring(i + 2));
    }
    if (_images.isEmpty) return;
    // Posição de cada imagem: (página, caixa).
    final spans = <int, List<(int, LayoutRect)>>{};
    final wanted = {for (final im in _images) im.node};
    for (var i = 0; i < pages.length; i++) {
      for (final p in pages[i].positions) {
        if (p.start == 0 &&
            p.end == 0 &&
            wanted.contains(p.node) &&
            _shown(p.rect, pages[i].clip) > 0) {
          spans.putIfAbsent(p.node, () => []).add((i, p.rect));
        }
      }
    }
    for (final im in _images) {
      final path = im.path;
      if (path != null && unreadable.contains(path)) {
        final alt = im.alt;
        if (alt != null && alt.trim().isNotEmpty) {
          _generated.add(_Generated(im.node, alt, 'alt de ${_name(im.node)}'));
        } else {
          _exceptions.add(
            ConservationIssue(
              im.node,
              ConservationKind.imageMissing,
              '${_name(im.node)} ilegível ($path) e sem alt '
              '(layout.imageUnreadable)',
            ),
          );
        }
        continue;
      }
      final at = spans[im.node];
      if (at == null) {
        _missing(
          im.node,
          ConservationKind.imageMissing,
          '${_name(im.node)} ($path) sem posição em nenhuma página',
        );
        continue;
      }
      if (!im.paintable) continue;
      var painted = false;
      for (final (page, rect) in at) {
        if (_imageIn(page, rect, path)) {
          painted = true;
          break;
        }
      }
      if (!painted) {
        _missing(
          im.node,
          ConservationKind.imageMissing,
          '${_name(im.node)} ($path) com posição mas sem ImageItem',
        );
      }
    }
  }

  /// Grade das [ImageItem] de cada página, pelo centro (montada uma vez
  /// por página, sob demanda).
  final Map<int, Map<int, List<ImageItem>>> _imageGrids = {};

  static const double _cell = 64;

  static int _bucket(int bx, int by) => bx * 1000003 + by;

  /// Se a página [page] tem um [ImageItem] de [path] (qualquer, sem ele)
  /// dentro de [rect]: só as células da grade que [rect] cobre.
  bool _imageIn(int page, LayoutRect rect, String? path) {
    final grid = _imageGrids.putIfAbsent(page, () {
      final g = <int, List<ImageItem>>{};
      for (final item in pages[page].items) {
        if (item is! ImageItem) continue;
        final r = item.rect;
        final bx = ((r.left + r.width / 2) / _cell).floor();
        final by = ((r.top + r.height / 2) / _cell).floor();
        (g[_bucket(bx, by)] ??= []).add(item);
      }
      return g;
    });
    if (grid.isEmpty) return false;
    final x0 = ((rect.left - 0.5) / _cell).floor();
    final x1 = ((rect.left + rect.width + 0.5) / _cell).floor();
    final y0 = ((rect.top - 0.5) / _cell).floor();
    final y1 = ((rect.top + rect.height + 0.5) / _cell).floor();
    bool matches(ImageItem item) =>
        (path == null || item.path == path) && _within(item.rect, rect);
    if ((x1 - x0 + 1) * (y1 - y0 + 1) > grid.length) {
      // Caixa maior que a grade ocupada: percorre as células ocupadas.
      for (final list in grid.values) {
        if (list.any(matches)) return true;
      }
      return false;
    }
    for (var bx = x0; bx <= x1; bx++) {
      for (var by = y0; by <= y1; by++) {
        final list = grid[_bucket(bx, by)];
        if (list != null && list.any(matches)) return true;
      }
    }
    return false;
  }

  static bool _within(LayoutRect inner, LayoutRect outer) =>
      inner.left >= outer.left - 0.5 &&
      inner.top >= outer.top - 0.5 &&
      inner.right <= outer.right + 0.5 &&
      inner.bottom <= outer.bottom + 0.5;

  void _checkDecorations() {
    if (_decos.isEmpty) return;
    final unreadable = <String>{};
    for (final d in diagnostics) {
      if (d.code != DiagnosticCodes.layoutImageUnreadable) continue;
      final i = d.message.indexOf(': ');
      if (i >= 0) unreadable.add(d.message.substring(i + 2));
    }
    for (final im in _images) {
      if (im.path == null || !unreadable.contains(im.path)) continue;
      for (final d in _decos) {
        if (d.node == im.node) d.expected = false;
      }
    }
    for (final d in _decos) {
      final only = d.onlyImages;
      if (only != null && only.every(unreadable.contains)) d.expected = false;
    }
    final wanted = <int, _Deco>{};
    for (final d in _decos) {
      if (!d.expected) continue;
      assert(!wanted.containsKey(d.node), 'nó ${d.node} com duas decorações');
      wanted[d.node] = d;
    }
    if (wanted.isEmpty) return;
    // Itens visíveis de cada caixa esperada: a página, o item, se o lado
    // de baixo e o de cima ficam dentro do recorte.
    final found = <int, List<(int, BoxDecorationItem, bool, bool)>>{};
    for (var pi = 0; pi < pages.length; pi++) {
      final page = pages[pi];
      for (final item in page.items) {
        if (item is! BoxDecorationItem || !wanted.containsKey(item.node)) {
          continue;
        }
        final r = item.rect;
        if (!_decoShown(r, page.clip)) continue;
        const eps = 0.5;
        (found[item.node] ??= []).add((
          pi,
          item,
          r.top + r.height <= page.clip.bottom + eps,
          r.top >= page.clip.top - eps,
        ));
      }
    }
    for (final d in wanted.values) {
      final items = found[d.node];
      if (items == null) {
        _decoMissing(d, 'nenhum item visível');
        continue;
      }
      // Páginas seguidas: um fragmento do meio que some deixa um buraco
      // (só quando o meio pinta algo: fundo, ou borda dos lados fora do
      // modelo colapsado).
      final middle =
          d.hasBackground ||
          (!d.collapsed && (d.sides[1].width > 0 || d.sides[3].width > 0));
      for (var k = 1; middle && k < items.length; k++) {
        final gap = items[k].$1 - items[k - 1].$1;
        if (gap > 1) {
          _decoMissing(
            d,
            'fragmento ausente entre as páginas ${items[k - 1].$1} e '
            '${items[k].$1}',
          );
          break;
        }
      }
      if (d.collapsed) {
        // Tabela com bordas colapsadas: o fundo e as linhas de fora da
        // grade dos lados em que ela tem borda (o traço é centrado na linha
        // e pode passar do recorte: basta aparecer).
        if (d.hasBackground &&
            !items.any(
              (e) =>
                  e.$2.hasBackground &&
                  _paintedBackground(e.$2) == d.background,
            )) {
          _decoMissing(d, 'sem o fundo');
        }
        if (d.sides[0].width > 0 &&
            !items.any((e) => e.$2.sides[0].width > 0)) {
          _decoMissing(d, 'sem a linha de cima da grade');
        }
        if (d.bottomLine && !items.any((e) => e.$2.sides[2].width > 0)) {
          _decoMissing(d, 'sem a linha de baixo da grade');
        }
        if ((d.sides[1].width > 0 || d.sides[3].width > 0) &&
            !items.any((e) => e.$2.sides[3].width > 0)) {
          _decoMissing(d, 'sem as linhas dos lados da grade');
        }
        continue;
      }
      // Continuidade por página (Ruling T20 fix): o que um fragmento põe
      // abaixo do recorte tem de aparecer na página seguinte. Fragmento
      // refeito (topo no recorte): nada pode passar do pé, salvo no último
      // (fim recortado). Fragmento deslocado (o mesmo retângulo, mais
      // acima — floats, faixas da rolagem): o que fica acima do recorte é
      // o que as páginas anteriores mostraram. Só vale quando o meio da
      // caixa pinta (fundo, bordas laterais).
      for (var k = 0; middle && k < items.length; k++) {
        final (pi, item, _, _) = items[k];
        final clip = pages[pi].clip;
        final r = item.rect;
        final above = math.max(0.0, clip.top - r.top);
        final below = math.max(0.0, r.bottom - clip.bottom);
        final shown = math.max(0.0, r.height - above - below);
        if (below <= 0.5) continue;
        if (k + 1 < items.length && items[k + 1].$1 == pi + 1) {
          final (ni, next, _, _) = items[k + 1];
          final nextAbove = math.max(0.0, pages[ni].clip.top - next.rect.top);
          // Deslocado: acima do recorte, o que esta página mostrou — também
          // quando ela mostrou menos de 0,5 px (a caixa começa no pé): aí o
          // seguinte é o mesmo retângulo (a mesma altura), mais acima.
          if ((nextAbove > 0.5 || (next.rect.height - r.height).abs() <= 0.5) &&
              (nextAbove - (above + shown)).abs() <= 0.5) {
            continue;
          }
        }
        final what =
            '${below.toStringAsFixed(1)} px abaixo do fim da página $pi não '
            'aparecem na seguinte';
        _decoMissingUnlessCut(d, what, [pi]);
        break;
      }
      // Altura coberta: a soma das partes visíveis (no recorte) não é menor
      // que a altura mínima do estilo — uma página com um pedaço da caixa
      // que não saiu deixa a soma curta. Só quando o meio pinta: uma caixa
      // só com borda de cima/baixo não mostra o padding (não pinta nada
      // ali), e as bordas são conferidas à parte.
      if (d.minHeight > 0 && middle) {
        var covered = 0.0;
        for (final (pi, item, _, _) in items) {
          final clip = pages[pi].clip;
          final r = item.rect;
          final a = r.top > clip.top ? r.top : clip.top;
          final b = r.bottom < clip.bottom ? r.bottom : clip.bottom;
          if (b > a) covered += b - a;
        }
        if (covered < d.minHeight - 0.5) {
          _decoMissing(
            d,
            'altura visível ${covered.toStringAsFixed(1)} px de no mínimo '
            '${d.minHeight.toStringAsFixed(1)} px',
          );
        }
      }
      final signature = items.any(
        (e) =>
            (e.$2.hasBackground || !d.hasBackground) &&
            _paintedBackground(e.$2) == d.background &&
            _sameSide(e.$2.sides[1], 1, d.sides[1]) &&
            _sameSide(e.$2.sides[3], 3, d.sides[3]),
      );
      if (!signature) {
        _decoMissing(d, 'nenhum item com o fundo e os lados esperados');
        continue;
      }
      if (d.sides[0].width > 0 &&
          !items.any((e) => _sameSide(e.$2.sides[0], 0, d.sides[0]) && e.$4)) {
        // A borda de cima cai abaixo do pé da primeira página em que a
        // caixa aparece (ou da anterior) só sob um corte de último recurso.
        final first = items.first.$1;
        _decoMissingUnlessCut(d, 'sem o começo (borda de cima) na página', [
          first,
          if (first > 0) first - 1,
        ]);
      }
      if (d.sides[2].width > 0 &&
          !items.any((e) => _sameSide(e.$2.sides[2], 2, d.sides[2]) && e.$3)) {
        _decoMissing(d, 'sem o fim (borda de baixo) na página');
      }
    }
  }

  /// Fundo/borda em [r] aparece na página de recorte [clip] (na vertical);
  /// um item de altura ~0 (até a folga comum do layout, [kLayoutEpsilon]:
  /// fonte de 1e-9 px) é um ponto e conta se está dentro (P1, Ruling T17c).
  /// A folga é a do layout, não a do ponto de texto ([kPointHeight]): é
  /// com ela que o layout decide se uma fatia de caixa pinta na página
  /// (`_paintsIn`); um texto mais baixo que [kPointHeight] é um ponto
  /// porque não mostra glifo, e uma fatia de borda de 0,3 px mostra.
  static bool _decoShown(LayoutRect r, LayoutRect clip) {
    const eps = 0.5;
    if (!_crossesH(r, clip)) return false;
    if (r.height <= kLayoutEpsilon) {
      return r.top >= clip.top - eps && r.top <= clip.bottom + eps;
    }
    return r.top + r.height > clip.top + kLayoutEpsilon &&
        r.top < clip.bottom - kLayoutEpsilon;
  }

  /// O motivo de um corte VERTICAL de último recurso (linha, átomo,
  /// célula ou float mais alto que a página — não os marcados como só
  /// horizontais, `&axis=x`) que cobre uma posição mostrada na página [pi] **dentro da
  /// subárvore de [box]**, ou `null`: só a caixa em volta do conteúdo
  /// recortado vai junto com o recorte (Ruling T20 r2, N1).
  String? _verticalCutInside(int pi, int box) {
    if (_cutRanges.isEmpty && _oversized.isEmpty) return null;
    for (final s in pages[pi].positions) {
      if (!_inSubtree(s.node, box)) continue;
      final own = _cutOf(s.node);
      if (own != null && !_horizontalNodes.contains(s.node)) return own;
      for (final (range, message, horizontal) in _cutRanges) {
        if (horizontal) continue;
        if (rangeContains(range, s.node, s.start)) return message;
      }
    }
    return null;
  }

  /// [node] é [box] ou descende dele.
  bool _inSubtree(int node, int box) {
    for (var n = node; n >= 0; n = tree.parentOf(n)) {
      if (n == box) return true;
      if (n < box) return false;
    }
    return false;
  }

  /// Como [_decoMissing], mas exceção se uma das páginas [pis] tem um
  /// corte vertical de último recurso dentro da caixa
  /// ([_verticalCutInside]).
  void _decoMissingUnlessCut(_Deco d, String what, List<int> pis) {
    for (final pi in pis) {
      final cut = _verticalCutInside(pi, d.node);
      if (cut == null) continue;
      _exceptions.add(
        ConservationIssue(
          d.node,
          ConservationKind.decorationMissing,
          'fundo/borda de ${_name(d.node)}#${d.node}: $what '
          '(layout.oversizedContent: $cut)',
        ),
      );
      return;
    }
    _decoMissing(d, what);
  }

  void _decoMissing(_Deco d, String what) {
    _missing(
      d.node,
      ConservationKind.decorationMissing,
      'fundo/borda de ${_name(d.node)}#${d.node} '
      '(fundo ${d.background?.toRadixString(16)}, lados ${d.sides}): $what',
    );
  }

  void _checkMarkers() {
    if (_markers.isEmpty) return;
    final have = <int, int>{};
    // Itens com o marcador ligado a eles; estilos com algum marcador sem
    // nó (ligação desconhecida) caem na contagem.
    final owners = <int>{};
    final unlinked = <int>{};
    for (final page in pages) {
      for (final item in page.items) {
        if (item is ListMarkerItem) {
          have[item.style] = (have[item.style] ?? 0) + 1;
          if (item.node >= 0) {
            owners.add(item.node);
          } else {
            unlinked.add(item.style);
          }
        }
      }
    }
    for (final MapEntry(key: style, value: items) in _markers.entries) {
      final n = have[style] ?? 0;
      if (!unlinked.contains(style)) {
        // Cada item sem marcador é cobrado por si (isento só se está ele
        // mesmo sob um corte de último recurso).
        for (final li in items) {
          if (owners.contains(li)) continue;
          _missing(
            li,
            ConservationKind.markerMissing,
            'item de lista <li>#$li sem marcador (estilo $style)',
          );
        }
        continue;
      }
      if (n >= items.length) continue;
      // A falta é isenta se há itens sob um corte de último recurso (o
      // resto de um conteúdo local além do teto não é posto) para
      // cobri-la: relatada no primeiro deles; senão, no primeiro item.
      final cut = [
        for (final li in items)
          if (_cutOf(li) != null || _cutRangeOf(li, 0) != null) li,
      ];
      _missing(
        cut.length >= items.length - n ? cut.first : items.first,
        ConservationKind.markerMissing,
        '${items.length} item(ns) de lista e $n marcador(es) no estilo '
        '$style (${items.take(5).map((e) => '<li>#$e').join(', ')})',
      );
    }
  }

  static String _normalize(String s) {
    final b = StringBuffer();
    for (final r in s.runes) {
      if (_blank(r) || r == 0xAD || r == 0xFFFC || r == 0xA0) continue;
      b.writeCharCode(r);
    }
    return b.toString().toLowerCase();
  }

  static const int _hashMod = 2147483647; // 2^31 − 1
  static const int _hashBase = 257;

  /// Ocorrências (sobrepostas) em [text] das cadeias [wants], todas de
  /// comprimento [length]: uma passada com hash deslizante (Rabin–Karp),
  /// comparando o texto só quando o hash bate.
  static Map<String, int> _occurrences(
    String text,
    int length,
    Set<String> wants,
  ) {
    final found = <String, int>{};
    if (length > text.length) return found;
    int hashOf(String t, int from) {
      var h = 0;
      for (var i = from; i < from + length; i++) {
        h = (h * _hashBase + t.codeUnitAt(i)) % _hashMod;
      }
      return h;
    }

    final hashes = <int>{for (final w in wants) hashOf(w, 0)};
    var pow = 1;
    for (var i = 1; i < length; i++) {
      pow = pow * _hashBase % _hashMod;
    }
    var h = hashOf(text, 0);
    for (var i = 0; ; i++) {
      if (hashes.contains(h)) {
        final sub = text.substring(i, i + length);
        if (wants.contains(sub)) found[sub] = (found[sub] ?? 0) + 1;
      }
      if (i + length >= text.length) break;
      h = (h - text.codeUnitAt(i) * pow % _hashMod + _hashMod) % _hashMod;
      h = (h * _hashBase + text.codeUnitAt(i + length)) % _hashMod;
    }
    return found;
  }

  bool _checkGenerated() {
    final read = paragraphText;
    if (_generated.isEmpty) return read != null;
    if (read == null) return false;
    final painted = StringBuffer();
    for (final page in pages) {
      for (final item in page.items) {
        if (item is! TextLinesItem) continue;
        if (item.paragraph < 0 || item.paragraph >= page.paragraphs.length) {
          continue;
        }
        final p = page.paragraphs[item.paragraph];
        final text = read(p);
        if (text == null) return false;
        final last = item.firstLine + item.lineCount;
        for (var i = item.firstLine; i < last && i < p.lineCount; i++) {
          final line = p.lineAt(i);
          final s = line.start.clamp(0, text.length);
          final e = line.end.clamp(s, text.length);
          painted.write(text.substring(s, e));
        }
      }
    }
    final all = _normalize(painted.toString());
    // Quantas vezes cada texto é esperado, por comprimento.
    final byLength = <int, Map<String, int>>{};
    final firstOf = <String, _Generated>{};
    for (final g in _generated) {
      final want = _normalize(g.text);
      if (want.isEmpty) continue;
      final m = byLength[want.length] ??= {};
      m[want] = (m[want] ?? 0) + 1;
      firstOf.putIfAbsent(want, () => g);
    }
    for (final MapEntry(key: length, value: wants) in byLength.entries) {
      final found = _occurrences(all, length, wants.keys.toSet());
      for (final MapEntry(key: want, value: need) in wants.entries) {
        final have = found[want] ?? 0;
        if (have >= need) continue;
        final g = firstOf[want]!;
        _missing(
          g.node,
          ConservationKind.generatedMissing,
          '${g.what} "${g.text}" fora das linhas pintadas '
          '($need esperado(s), $have achado(s))',
        );
      }
    }
    return true;
  }
}
