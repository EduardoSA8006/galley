/// Estimativa de páginas (spec §8.7): total de páginas e progresso
/// imediatos para os capítulos ainda não paginados, corrigidos conforme o
/// layout exato avança. A estimativa **nunca** é usada como posição — só
/// dá números para exibir (total, porcentagem); `BookPaginator.pageOf`
/// continua só no índice exato.
///
/// Interface para o worker do SP6 (três peças, cada uma num lugar):
///
/// 1. **Isolate raiz** — [calibrate] com o medidor real (`dart:ui` só roda
///    no raiz): mede uma vez a amostra fixa [kCalibrationSample] por
///    estilo e devolve a [CharWidthCalibration] (em por caractere por
///    família, peso e itálico). Refazer quando mudarem as fontes do leitor
///    ou as do livro; os estilos a medir saem das chaves vistas nos
///    [ChapterStats] (`'<família>|<peso>|<itálico>'`) ou das fontes
///    principais do livro — chave não medida vale a média das medidas.
/// 2. **Isolate de estilo** — [chapterStats] logo depois do estilo (SP4) de
///    cada capítulo, em Dart puro: um registro por bloco de texto com a
///    fonte dominante e o número de caracteres. [ChapterStats] só tem
///    tipos simples (lista de registros de `String`, `double` e `int`) e
///    pode ser enviada entre isolates; o documento não precisa ficar.
/// 3. **Qualquer isolate** — [estimatePageCount] por capítulo, com a área
///    de conteúdo da configuração atual (`LayoutConfig.contentAreaFor(
///    config.margins)`; o `@page` de cada capítulo é ignorado). A lista de
///    páginas por capítulo vai para `BookPaginator.setEstimates` no raiz,
///    e de novo depois de cada `reconfigure` que mude tamanho, modo ou
///    fontes (a estimativa antiga fica valendo até lá).
///
/// O modelo é grosseiro de propósito: largura média por caractere,
/// quebra sem palavras (`ceil(largura do texto / largura da linha)`),
/// altura da linha do bloco, sem margens, imagens, tabelas nem
/// fragmentação. O erro é corrigido capítulo a capítulo pelo exato.
library;

import 'dart:math' as math;

import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/domain/computed_style.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/properties.dart';
import 'package:galley/src/features/style/domain/selector.dart'
    show PseudoElement;
import 'package:galley/src/features/style/domain/styled_document.dart';

/// em por caractere quando não há nenhuma calibração.
const double kDefaultEmPerChar = 0.5;

/// Tamanho da amostra de calibração, em unidades UTF-16.
const int kCalibrationSampleLength = 1000;

const List<String> _pangrams = [
  'Luís argüia à Júlia que «brações, fé, chá, óxido, pôr, zângão» eram '
      'palavras do português.',
  'The quick brown fox jumps over the lazy dog.',
  'Um pequeno jabuti xereta viu dez cegonhas felizes.',
  'Pack my box with five dozen liquor jugs.',
  'À noite, vovô Kowalsky vê o ímã cair no pé do pinguim queixoso e vovó '
      'põe açúcar no chá de tâmaras do jabuti feliz.',
  'How vexingly quick daft zebras jump!',
];

/// Amostra fixa de calibração: pangramas em português e inglês repetidos
/// até [kCalibrationSampleLength] caracteres.
final String kCalibrationSample = () {
  final b = StringBuffer();
  for (var i = 0; b.length < kCalibrationSampleLength; i++) {
    if (b.isNotEmpty) b.write(' ');
    b.write(_pangrams[i % _pangrams.length]);
  }
  return b.toString().substring(0, kCalibrationSampleLength);
}();

/// Chave da calibração: `'<família>|<peso>|<itálico>'`.
String calibrationKey(String family, int weight, bool italic) =>
    '$family|$weight|$italic';

