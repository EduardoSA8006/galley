/// Construção da árvore de caixas (spec §8.2) a partir do `DocumentTree`
/// (SP3) e do `StyledDocument` (SP4).
library;

import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/path/epub_path.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/linked_elements.dart';
import 'package:galley/src/features/layout/domain/svg_size.dart';
import 'package:galley/src/features/style/domain/computed_style.dart';
import 'package:galley/src/features/style/domain/counter_text.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/properties.dart';
import 'package:galley/src/features/style/domain/selector.dart'
    show PseudoElement;
import 'package:galley/src/features/style/domain/styled_document.dart';

/// Monta a árvore de caixas de [document] com os estilos de [styled].
///
/// O `display` calculado decide o tipo de cada caixa; o conteúdo em linha
/// de um bloco com filhos mistos fica em [InlineContentBox] anônimos (CSS
/// 2.1 §9.2.1.1) e sequências só de espaço colapsável entre blocos somem.
/// A raiz é o bloco do `body` (ou do elemento raiz, sem `body`); com ele
/// oculto, um bloco anônimo vazio; num documento SVG, um bloco anônimo com
/// a imagem.
///
/// Fora do escopo, tratado como fluxo normal com um `layout.unsupported`
/// por valor por documento em [sink]: `position: absolute/fixed`,
/// `flex`/`grid` (como bloco), `inline-flex`/`inline-grid` (como
/// `inline-block`) e escrita vertical.
///
/// Simplificações: um float no meio do texto sobe para antes do parágrafo
/// em que aparece; `::first-letter` só vale se o primeiro conteúdo do bloco
/// é texto do próprio bloco; conteúdo solto em tabela vai para células
/// anônimas; `<col>`/`<colgroup>` são ignorados.
///
/// Iterativo: a profundidade do documento não consome pilha.
///
/// Com [fragment], monta só a subárvore de [BoxFragment.root] (o popup de
/// nota, spec §8.5): a raiz vira um bloco (inclusive com `display: none`,
/// da folha da editora ou das notas ocultas, e sem marcador de lista, como
/// `list-style-type: none`), os elementos de [BoxFragment.skip] com
/// `end == -1` saem inteiros e as faixas dos nós de texto saem do texto.
/// `visibility` não muda caixas nem pintura (simplificação do SP5), então
/// a raiz oculta por ela (ou que a herda) já aparece.
BoxTree buildBoxTree(
  ParsedDocument document,
  StyledDocument styled, {
  required DiagnosticSink sink,
  BoxFragment? fragment,
}) => _BoxBuilder(document, styled, sink, fragment).build();

/// A árvore de caixas só da tabela do elemento [table]: a raiz é a
/// `TableBox` dela, com o estilo do livro, também se é um float ou está em
/// linha. `null` se o nó não é um elemento que o estilo mostra como tabela.
BoxTree? buildTableBoxTree(
  ParsedDocument document,
  StyledDocument styled, {
  required int table,
  required DiagnosticSink sink,
}) => _BoxBuilder(document, styled, sink, null).buildTable(table);

/// O que [buildBoxTree] monta no modo fragmento.
final class BoxFragment {
  /// O fragmento de [root] sem os trechos de [skip].
  const BoxFragment({required this.root, this.skip = const []});

  /// O elemento raiz do fragmento.
  final int root;

  /// O que sai: elementos inteiros (`end == -1`) e faixas `[start, end)`
  /// de nós de texto.
  final List<({int node, int start, int end})> skip;
}

/// Teto de elementos em linha abertos ao mesmo tempo num bloco: além dele
/// o elemento não gera `InlineStart`/`InlineEnd` (custo linear quando um
/// bloco parte muitos níveis de elementos em linha).
const int kMaxInlineNesting = 64;

/// Teto de colunas da grade de uma tabela.
const int kMaxTableColumns = 1000;

// ------------------------------------------------------------------ quadros

/// Contêiner em construção na pilha do construtor.
sealed class _Frame {
  _Frame(this.node, this.style);

  final int node;
  final int style;
}

/// Bloco em construção (também célula e legenda).
final class _BlockFrame extends _Frame {
  _BlockFrame(
    super.node,
    super.style,
    this.kind, {
    this.marker,
    this.firstLetterStyle,
    this.firstLineStyle,
    this.isFloat = false,
    this.floatRight = false,
    this.cell = false,
    this.colspan = 1,
    this.rowspan = 1,
    this.caption = false,
  });

  final BlockKind kind;
  final String? marker;
  final int? firstLetterStyle;
  final int? firstLineStyle;
  final bool isFloat;
  final bool floatRight;
  final bool cell;
  final int colspan;
  final int rowspan;
  final bool caption;

  final List<LayoutBox> children = [];

  /// Conteúdo em linha pendente (o próximo [InlineContentBox]).
  List<InlineSegment> run = [];

  /// Se [run] tem algo além de aberturas/fechamentos e espaço colapsável.
  bool meaningful = false;

  /// Floats que aparecem antes do próximo [InlineContentBox].
  final List<FloatBox> floats = [];

  /// Elementos em linha abertos neste bloco (reabertos em cada caixa).
  final List<InlineStart> open = [];

  /// Se já houve conteúdo (em linha ou bloco) no bloco.
  bool contentSeen = false;

  /// Tabela anônima aberta (partes de tabela soltas no bloco).
  _TableFrame? anonTable;

  /// Contador dos itens de lista filhos (`null` antes do primeiro).
  int? listCounter;

  /// Passo do contador: −1 numa `<ol reversed>`.
  int listStep = 1;
}

final class _TableFrame extends _Frame {
  _TableFrame(
    super.node,
    super.style, {
    this.inline = false,
    this.isFloat = false,
    this.floatRight = false,
  });

  final bool inline;
  final bool isFloat;
  final bool floatRight;
  final List<TableRowBox> head = [];
  final List<TableRowBox> body = [];
  final List<TableRowBox> foot = [];
  BlockBox? caption;
  _RowFrame? anonRow;

  /// Estilo de cada coluna declarada por `<col>`/`<colgroup>` (−1 = sem
  /// estilo), até [kMaxTableColumns].
  final List<int> columnStyles = [];
}

final class _GroupFrame extends _Frame {
  _GroupFrame(super.node, super.style, this.table, this.rows);

  final _TableFrame table;

  /// Lista da seção da [table] que recebe as linhas.
  final List<TableRowBox> rows;
  _RowFrame? anonRow;
}

final class _RowFrame extends _Frame {
  _RowFrame(super.node, super.style, this.target);

  final List<TableRowBox> target;
  final List<TableCellBox> cells = [];
  _BlockFrame? anonCell;
}

/// O que fazer ao sair de um elemento visitado.
enum _ExitKind {
  none,
  inline,
  inlineSpaced,
  inlineFlat,
  block,
  table,
  group,
  row,
}

final class _Exit {
  _Exit(this.kind, this.pushed, {this.element = -1, this.frame});

  final _ExitKind kind;

  /// Quadros anônimos empilhados para alcançar o contêiner certo.
  final int pushed;
  final int element;
  final _Frame? frame;
}