/// Largura média de um caractere, em em (fração do tamanho da fonte), por
/// família, peso e itálico. Só tipos simples: pode ser enviada entre
/// isolates.
final class CharWidthCalibration {
  /// Calibração com [emPerChar] por chave [calibrationKey].
  CharWidthCalibration(Map<String, double> emPerChar)
    : _emPerChar = Map.unmodifiable(emPerChar),
      _average = emPerChar.isEmpty
          ? kDefaultEmPerChar
          : emPerChar.values.fold<double>(0, (a, b) => a + b) /
                emPerChar.length;

  final Map<String, double> _emPerChar;
  final double _average;

  /// Medidas por chave.
  Map<String, double> get emPerChar => _emPerChar;

  /// em por caractere de ([family], [weight], [italic]); ausente → a média
  /// das presentes (sem nenhuma, [kDefaultEmPerChar]).
  double emPerCharFor(String family, int weight, bool italic) =>
      _forKey(calibrationKey(family, weight, italic));

  double _forKey(String key) => _emPerChar[key] ?? _average;
}

/// Mede no isolate raiz (medidor real) [kCalibrationSample] em cada estilo
/// de [styles] e devolve a calibração: `maxIntrinsicWidth / (1000 ×
/// fontSize)`, com a primeira família de cada estilo, sem espaçamentos
/// extras. Estilos da mesma chave (tamanhos diferentes) entram na média.
/// Estilo sem família ou com tamanho não positivo é ignorado.
CharWidthCalibration calibrate(
  TextMeasurer measurer,
  List<TextStyleSpec> styles,
) {
  final sums = <String, double>{};
  final counts = <String, int>{};
  final sample = kCalibrationSample;
  for (final s in styles) {
    if (s.fontFamilies.isEmpty || !(s.fontSize > 0) || !s.fontSize.isFinite) {
      continue;
    }
    final style = TextStyleSpec(
      fontFamilies: s.fontFamilies,
      fontSize: s.fontSize,
      fontWeight: s.fontWeight,
      italic: s.italic,
      lineHeight: s.lineHeight,
      fontFeatures: s.fontFeatures,
      locale: s.locale,
    );
    final measured = measurer.layout(
      ParagraphSpec(
        text: sample,
        runs: [TextRunSpec(0, sample.length, style)],
        direction: TextDirectionSpec.ltr,
        baseStyle: style,
      ),
      1e9,
    );
    final width = measured.maxIntrinsicWidth;
    measured.dispose();
    final em = width / (sample.length * s.fontSize);
    if (!em.isFinite || em <= 0) continue;
    final key = calibrationKey(s.fontFamilies.first, s.fontWeight, s.italic);
    sums[key] = (sums[key] ?? 0) + em;
    counts[key] = (counts[key] ?? 0) + 1;
  }
  return CharWidthCalibration({
    for (final e in sums.entries) e.key: e.value / counts[e.key]!,
  });
}

/// Estatística de texto de um capítulo para a estimativa: um registro por
/// linha de bloco — cada trecho contínuo de texto em linha entre bordas de
/// bloco ou quebras forçadas (`<br>`, `\n` em `pre`, `pre-wrap`,
/// `pre-line` e `break-spaces`) — com a fonte dominante (a que tem mais
/// caracteres): chave [calibrationKey], tamanho em px, altura da linha em
/// px e o número de caracteres depois de colapsar os espaços (0 numa linha
/// vazia entre quebras forçadas, que ainda ocupa uma linha). Só tipos
/// simples: pode ser enviada entre isolates.
final class ChapterStats {
  /// Estatística com [blocks]; [hasNonTextContent] marca imagens, SVG,
  /// MathML, tabelas e afins visíveis.
  const ChapterStats(this.blocks, {this.hasNonTextContent = false});

  /// Os registros, em ordem de documento.
  final List<(String key, double fontSize, double lineHeight, int chars)>
  blocks;

  /// O capítulo mostra conteúdo que não é texto (imagem, SVG, MathML,
  /// tabela, vídeo...): mesmo sem texto, ocupa ao menos uma página.
  final bool hasNonTextContent;
}

/// Elementos XHTML que mostram conteúdo sem texto.
const Set<String> _nonTextElements = {
  'img',
  'svg',
  'math',
  'video',
  'audio',
  'object',
  'embed',
  'canvas',
  'iframe',
  'table',
  'hr',
};

/// Calcula a [ChapterStats] de um capítulo (Dart puro, iterativo; roda no
/// isolate de estilo do SP6). Conta o texto dos elementos XHTML visíveis
/// do `<body>` (ou do elemento raiz) e o texto gerado de `::before` e
/// `::after`; `display: none` e o texto de elementos de outros namespaces
/// (SVG, MathML) ficam de fora — esses, como `<img>` e tabelas, só marcam
/// [ChapterStats.hasNonTextContent]. Espaços colapsam como em
/// `white-space: normal` (`pre`, `pre-wrap` e `break-spaces` contam todos;
/// `pre-line` colapsa os espaços e mantém as quebras) e os das bordas da
/// linha não contam. Documento e estilo incoerentes (número de nós
/// diferente) → sem registros.
ChapterStats chapterStats(ParsedDocument d, StyledDocument s) {
  final tree = d.tree;
  final elementStyles = s.elementStyles;
  if (elementStyles.length != tree.nodeCount) return const ChapterStats([]);
  final root = _bodyOf(tree);
  if (root < 0) return const ChapterStats([]);
  final acc = _BlockAccumulator(s);
  final rootStyle = elementStyles[root];
  if (rootStyle < 0 || acc.display(rootStyle) == CssKeywords.none) {
    return const ChapterStats([]);
  }
  if (tree.namespaceOf(root) != Namespaces.xhtml) {
    // Documento SVG (ou outro) inteiro: uma imagem.
    return const ChapterStats([], hasNonTextContent: true);
  }
  acc
    ..flush()
    ..generated(root, PseudoElement.before);
  // Pré-ordem iterativa; ao sair de um elemento, fecha o bloco dele.
  var n = tree.firstChildOf(root);
  while (n != -1 && n != root) {
    var descend = false;
    switch (tree.kindOf(n)) {
      case NodeKind.text:
        acc.text(tree.textOf(n), elementStyles[tree.parentOf(n)]);
      case NodeKind.element:
        final style = elementStyles[n];
        final visible = style < 0 || acc.display(style) != CssKeywords.none;
        if (!visible) break;
        final xhtml = tree.namespaceOf(n) == Namespaces.xhtml;
        final name = tree.localNameOf(n);
        if (!xhtml) {
          if (name == 'svg' || name == 'math') acc.nonText = true;
          break;
        }
        if (style < 0) break;
        if (_nonTextElements.contains(name)) acc.nonText = true;
        if (name == 'br') {
          acc.lineBreak(style);
          break;
        }
        if (isBlockLevelDisplay(acc.display(style))) acc.flush();
        acc.generated(n, PseudoElement.before);
        descend = true;
      case NodeKind.document:
        break;
    }
    if (descend && tree.firstChildOf(n) != -1) {
      n = tree.firstChildOf(n);
      continue;
    }
    if (descend) acc.leave(n);
    // Sobe fechando os elementos até achar um irmão seguinte.
    while (n != root && tree.nextSiblingOf(n) == -1) {
      n = tree.parentOf(n);
      if (n != root) acc.leave(n);
    }
    if (n == root) break;
    n = tree.nextSiblingOf(n);
  }
  acc
    ..generated(root, PseudoElement.after)
    ..flush();
  return ChapterStats(
    List.unmodifiable(acc.blocks),
    hasNonTextContent: acc.nonText,
  );
}

/// O `<body>` XHTML filho do elemento raiz; sem ele, o elemento raiz; sem
/// elemento, −1.
int _bodyOf(DocumentTree tree) {
  var docElement = -1;
  for (var c = tree.firstChildOf(0); c != -1; c = tree.nextSiblingOf(c)) {
    if (tree.kindOf(c) == NodeKind.element) {
      docElement = c;
      break;
    }
  }
  if (docElement < 0) return -1;
  for (
    var c = tree.firstChildOf(docElement);
    c != -1;
    c = tree.nextSiblingOf(c)
  ) {
    if (tree.kindOf(c) == NodeKind.element &&
        tree.namespaceOf(c) == Namespaces.xhtml &&
        tree.localNameOf(c) == 'body') {
      return c;
    }
  }
  return docElement;
}