// --------------------------------------------------------------- construtor

final class _BoxBuilder {
  _BoxBuilder(this.document, this.styled, this.sink, this.fragment)
    : tree = document.tree,
      styles = styled.styles,
      _spaces = Uint8List(styled.styles.length) {
    final f = fragment;
    if (f == null) return;
    for (final cut in f.skip) {
      if (cut.end == -1) {
        _skipped.add(cut.node);
      } else if (cut.end > cut.start) {
        (_cuts[cut.node] ??= []).add((cut.start, cut.end));
      }
    }
  }

  final ParsedDocument document;
  final StyledDocument styled;
  final DiagnosticSink sink;
  final BoxFragment? fragment;
  final DocumentTree tree;
  final List<ComputedStyle> styles;

  /// Elementos que o fragmento omite inteiros.
  final Set<int> _skipped = {};

  /// Faixas `[start, end)` que o fragmento tira de cada nó de texto.
  final Map<int, List<(int, int)>> _cuts = {};

  final List<_Frame> _frames = [];
  final List<_Exit> _exits = [];
  final Set<String> _imagePaths = {};
  final Set<String> _reported = {};
  int _boxCount = 0;

  BoxTree build() {
    final root = fragment == null ? _buildRoot() : _buildFragment();
    return BoxTree(
      root: root,
      boxCount: _boxCount,
      imagePaths: _imagePaths.toList(),
    );
  }

  BoxTree? buildTable(int table) {
    if (table < 0 ||
        table >= tree.nodeCount ||
        tree.kindOf(table) != NodeKind.element) {
      return null;
    }
    final style = styled.elementStyles[table];
    if (style < 0) return null;
    final display = _display(style);
    if (display != CssKeywords.table && display != CssKeywords.inlineTable) {
      return null;
    }
    final frame = _TableFrame(table, style);
    _frames.add(frame);
    _walk(table, _enter, _exit);
    final root = _tableBox(frame);
    return BoxTree(
      root: root,
      boxCount: _boxCount,
      imagePaths: _imagePaths.toList(),
    );
  }