/// `display` que abre/fecha um bloco de texto (os de nível de bloco e os
/// internos de tabela que contêm texto).
bool isBlockLevelDisplay(int display) =>
    display == CssKeywords.block ||
    display == CssKeywords.listItem ||
    display == CssKeywords.flowRoot ||
    display == CssKeywords.flex ||
    display == CssKeywords.grid ||
    display == CssKeywords.runIn ||
    display == CssKeywords.table ||
    display == CssKeywords.tableRowGroup ||
    display == CssKeywords.tableHeaderGroup ||
    display == CssKeywords.tableFooterGroup ||
    display == CssKeywords.tableRow ||
    display == CssKeywords.tableCell ||
    display == CssKeywords.tableCaption;

/// Fonte de um estilo para a estimativa.
typedef _Font = ({
  String key,
  double fontSize,
  double lineHeight,
  bool preserveSpaces,
  bool keepNewlines,
});

/// Acumula a linha de bloco corrente e fecha registros.
final class _BlockAccumulator {
  _BlockAccumulator(this.styled)
    : _fonts = List<_Font?>.filled(styled.styles.length, null);

  final StyledDocument styled;
  final List<_Font?> _fonts;
  final List<(String, double, double, int)> blocks = [];

  /// Viu conteúdo visível que não é texto.
  bool nonText = false;

  /// Caracteres da linha corrente por fonte (índice do estilo → contagem).
  final Map<int, int> _chars = {};
  int _total = 0;

  /// O último caractere contado foi um espaço colapsável (ou a linha
  /// ainda não tem texto: espaços iniciais não contam).
  bool _afterSpace = true;
  bool _trailingSpace = false;
  int _trailingStyle = -1;

  int display(int style) {
    final v = styled.styles[style][PropertyId.display];
    return v is CssKeyword ? v.id : CssKeywords.inline;
  }

  _Font _fontOf(int style) =>
      _fonts[style] ??= _buildFont(styled.styles[style]);

  static _Font _buildFont(ComputedStyle s) {
    final size = s[PropertyId.fontSize];
    final fontSize = size is CssLength && size.px.isFinite ? size.px : 0.0;
    final families = s[PropertyId.fontFamily];
    final family = families is CssFontFamilies && families.families.isNotEmpty
        ? families.families.first.name
        : '';
    final weight = switch (s[PropertyId.fontWeight]) {
      CssNumber(:final value) => value.round().clamp(1, 1000),
      CssKeyword(id: CssKeywords.bold) => 700,
      _ => 400,
    };
    final style = s[PropertyId.fontStyle];
    final italic =
        style is CssKeyword &&
        (style.id == CssKeywords.italic || style.id == CssKeywords.oblique);
    final lh = s[PropertyId.lineHeight];
    final lineHeight = switch (lh) {
      CssNumber(:final value) => value * fontSize,
      CssLength(:final px) => px,
      // `normal`: 1,2 × fs (o layout usa as métricas da fonte; ver
      // docs/PENDENCIAS.md).
      _ => 1.2 * fontSize,
    };
    final ws = s[PropertyId.whiteSpace];
    final wsId = ws is CssKeyword ? ws.id : CssKeywords.normal;
    final preserve =
        wsId == CssKeywords.pre ||
        wsId == CssKeywords.preWrap ||
        wsId == CssKeywords.breakSpaces;
    return (
      key: calibrationKey(family, weight, italic),
      fontSize: fontSize,
      lineHeight: lineHeight.isFinite && lineHeight > 0 ? lineHeight : 0.0,
      preserveSpaces: preserve,
      keepNewlines: preserve || wsId == CssKeywords.preLine,
    );
  }