  LayoutBox _buildRoot() {
    var docElement = -1;
    for (var c = tree.firstChildOf(0); c != -1; c = tree.nextSiblingOf(c)) {
      if (tree.kindOf(c) == NodeKind.element) {
        docElement = c;
        break;
      }
    }
    if (docElement == -1) return _emptyRoot(0);
    if (_isSvg(docElement, 'svg')) {
      if (_display(styled.elementStyles[docElement]) == CssKeywords.none) {
        return _emptyRoot(0);
      }
      final image = _svgImage(docElement, inline: false);
      _boxCount++;
      return BlockBox(
        node: 0,
        style: -1,
        kind: BlockKind.anonymous,
        children: [image],
      );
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
    final style = styled.elementStyles[container];
    if (style < 0 ||
        _display(style) == CssKeywords.none ||
        (container != docElement &&
            _display(styled.elementStyles[docElement]) == CssKeywords.none)) {
      return _emptyRoot(container);
    }
    _checkUnsupported(style, _display(style));
    final root = _newBlockFrame(container, style, BlockKind.block);
    _frames.add(root);
    _generated(root, container, PseudoElement.before);
    _walk(container, _enter, _exit);
    _generated(root, container, PseudoElement.after);
    return _blockBox(root);
  }

  /// A raiz do fragmento como bloco, qualquer que seja o `display` dela.
  LayoutBox _buildFragment() {
    final root = fragment!.root;
    if (root < 0 ||
        root >= tree.nodeCount ||
        tree.kindOf(root) != NodeKind.element ||
        _skipped.contains(root)) {
      return _emptyRoot(root < 0 || root >= tree.nodeCount ? 0 : root);
    }
    final style = styled.elementStyles[root];
    if (style < 0) return _emptyRoot(root);
    final frame = _newBlockFrame(root, style, BlockKind.block);
    _frames.add(frame);
    _generated(frame, root, PseudoElement.before);
    _walk(root, _enter, _exit);
    _generated(frame, root, PseudoElement.after);
    return _blockBox(frame);
  }

  bool _isSvg(int element, String localName) =>
      tree.namespaceOf(element) == Namespaces.svg &&
      tree.localNameOf(element) == localName;

  BlockBox _emptyRoot(int node) {
    _boxCount++;
    return BlockBox(
      node: node,
      style: -1,
      kind: BlockKind.anonymous,
      children: [],
    );
  }

  // --------------------------------------------------------------- percurso

  /// Percorre os descendentes de [root] em pré-ordem, sem recursão:
  /// [enter] decide se desce no nó; [exit] é chamado na saída de cada nó
  /// em que [enter] devolveu `true`.
  void _walk(
    int root,
    bool Function(int node) enter,
    void Function(int node) exit,
  ) {
    final path = <int>[];
    var n = tree.firstChildOf(root);
    while (true) {
      if (n == -1) {
        if (path.isEmpty) return;
        final p = path.removeLast();
        exit(p);
        n = tree.nextSiblingOf(p);
        continue;
      }
      if (enter(n)) {
        final c = tree.firstChildOf(n);
        if (c != -1) {
          path.add(n);
          n = c;
          continue;
        }
        exit(n);
      }
      n = tree.nextSiblingOf(n);
    }
  }

  bool _enter(int n) {
    if (tree.kindOf(n) == NodeKind.text) {
      _enterText(n);
      return false;
    }
    if (tree.kindOf(n) != NodeKind.element) return false;
    if (_skipped.isNotEmpty && _skipped.contains(n)) return false;
    final exit = _enterElement(n);
    if (exit == null) return false;
    _exits.add(exit);
    return true;
  }

  void _exit(int n) {
    final exit = _exits.removeLast();
    switch (exit.kind) {
      case _ExitKind.none:
        break;
      case _ExitKind.inlineFlat:
        _generated(
          _frames.last as _BlockFrame,
          exit.element,
          PseudoElement.after,
        );
      case _ExitKind.inline || _ExitKind.inlineSpaced:
        final block = _frames.last as _BlockFrame;
        _generated(block, exit.element, PseudoElement.after);
        if (exit.kind == _ExitKind.inlineSpaced) {
          final style = styled.elementStyles[exit.element];
          _addInline(block, InlineSpace(exit.element, style, end: true));
        }
        _addInline(block, InlineEnd(exit.element));
        for (var i = block.open.length - 1; i >= 0; i--) {
          if (block.open[i].element == exit.element) {
            block.open.removeAt(i);
            break;
          }
        }
      case _ExitKind.block:
        final frame = exit.frame! as _BlockFrame;
        _generated(frame, exit.element, PseudoElement.after);
        _frames.removeLast();
        _deliverBlock(frame);
      case _ExitKind.table:
        final frame = exit.frame! as _TableFrame;
        _frames.removeLast();
        final box = _tableBox(frame);
        final parent = _frames.last as _BlockFrame;
        if (frame.isFloat) {
          _addFloat(parent, _float(box, frame.floatRight));
        } else if (frame.inline) {
          _addInline(parent, AtomicSegment(box));
        } else {
          _addChild(parent, box);
        }
      case _ExitKind.group:
        final frame = exit.frame! as _GroupFrame;
        _frames.removeLast();
        _finishAnonRow(frame);
      case _ExitKind.row:
        final frame = exit.frame! as _RowFrame;
        _frames.removeLast();
        _finishRow(frame);
    }
    _frames.length -= exit.pushed;
  }

  void _enterText(int n) {
    final parent = tree.parentOf(n);
    final style = parent < 0 ? -1 : styled.elementStyles[parent];
    if (style < 0) return;
    final length = tree.textEndOf(n) - tree.textStartOf(n);
    if (length == 0) return;
    final cuts = _cuts.isEmpty ? null : _cuts[n];
    if (cuts == null) {
      _addText(TextSegment(n, 0, length, style));
      return;
    }
    // Fragmento: só as faixas fora dos cortes.
    cuts.sort((a, b) => a.$1 - b.$1);
    var at = 0;
    for (final (start, end) in cuts) {
      if (start > at) _addText(TextSegment(n, at, start, style));
      if (end > at) at = end;
    }
    if (at < length) _addText(TextSegment(n, at, length, style));
  }

  void _addText(TextSegment segment) {
    if (_frames.last is! _BlockFrame && !_isMeaningful(segment)) return;
    final pushed = _pushBlockTarget();
    _addInline(_frames.last as _BlockFrame, segment);
    _frames.length -= pushed;
  }

  _Exit? _enterElement(int e) {
    final s = styled.elementStyles[e];
    if (s < 0) return _Exit(_ExitKind.none, 0);
    var display = _display(s);
    if (display == CssKeywords.none) return null;
    _checkUnsupported(s, display);
    display = _mapDisplay(display);

    final floatValue = _keyword(s, PropertyId.float);
    final isFloat =
        (floatValue == CssKeywords.left ||
            floatValue == CssKeywords.right ||
            floatValue == CssKeywords.inlineStart ||
            floatValue == CssKeywords.inlineEnd) &&
        !_isTableInternal(display) &&
        display != CssKeywords.contents;
    final floatRight =
        floatValue == CssKeywords.right || floatValue == CssKeywords.inlineEnd;
    if (isFloat) {
      display = switch (display) {
        CssKeywords.inlineTable || CssKeywords.table => CssKeywords.table,
        CssKeywords.listItem => CssKeywords.listItem,
        CssKeywords.flowRoot => CssKeywords.flowRoot,
        _ => CssKeywords.block,
      };
    }

    final ns = tree.namespaceOf(e);
    if (ns == Namespaces.xhtml) {
      switch (tree.localNameOf(e)) {
        case 'br':
          final pushed = _pushBlockTarget();
          final target = _frames.last as _BlockFrame;
          _addInline(target, LineBreakSegment(e));
          // `<br style="clear:both">`: o que vem depois desce abaixo dos
          // floats, e o bloco os contém (Ruling T17e, I1).
          if (_clears(s)) _clearance(target, e, s);
          _frames.length -= pushed;
          return null;
        case 'wbr':
          return null;
        case 'img':
          final src = tree.attribute(e, Namespaces.none, 'src');
          final alt = tree.attribute(e, Namespaces.none, 'alt');
          final path = src == null || src.trim().isEmpty
              ? null
              : resolveHref(document.path, src.trim())?.path;
          _placeImage(e, s, path, alt, display, isFloat, floatRight);
          return null;
      }
    } else if (ns == Namespaces.svg) {
      final name = tree.localNameOf(e);
      if (name == 'svg') {
        _placeSvg(e, s, display, isFloat, floatRight);
        return null;
      }
      if (name == 'image') {
        _placeImage(e, s, _svgHref(e), null, display, isFloat, floatRight);
        return null;
      }
    }

    switch (display) {
      case CssKeywords.contents:
        return _Exit(_ExitKind.none, 0);
      case CssKeywords.ruby:
        _ruby(e, s);
        return null;
      case CssKeywords.tableColumn || CssKeywords.tableColumnGroup:
        final top = _frames.last;
        if (top is _TableFrame) _columns(top, e, s, display);
        return null;
      case CssKeywords.table || CssKeywords.inlineTable:
        final pushed = _pushBlockTarget();
        final frame = _TableFrame(
          e,
          s,
          inline: display == CssKeywords.inlineTable,
          isFloat: isFloat,
          floatRight: floatRight,
        );
        _frames.add(frame);
        return _Exit(_ExitKind.table, pushed, element: e, frame: frame);
      case CssKeywords.tableRowGroup ||
          CssKeywords.tableHeaderGroup ||
          CssKeywords.tableFooterGroup:
        final pushed = _pushTableTarget(0);
        final top = _frames.last;
        if (top is! _TableFrame) return _Exit(_ExitKind.none, pushed);
        final rows = switch (display) {
          CssKeywords.tableHeaderGroup => top.head,
          CssKeywords.tableFooterGroup => top.foot,
          _ => top.body,
        };
        final frame = _GroupFrame(e, s, top, rows);
        _frames.add(frame);
        return _Exit(_ExitKind.group, pushed, element: e, frame: frame);
      case CssKeywords.tableRow:
        final pushed = _pushTableTarget(1);
        final frame = switch (_frames.last) {
          final _GroupFrame g => _RowFrame(e, s, g.rows),
          final _TableFrame t => _RowFrame(e, s, t.body),
          _ => throw StateError('linha fora de tabela'),
        };
        _frames.add(frame);
        return _Exit(_ExitKind.row, pushed, element: e, frame: frame);
      case CssKeywords.tableCell:
        final pushed = _pushTableTarget(2);
        final xhtml = ns == Namespaces.xhtml;
        final frame = _newBlockFrame(
          e,
          s,
          BlockKind.block,
          cell: true,
          colspan: xhtml
              ? _span(tree.attribute(e, Namespaces.none, 'colspan'), 1000)
              : 1,
          rowspan: xhtml
              ? _span(tree.attribute(e, Namespaces.none, 'rowspan'), 65534)
              : 1,
        );
        _frames.add(frame);
        _generated(frame, e, PseudoElement.before);
        return _Exit(_ExitKind.block, pushed, element: e, frame: frame);
      case CssKeywords.tableCaption
          when _frames.last is _TableFrame || _frames.last is _GroupFrame:
        final frame = _newBlockFrame(
          e,
          s,
          BlockKind.tableCaption,
          caption: true,
        );
        _frames.add(frame);
        _generated(frame, e, PseudoElement.before);
        return _Exit(_ExitKind.block, 0, element: e, frame: frame);
      case CssKeywords.block ||
          CssKeywords.listItem ||
          CssKeywords.flowRoot ||
          CssKeywords.inlineBlock ||
          CssKeywords.tableCaption:
        final pushed = _pushBlockTarget();
        final parent = _frames.last as _BlockFrame;
        final kind = switch (display) {
          CssKeywords.listItem => BlockKind.listItem,
          CssKeywords.flowRoot => BlockKind.flowRoot,
          CssKeywords.inlineBlock => BlockKind.inlineBlock,
          CssKeywords.tableCaption => BlockKind.tableCaption,
          _ => BlockKind.block,
        };
        final frame = _newBlockFrame(
          e,
          s,
          kind,
          marker: kind == BlockKind.listItem ? _nextMarker(parent, e, s) : null,
          isFloat: isFloat,
          floatRight: floatRight,
        );
        _frames.add(frame);
        _generated(frame, e, PseudoElement.before);
        return _Exit(_ExitKind.block, pushed, element: e, frame: frame);
      default:
        // `inline` e o que é tratado como ele.
        final pushed = _pushBlockTarget();
        final block = _frames.last as _BlockFrame;
        if (block.open.length >= kMaxInlineNesting) {
          // Além do teto: sem InlineStart/InlineEnd (o texto mantém o
          // próprio estilo calculado), para o custo ficar linear.
          _unsupported('inline nesting deeper than $kMaxInlineNesting levels');
          _generated(block, e, PseudoElement.before);
          return _Exit(_ExitKind.inlineFlat, pushed, element: e);
        }
        final start = InlineStart(e, s);
        _addInline(block, start);
        block.open.add(start);
        final spaced = _hasSpace(s);
        if (spaced) _addInline(block, InlineSpace(e, s, end: false));
        _generated(block, e, PseudoElement.before);
        return _Exit(
          spaced ? _ExitKind.inlineSpaced : _ExitKind.inline,
          pushed,
          element: e,
        );
    }
  }

  // --------------------------------------------------------------- display

  int _keyword(int style, int property) {
    final v = styles[style][property];
    return v is CssKeyword ? v.id : -1;
  }

  int _display(int style) =>
      style < 0 ? CssKeywords.inline : _keyword(style, PropertyId.display);

  /// `display` dentro do escopo: o que não é suportado vira o equivalente.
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

  void _checkUnsupported(int style, int display) {
    if (display == CssKeywords.flex ||
        display == CssKeywords.grid ||
        display == CssKeywords.inlineFlex ||
        display == CssKeywords.inlineGrid) {
      _unsupported('display: ${CssKeywords.nameOf(display)}');
    }
    final position = _keyword(style, PropertyId.position);
    if (position == CssKeywords.absolute || position == CssKeywords.fixed) {
      _unsupported('position: ${CssKeywords.nameOf(position)}');
    }
    final mode = _keyword(style, PropertyId.writingMode);
    if (mode == CssKeywords.verticalRl ||
        mode == CssKeywords.verticalLr ||
        mode == CssKeywords.sidewaysRl ||
        mode == CssKeywords.sidewaysLr) {
      _unsupported('writing-mode: ${CssKeywords.nameOf(mode)}');
    }
  }

  void _unsupported(String what) {
    if (!_reported.add(what)) return;
    sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.info,
        code: DiagnosticCodes.layoutUnsupported,
        message: '$what is not supported; treated as normal flow',
        location: document.path,
      ),
    );
  }

  // -------------------------------------------------------- alvos na pilha

  /// Garante um bloco no topo da pilha, empilhando linha/célula anônimas
  /// se o topo é parte de tabela; devolve quantos quadros empilhou.
  int _pushBlockTarget() {
    var pushed = 0;
    while (true) {
      switch (_frames.last) {
        case _BlockFrame():
          return pushed;
        case final _TableFrame t:
          _frames.add(t.anonRow ??= _RowFrame(t.node, -1, t.body));
        case final _GroupFrame g:
          _frames.add(g.anonRow ??= _RowFrame(g.node, -1, g.rows));
        case final _RowFrame r:
          _frames.add(
            r.anonCell ??= _newBlockFrame(
              r.node,
              -1,
              BlockKind.anonymous,
              cell: true,
            ),
          );
      }
      pushed++;
    }
  }

  /// Garante o contêiner de uma parte de tabela no topo: [level] 0 =
  /// tabela (grupo, legenda), 1 = tabela ou grupo (linha), 2 = linha
  /// (célula). Cria tabela/linha/célula anônimas conforme preciso.
  int _pushTableTarget(int level) {
    var pushed = 0;
    while (true) {
      switch (_frames.last) {
        case final _BlockFrame b:
          _frames.add(b.anonTable ??= _TableFrame(b.node, -1));
        case final _TableFrame t:
          if (level < 2) {
            _finishAnonRow(t);
            return pushed;
          }
          _frames.add(t.anonRow ??= _RowFrame(t.node, -1, t.body));
        case final _GroupFrame g:
          if (level < 2) {
            _finishAnonRow(g);
            return pushed;
          }
          _frames.add(g.anonRow ??= _RowFrame(g.node, -1, g.rows));
        case final _RowFrame r:
          if (level == 2) {
            _finishAnonCell(r);
            return pushed;
          }
          _frames.add(
            r.anonCell ??= _newBlockFrame(
              r.node,
              -1,
              BlockKind.anonymous,
              cell: true,
            ),
          );
      }
      pushed++;
    }
  }

  // ---------------------------------------------------------------- blocos

  _BlockFrame _newBlockFrame(
    int node,
    int style,
    BlockKind kind, {
    String? marker,
    bool isFloat = false,
    bool floatRight = false,
    bool cell = false,
    int colspan = 1,
    int rowspan = 1,
    bool caption = false,
  }) {
    final anonymous = style < 0;
    return _BlockFrame(
      node,
      style,
      kind,
      marker: marker,
      firstLetterStyle: anonymous
          ? null
          : styled.pseudoStyleOf(node, PseudoElement.firstLetter),
      firstLineStyle: anonymous
          ? null
          : styled.pseudoStyleOf(node, PseudoElement.firstLine),
      isFloat: isFloat,
      floatRight: floatRight,
      cell: cell,
      colspan: colspan,
      rowspan: rowspan,
      caption: caption,
    );
  }

  void _addInline(_BlockFrame b, InlineSegment s) {
    final meaningful = _isMeaningful(s);
    if (meaningful) {
      _finishAnonTable(b);
      b.meaningful = true;
    }
    b.run.add(s);
  }

  void _addChild(_BlockFrame b, LayoutBox box) {
    _finishAnonTable(b);
    _flush(b);
    b.children.add(box);
    b.contentSeen = true;
  }

  void _addFloat(_BlockFrame b, FloatBox box) {
    _finishAnonTable(b);
    b.floats.add(box);
  }

  /// Fecha o conteúdo em linha pendente num [InlineContentBox] (se tiver
  /// algo visível), precedido dos floats pendentes.
  void _flush(_BlockFrame b) {
    if (b.meaningful) {
      final run = b.run;
      for (var i = b.open.length - 1; i >= 0; i--) {
        run.add(InlineEnd(b.open[i].element));
      }
      b.children.addAll(b.floats);
      final starts = !b.contentSeen;
      final firstLetter = b.firstLetterStyle;
      if (starts && firstLetter != null) _applyFirstLetter(run, firstLetter);
      _boxCount++;
      b.children.add(
        InlineContentBox(
          node: b.node,
          segments: run,
          startsBlock: starts,
          firstLineStyle: starts ? b.firstLineStyle : null,
        ),
      );
      b.contentSeen = true;
    } else {
      b.children.addAll(b.floats);
    }
    b.floats.clear();
    b.run = [...b.open];
    b.meaningful = false;
  }

  BlockBox _blockBox(_BlockFrame b) {
    _finishAnonTable(b);
    _flush(b);
    _boxCount++;
    if (b.cell) {
      return TableCellBox(
        node: b.node,
        style: b.style,
        kind: b.kind,
        children: b.children,
        colspan: b.colspan,
        rowspan: b.rowspan,
      );
    }
    return BlockBox(
      node: b.node,
      style: b.style,
      kind: b.kind,
      children: b.children,
      markerText: b.marker,
    );
  }

  void _deliverBlock(_BlockFrame frame) {
    final box = _blockBox(frame);
    final parent = _frames.last;
    if (frame.cell) {
      (parent as _RowFrame).cells.add(box as TableCellBox);
      return;
    }
    if (frame.caption) {
      final table = switch (parent) {
        final _TableFrame t => t,
        final _GroupFrame g => g.table,
        _ => null,
      };
      if (table != null) {
        final existing = table.caption;
        if (existing == null) {
          table.caption = box;
        } else {
          existing.children.add(box);
        }
        return;
      }
    }
    final block = parent as _BlockFrame;
    if (frame.isFloat) {
      _addFloat(block, _float(box, frame.floatRight));
    } else if (frame.kind == BlockKind.inlineBlock) {
      _addInline(block, AtomicSegment(box));
    } else {
      _addChild(block, box);
    }
  }

  FloatBox _float(LayoutBox content, bool right) {
    _boxCount++;
    return FloatBox(
      node: content.node,
      style: content.style,
      content: content,
      right: right,
    );
  }

  /// Por estilo: 0 = não visto; 1 = sem `padding` nem `margin` lateral; 2 =
  /// com.
  final Uint8List _spaces;

  bool _hasSpace(int style) {
    var known = _spaces[style];
    if (known == 0) {
      final s = styles[style];
      known = 1;
      for (final p in const [
        PropertyId.paddingLeft,
        PropertyId.paddingRight,
        PropertyId.marginLeft,
        PropertyId.marginRight,
      ]) {
        final v = s[p];
        if (v is CssLength &&
            (v.px != 0 || v.percent != 0 || v.vw != 0 || v.vh != 0)) {
          known = 2;
        }
      }
      _spaces[style] = known;
    }
    return known == 2;
  }

  void _generated(_BlockFrame target, int element, PseudoElement kind) {
    final text = styled.generatedTextOf(element, kind);
    if (text == null) return;
    final style = styled.pseudoStyleOf(element, kind);
    if (style == null || _display(style) == CssKeywords.none) return;
    // Clearfix (`::after{content:"";clear:both}`, também com `content:"."`
    // oculto): o bloco contém os floats, mesmo sem texto (Ruling T17e,
    // I1). O texto do `::after` fica antes do `clear` (no clearfix antigo
    // ele é um ponto oculto de altura 0: não acrescenta uma linha abaixo
    // dos floats — o pseudo-elemento é sempre texto em linha aqui); o do
    // `::before`, depois.
    final clears = _clears(style);
    final after = kind == PseudoElement.after;
    if (clears && !after) _clearance(target, element, style);
    if (text.isNotEmpty) {
      final spaced = _hasSpace(style);
      if (spaced) {
        _addInline(
          target,
          InlineSpace(element, style, end: false, pseudo: true),
        );
      }
      _addInline(target, GeneratedTextSegment(text, style, element));
      if (spaced) {
        _addInline(
          target,
          InlineSpace(element, style, end: true, pseudo: true),
        );
      }
    }
    if (clears && after) _clearance(target, element, style);
  }

  /// [style] tem `clear` diferente de `none`.
  bool _clears(int style) {
    if (style < 0) return false;
    final v = _keyword(style, PropertyId.clear);
    return v != CssKeywords.none && v >= 0;
  }

  /// Bloco vazio que leva o `clear` de [element] (estilo [style]) para o
  /// fluxo do bloco de [target] ([BlockKind.clearance]).
  void _clearance(_BlockFrame target, int element, int style) {
    _boxCount++;
    _addChild(
      target,
      BlockBox(
        node: element,
        style: style,
        kind: BlockKind.clearance,
        children: [],
      ),
    );
  }

  // ---------------------------------------------------------------- tabelas

  /// Registra as colunas de um `<col>` ou `<colgroup>` ([display]) da
  /// tabela [t]: o `colgroup` com `col` filhos vale pelos filhos (estilo
  /// do `col`, ou o do grupo quando o `col` não tem `width`); sem filhos,
  /// por `span`. Só um nível (os filhos do grupo), sem recursão.
  void _columns(_TableFrame t, int e, int style, int display) {
    void add(int span, int s) {
      for (var k = 0; k < span; k++) {
        if (t.columnStyles.length >= kMaxTableColumns) return;
        t.columnStyles.add(s);
      }
    }

    int spanOf(int element) =>
        _span(tree.attribute(element, Namespaces.none, 'span'), 1000);

    if (display == CssKeywords.tableColumn) {
      add(spanOf(e), style);
      return;
    }
    var any = false;
    for (var c = tree.firstChildOf(e); c >= 0; c = tree.nextSiblingOf(c)) {
      if (tree.kindOf(c) != NodeKind.element) continue;
      final cs = styled.elementStyles[c];
      if (cs < 0 || _display(cs) != CssKeywords.tableColumn) continue;
      any = true;
      final own = styles[cs][PropertyId.width];
      add(spanOf(c), own is CssKeyword ? style : cs);
    }
    if (!any) add(spanOf(e), style);
  }

  void _finishAnonTable(_BlockFrame b) {
    final table = b.anonTable;
    if (table == null) return;
    b.anonTable = null;
    _addChild(b, _tableBox(table));
  }

  void _finishAnonRow(_Frame owner) {
    switch (owner) {
      case final _TableFrame t:
        final row = t.anonRow;
        if (row == null) return;
        t.anonRow = null;
        _finishRow(row);
      case final _GroupFrame g:
        final row = g.anonRow;
        if (row == null) return;
        g.anonRow = null;
        _finishRow(row);
      case _BlockFrame() || _RowFrame():
        break;
    }
  }

  void _finishAnonCell(_RowFrame r) {
    final cell = r.anonCell;
    if (cell == null) return;
    r.anonCell = null;
    r.cells.add(_blockBox(cell) as TableCellBox);
  }

  void _finishRow(_RowFrame r) {
    _finishAnonCell(r);
    _boxCount++;
    r.target.add(TableRowBox(node: r.node, style: r.style, cells: r.cells));
  }

  TableBox _tableBox(_TableFrame t) {
    _finishAnonRow(t);
    final rows = [...t.head, ...t.body, ...t.foot];
    final columns = _fitGrid(rows, [
      t.head.length,
      t.head.length + t.body.length,
      rows.length,
    ]);
    _boxCount++;
    final presentational = t.style >= 0 && _presentational(t.node);
    return TableBox(
      node: t.node,
      style: t.style,
      rows: rows,
      columnCount: columns,
      caption: t.caption,
      columnStyles: t.columnStyles.length > columns
          ? t.columnStyles.sublist(0, columns)
          : t.columnStyles,
      presentational: presentational,
      mostlyLinks:
          rows.length > 1 &&
          columns > 1 &&
          t.style >= 0 &&
          !presentational &&
          _mostlyLinks(rows),
    );
  }

  /// Os elementos com link; montado na primeira tabela que os pede.
  late final LinkedElements _linked = LinkedElements(tree);

  /// Ao menos metade das [rows] com célula tem um link: sumário ou lista de
  /// ilustrações, que já se lê na página. Conta o link em qualquer
  /// profundidade, tabela de dentro inclusive; a célula com `rowspan`, só na
  /// linha em que começa.
  bool _mostlyLinks(List<TableRowBox> rows) {
    if (_linked.isEmpty) return false;
    var filled = 0;
    var linked = 0;
    for (final row in rows) {
      if (row.cells.isEmpty) continue;
      filled++;
      // Uma linha anônima não tem elemento próprio: valem as células.
      if (row.style >= 0
          ? _linked.contains(row.node)
          : row.cells.any((c) => c.style >= 0 && _linked.contains(c.node))) {
        linked++;
      }
    }
    return linked > 0 && linked * 2 >= filled;
  }

  /// O `role` de [element] diz que ele é só diagramação.
  bool _presentational(int element) {
    final role = tree.attribute(element, Namespaces.none, 'role');
    if (role == null) return false;
    final name = role.trim().toLowerCase();
    return name == 'presentation' || name == 'none';
  }

  /// Ajusta a grade de [rows] e devolve o número de colunas: `rowspan`
  /// limitado às linhas restantes da seção (regra do HTML; [sectionEnds]
  /// são os fins exclusivos de cabeçalho, corpo e rodapé) e colunas
  /// limitadas a [kMaxTableColumns] (células que começariam além do teto
  /// saem, `colspan` é cortado no teto), com `layout.unsupported`. Custo
  /// O(células + linhas × [kMaxTableColumns] + células com `colspan` × as
  /// linhas que elas atravessam).
  int _fitGrid(List<TableRowBox> rows, List<int> sectionEnds) {
    final busyUntil = <int>[];
    var columns = 0;
    var section = 0;
    var clipped = false;
    for (var r = 0; r < rows.length; r++) {
      while (r >= sectionEnds[section]) {
        section++;
      }
      final remaining = sectionEnds[section] - r;
      final cells = rows[r].cells;
      var col = 0;
      var kept = 0;
      for (var i = 0; i < cells.length; i++) {
        var cell = cells[i];
        while (col < busyUntil.length && busyUntil[col] > r) {
          col++;
        }
        if (col >= kMaxTableColumns) {
          clipped = true;
          continue;
        }
        // O `colspan` deixa uma coluna para cada célula seguinte da linha
        // e para cada célula das linhas que ela atravessa (`rowspan`): uma
        // célula com `colspan` enorme não empurra as outras para fora do
        // teto (o conteúdo delas sumiria; Ruling T17b, T17d).
        final rowspan = cell.rowspan > remaining ? remaining : cell.rowspan;
        var after = cells.length - 1 - i;
        if (cell.colspan > 1) {
          // Para no teto (colspan já reduzido a 1) ou no fim do `rowspan`:
          // até `rowspan` linhas por célula com `colspan` > 1 — O(linhas ×
          // células com `colspan`) no pior caso (N linhas, cada uma com
          // `colspan>1 rowspan=N`: O(N²), adversarial; o custo está no doc
          // de [_fitGrid]).
          for (
            var k = r + 1;
            k < r + rowspan &&
                k < rows.length &&
                col + after < kMaxTableColumns;
            k++
          ) {
            final n = rows[k].cells.length;
            if (n > after) after = n;
          }
        }
        final room = kMaxTableColumns - col - after;
        final cap = room < 1 ? 1 : room;
        final colspan = cell.colspan > cap ? cap : cell.colspan;
        if (colspan != cell.colspan) clipped = true;
        if (colspan != cell.colspan || rowspan != cell.rowspan) {
          cell = TableCellBox(
            node: cell.node,
            style: cell.style,
            kind: cell.kind,
            children: cell.children,
            colspan: colspan,
            rowspan: rowspan,
          );
        }
        cells[kept++] = cell;
        final end = col + colspan;
        if (rowspan > 1) {
          while (busyUntil.length < end) {
            busyUntil.add(0);
          }
          for (var k = col; k < end; k++) {
            busyUntil[k] = r + rowspan;
          }
        }
        col = end;
      }
      cells.length = kept;
      if (col > columns) columns = col;
    }
    if (clipped) {
      _unsupported('a table with more than $kMaxTableColumns columns');
    }
    return columns > busyUntil.length ? columns : busyUntil.length;
  }

  /// `colspan`/`rowspan`: inteiro não negativo do HTML; ausente, inválido
  /// ou 0 → 1; limitado a [max].
  static int _span(String? value, int max) {
    if (value == null) return 1;
    var i = 0;
    while (i < value.length && _isSpace(value.codeUnitAt(i))) {
      i++;
    }
    if (i < value.length && value.codeUnitAt(i) == 0x2B) i++;
    var n = 0;
    var digits = 0;
    while (i < value.length) {
      final c = value.codeUnitAt(i);
      if (c < 0x30 || c > 0x39) break;
      if (n <= max) n = n * 10 + (c - 0x30);
      digits++;
      i++;
    }
    if (digits == 0 || n == 0) return 1;
    return n > max ? max : n;
  }

  // ---------------------------------------------------------------- listas

  String? _nextMarker(_BlockFrame parent, int item, int style) {
    if (parent.listCounter == null) {
      parent.listStep = _listReversed(parent.node) ? -1 : 1;
    }
    var counter = parent.listCounter ?? _listStart(parent.node);
    final value =
        tree.kindOf(item) == NodeKind.element &&
            tree.namespaceOf(item) == Namespaces.xhtml
        ? _parseInt(tree.attribute(item, Namespaces.none, 'value'))
        : null;
    if (value != null) counter = value;
    parent.listCounter = counter + parent.listStep;
    return listMarker(styles[style][PropertyId.listStyleType], counter);
  }

  int _listStart(int list) {
    if (list <= 0 ||
        tree.kindOf(list) != NodeKind.element ||
        tree.namespaceOf(list) != Namespaces.xhtml) {
      return 1;
    }
    final start = _parseInt(tree.attribute(list, Namespaces.none, 'start'));
    if (start != null) return start;
    if (!_listReversed(list)) return 1;
    // `reversed` sem `start`: começa no número de itens `li` filhos.
    var count = 0;
    for (var c = tree.firstChildOf(list); c >= 0; c = tree.nextSiblingOf(c)) {
      if (tree.kindOf(c) == NodeKind.element &&
          tree.namespaceOf(c) == Namespaces.xhtml &&
          tree.localNameOf(c) == 'li') {
        count++;
      }
    }
    return count;
  }

  /// `<ol reversed>`: numeração decrescente (HTML).
  bool _listReversed(int list) =>
      list > 0 &&
      tree.kindOf(list) == NodeKind.element &&
      tree.namespaceOf(list) == Namespaces.xhtml &&
      tree.attribute(list, Namespaces.none, 'reversed') != null;

  static final RegExp _integer = RegExp(r'^[+-]?\d{1,9}');

  static int? _parseInt(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    final match = _integer.firstMatch(trimmed);
    return match == null ? null : int.parse(match[0]!);
  }

  // ---------------------------------------------------------------- imagens

  void _placeImage(
    int e,
    int s,
    String? path,
    String? alt,
    int display,
    bool isFloat,
    bool floatRight,
  ) {
    final pushed = _pushBlockTarget();
    final block = _frames.last as _BlockFrame;
    if (path == null) {
      if (alt != null && alt.isNotEmpty) {
        _addInline(block, GeneratedTextSegment(alt, s, e));
      }
    } else {
      final inline =
          !isFloat &&
          (display == CssKeywords.inline ||
              display == CssKeywords.inlineBlock ||
              display == CssKeywords.inlineTable ||
              display == CssKeywords.ruby);
      _placeBox(
        block,
        _image(e, s, path, alt, inline: inline, svgCover: false),
        inline: inline,
        isFloat: isFloat,
        floatRight: floatRight,
      );
    }
    _frames.length -= pushed;
  }

  void _placeSvg(int e, int s, int display, bool isFloat, bool floatRight) {
    final pushed = _pushBlockTarget();
    final block = _frames.last as _BlockFrame;
    final inline =
        !isFloat &&
        (display == CssKeywords.inline ||
            display == CssKeywords.inlineBlock ||
            display == CssKeywords.inlineTable ||
            display == CssKeywords.ruby);
    _placeBox(
      block,
      _svgImage(e, inline: inline),
      inline: inline,
      isFloat: isFloat,
      floatRight: floatRight,
    );
    _frames.length -= pushed;
  }

  void _placeBox(
    _BlockFrame block,
    LayoutBox box, {
    required bool inline,
    required bool isFloat,
    required bool floatRight,
  }) {
    if (isFloat) {
      _addFloat(block, _float(box, floatRight));
    } else if (inline) {
      _addInline(block, AtomicSegment(box));
    } else {
      _addChild(block, box);
    }
  }

  ImageBox _image(
    int e,
    int s,
    String path,
    String? alt, {
    required bool inline,
    required bool svgCover,
    ImageSize? intrinsicSize,
  }) {
    _imagePaths.add(path);
    _boxCount++;
    return ImageBox(
      node: e,
      style: s,
      path: path,
      alt: alt,
      inline: inline,
      svgCover: svgCover,
      intrinsicSize: intrinsicSize,
    );
  }

  /// `<svg>`: capa ([ImageBox.svgCover]) se a única coisa visível é um
  /// `<image>` com `href` utilizável; senão, o próprio documento.
  ImageBox _svgImage(int svg, {required bool inline}) {
    var visible = 0;
    var image = -1;
    _walk(svg, (n) {
      if (visible > 1) return false;
      switch (tree.kindOf(n)) {
        case NodeKind.text:
          if (!_isBlank(n)) visible++;
          return false;
        case NodeKind.element:
          final s = styled.elementStyles[n];
          if (s >= 0 && _display(s) == CssKeywords.none) return false;
          if (tree.namespaceOf(n) != Namespaces.svg) {
            visible++;
            return false;
          }
          switch (tree.localNameOf(n)) {
            case 'g' || 'a' || 'switch' || 'svg':
              return true;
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
              return false;
            case 'image':
              visible++;
              image = n;
              return false;
            default:
              visible++;
              return false;
          }
        case NodeKind.document:
          return false;
      }
    }, (_) {});
    final style = styled.elementStyles[svg];
    final size = svgElementSize(tree, svg);
    if (visible == 1 && image != -1) {
      final href = _svgHref(image);
      if (href != null) {
        return _image(
          svg,
          style,
          href,
          null,
          inline: inline,
          svgCover: true,
          intrinsicSize: size,
        );
      }
    }
    return _image(
      svg,
      style,
      document.path,
      null,
      inline: inline,
      svgCover: false,
      intrinsicSize: size,
    );
  }

  /// `href` (SVG 2) ou `xlink:href` de um `<image>`, resolvido pelo caminho
  /// do documento; `null` se ausente ou externo.
  String? _svgHref(int image) {
    final href =
        tree.attribute(image, Namespaces.none, 'href') ??
        tree.attribute(image, Namespaces.xlink, 'href');
    if (href == null || href.trim().isEmpty) return null;
    return resolveHref(document.path, href.trim())?.path;
  }

  // ------------------------------------------------------------------- ruby

  /// `ruby`: a base em linha e os `rt` (e `rtc`) concatenados na anotação;
  /// `rp` some. Ruby aninhado é achatado.
  void _ruby(int ruby, int rubyStyle) {
    final base = <InlineSegment>[];
    final annotation = StringBuffer();
    int? annotationStyle;
    var inAnnotation = 0;
    final exits =
        <int>[]; // por elemento visitado: 0 nada, 1 fim de rt, 2 InlineEnd
    _walk(
      ruby,
      (n) {
        switch (tree.kindOf(n)) {
          case NodeKind.text:
            final length = tree.textEndOf(n) - tree.textStartOf(n);
            if (length == 0) return false;
            if (inAnnotation > 0) {
              annotation.write(tree.textOf(n));
            } else {
              final parent = tree.parentOf(n);
              base.add(TextSegment(n, 0, length, styled.elementStyles[parent]));
            }
            return false;
          case NodeKind.document:
            return false;
          case NodeKind.element:
            final s = styled.elementStyles[n];
            final display = _display(s);
            if (display == CssKeywords.none) return false;
            final xhtml = tree.namespaceOf(n) == Namespaces.xhtml;
            final name = tree.localNameOf(n);
            if (xhtml && name == 'rp') return false;
            if ((xhtml && (name == 'rt' || name == 'rtc')) ||
                display == CssKeywords.rubyText ||
                display == CssKeywords.rubyTextContainer) {
              annotationStyle ??= s;
              inAnnotation++;
              exits.add(1);
              return true;
            }
            if (inAnnotation > 0) {
              exits.add(0);
              return true;
            }
            if (xhtml && name == 'br') {
              base.add(LineBreakSegment(n));
              return false;
            }
            if (xhtml && name == 'img') {
              final src = tree.attribute(n, Namespaces.none, 'src');
              final path = src == null || src.trim().isEmpty
                  ? null
                  : resolveHref(document.path, src.trim())?.path;
              if (path != null) {
                final alt = tree.attribute(n, Namespaces.none, 'alt');
                base.add(
                  AtomicSegment(
                    _image(n, s, path, alt, inline: true, svgCover: false),
                  ),
                );
              }
              return false;
            }
            base.add(InlineStart(n, s));
            if (_hasSpace(s)) base.add(InlineSpace(n, s, end: false));
            exits.add(2);
            return true;
        }
      },
      (n) {
        switch (exits.removeLast()) {
          case 1:
            inAnnotation--;
          case 2:
            final s = styled.elementStyles[n];
            if (_hasSpace(s)) base.add(InlineSpace(n, s, end: true));
            base.add(InlineEnd(n));
        }
      },
    );
    if (_hasSpace(rubyStyle)) {
      base
        ..insert(0, InlineSpace(ruby, rubyStyle, end: false))
        ..add(InlineSpace(ruby, rubyStyle, end: true));
    }
    final pushed = _pushBlockTarget();
    final block = _frames.last as _BlockFrame;
    if (annotation.isEmpty) {
      _addInline(block, InlineStart(ruby, rubyStyle));
      for (final s in base) {
        _addInline(block, s);
      }
      _addInline(block, InlineEnd(ruby));
    } else {
      _addInline(
        block,
        RubySegment(
          base,
          annotation.toString(),
          annotationStyle ?? rubyStyle,
          ruby,
        ),
      );
    }
    _frames.length -= pushed;
  }

  // ------------------------------------------------------------------ texto

  bool _isMeaningful(InlineSegment s) => switch (s) {
    TextSegment(:final node, :final start, :final end, :final style) =>
      _textMeaningful(
        tree.text,
        tree.textStartOf(node) + start,
        tree.textStartOf(node) + end,
        style,
      ),
    GeneratedTextSegment(:final text, :final style) => _textMeaningful(
      text,
      0,
      text.length,
      style,
    ),
    AtomicSegment() || RubySegment() || LineBreakSegment() => true,
    InlineStart() || InlineEnd() || InlineSpace() => false,
  };

  /// Se `text[start, end)` tem algo além de espaço colapsável no
  /// `white-space` de [style].
  bool _textMeaningful(String text, int start, int end, int style) {
    if (end <= start) return false;
    final ws = _keyword(style, PropertyId.whiteSpace);
    if (ws == CssKeywords.pre ||
        ws == CssKeywords.preWrap ||
        ws == CssKeywords.breakSpaces) {
      return true;
    }
    final keepNewline = ws == CssKeywords.preLine;
    for (var i = start; i < end; i++) {
      final c = text.codeUnitAt(i);
      if (c == 0x0A) {
        if (keepNewline) return true;
        continue;
      }
      if (!_isSpace(c)) return true;
    }
    return false;
  }

  bool _isBlank(int textNode) {
    final text = tree.text;
    final end = tree.textEndOf(textNode);
    for (var i = tree.textStartOf(textNode); i < end; i++) {
      if (!_isSpace(text.codeUnitAt(i))) return false;
    }
    return true;
  }

  /// Espaço do HTML: espaço, tab, LF, FF e CR.
  static bool _isSpace(int c) =>
      c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0C || c == 0x0D;

  /// `::first-letter`: divide o primeiro trecho de texto em [run] (se ele é
  /// o primeiro conteúdo visível) em espaço inicial, pontuação inicial +
  /// uma letra (com o estilo [style]) e o resto.
  void _applyFirstLetter(List<InlineSegment> run, int style) {
    for (var i = 0; i < run.length; i++) {
      final s = run[i];
      if (s is InlineStart || s is InlineEnd || s is InlineSpace) continue;
      if (s is! TextSegment) {
        if (_isMeaningful(s)) return;
        continue;
      }
      if (!_isMeaningful(s)) continue;
      final text = tree.text;
      final base = tree.textStartOf(s.node);
      var p = s.start;
      while (p < s.end && _isSpace(text.codeUnitAt(base + p))) {
        p++;
      }
      var q = p;
      while (q < s.end && _isLeadingPunctuation(text.codeUnitAt(base + q))) {
        q++;
      }
      if (q >= s.end || _isSpace(text.codeUnitAt(base + q))) return;
      var r = q + 1;
      if (r < s.end &&
          _isHighSurrogate(text.codeUnitAt(base + q)) &&
          _isLowSurrogate(text.codeUnitAt(base + r))) {
        r++;
      }
      while (r < s.end && _isCombining(text.codeUnitAt(base + r))) {
        r++;
      }
      run.replaceRange(i, i + 1, [
        if (p > s.start) TextSegment(s.node, s.start, p, s.style),
        TextSegment(s.node, p, r, style),
        if (r < s.end) TextSegment(s.node, r, s.end, s.style),
      ]);
      return;
    }
  }

  static bool _isHighSurrogate(int c) => c >= 0xD800 && c <= 0xDBFF;

  static bool _isLowSurrogate(int c) => c >= 0xDC00 && c <= 0xDFFF;

  static bool _isCombining(int c) =>
      (c >= 0x0300 && c <= 0x036F) || (c >= 0x1AB0 && c <= 0x1AFF);

  /// Pontuação que antecede a primeira letra (UAX#29 simplificado:
  /// categorias Ps, Pi e Po mais comuns em livros).
  static bool _isLeadingPunctuation(int c) {
    if (c < 0x80) {
      return switch (c) {
        0x21 || 0x22 || 0x23 || 0x25 || 0x26 || 0x27 || 0x28 || 0x2A => true,
        0x2C || 0x2E || 0x2F || 0x3A || 0x3B || 0x3F || 0x40 || 0x5B => true,
        0x5C || 0x7B => true,
        _ => false,
      };
    }
    return switch (c) {
      0x00A1 || 0x00A7 || 0x00AB || 0x00B6 || 0x00B7 || 0x00BF => true,
      0x2018 || 0x201A || 0x201B || 0x201C || 0x201E || 0x201F => true,
      0x2039 || 0x2E18 => true,
      >= 0x2020 && <= 0x2027 => true,
      >= 0x2030 && <= 0x2038 => true,
      >= 0x203B && <= 0x203E => true,
      0x3001 || 0x3002 || 0x3003 || 0x3008 || 0x300A || 0x300C => true,
      0x300E || 0x3010 || 0x3014 || 0x3016 || 0x3018 || 0x301A => true,
      0x301D || 0xFF08 || 0xFF3B || 0xFF5B || 0xFF62 => true,
      _ => false,
    };
  }
}

// ---------------------------------------------------------------- marcadores

/// Texto do marcador de lista para o `list-style-type` [type] e o número
/// [n]: `disc` `•`, `circle` `◦`, `square` `▪`, `decimal` `N.`,
/// `lower/upper-alpha|latin`, `lower/upper-roman`, string literal; `none`
/// → `null`; os demais (e alfa/romano fora do intervalo) → decimal.
String? listMarker(CssValue type, int n) {
  if (type is CssString) return type.value;
  final id = type is CssKeyword ? type.id : CssKeywords.decimal;
  return switch (id) {
    CssKeywords.none => null,
    CssKeywords.disc ||
    CssKeywords.circle ||
    CssKeywords.square => counterText(id, n),
    _ => '${counterText(id, n)}.',
  };
}