  /// Soma o [text] com o estilo [style] à linha corrente; `\n` que o
  /// `white-space` mantém fecha a linha.
  void text(String text, int style) {
    if (style < 0 || text.isEmpty) return;
    final f = _fontOf(style);
    var count = 0;
    for (var i = 0; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if (c == 0x0A && f.keepNewlines) {
        _add(style, count);
        count = 0;
        lineBreak(style);
        continue;
      }
      final space = c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D;
      if (space && !f.preserveSpaces) {
        if (_afterSpace) continue;
        _afterSpace = true;
        _trailingSpace = true;
        _trailingStyle = style;
        count++;
      } else {
        _afterSpace = false;
        _trailingSpace = false;
        count++;
      }
    }
    _add(style, count);
  }

  void _add(int style, int count) {
    if (count == 0) return;
    _chars[style] = (_chars[style] ?? 0) + count;
    _total += count;
  }

  /// Texto gerado de [kind] em [element], se houver.
  void generated(int element, PseudoElement kind) {
    final text = styled.generatedTextOf(element, kind);
    if (text == null) return;
    final style = styled.pseudoStyleOf(element, kind);
    if (style == null || display(style) == CssKeywords.none) return;
    this.text(text, style);
  }

  /// Sai de [element]: o texto gerado depois dele e, se for de bloco, fecha
  /// o bloco.
  void leave(int element) {
    generated(element, PseudoElement.after);
    final style = styled.elementStyles[element];
    if (style >= 0 && isBlockLevelDisplay(display(style))) flush();
  }

  /// Quebra forçada com o estilo [style]: fecha a linha corrente, mesmo
  /// vazia (uma linha vazia ainda ocupa altura).
  void lineBreak(int style) => _close(style);

  /// Fecha o bloco corrente (sem texto, nenhum registro).
  void flush() => _close(-1);

  void _close(int forcedStyle) {
    if (_trailingSpace) {
      final left = _chars[_trailingStyle]! - 1;
      if (left == 0) {
        _chars.remove(_trailingStyle);
      } else {
        _chars[_trailingStyle] = left;
      }
      _total--;
    }
    if (_total > 0) {
      var best = -1;
      var bestChars = -1;
      for (final e in _chars.entries) {
        if (e.value > bestChars) {
          best = e.key;
          bestChars = e.value;
        }
      }
      final f = _fontOf(best);
      blocks.add((f.key, f.fontSize, f.lineHeight, _total));
    } else if (forcedStyle >= 0) {
      final f = _fontOf(forcedStyle);
      blocks.add((f.key, f.fontSize, f.lineHeight, 0));
    }
    _chars.clear();
    _total = 0;
    _afterSpace = true;
    _trailingSpace = false;
    _trailingStyle = -1;
  }
}

/// Folga das divisões da estimativa (somas de decimais como 300 × 19,2).
const double _epsilon = 1e-6;

/// Páginas estimadas de um capítulo (Dart puro; roda em qualquer isolate):
/// por registro, linhas = `max(1, ceil(chars × emPerChar × fontSize /
/// contentWidth))` e altura = linhas × altura da linha; páginas =
/// `ceil(altura total / contentHeight)`, no mínimo 1 se houver texto ou
/// conteúdo que não é texto ([ChapterStats.hasNonTextContent]), 0 se não
/// houver nada. Dimensões não finitas ou menores que 1 valem 1.
int estimatePageCount(
  ChapterStats stats,
  CharWidthCalibration cal, {
  required double contentWidth,
  required double contentHeight,
}) {
  final width = contentWidth.isFinite ? math.max(1.0, contentWidth) : 1.0;
  final height = contentHeight.isFinite ? math.max(1.0, contentHeight) : 1.0;
  var total = 0.0;
  for (final (key, fontSize, lineHeight, chars) in stats.blocks) {
    final textWidth = math.max(0, chars) * cal._forKey(key) * fontSize;
    final lines = math.max(1, (textWidth / width - _epsilon).ceil());
    total += lines * lineHeight;
  }
  if (stats.blocks.isEmpty) return stats.hasNonTextContent ? 1 : 0;
  return math.max(1, (total / height - _epsilon).ceil());
}
