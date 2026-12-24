import 'dart:typed_data';

import '../../../core/errors/galley_exception.dart';
import '../../document/domain/document_tree.dart';
import '../../document/domain/names.dart';
import 'css_value.dart';
import 'matched_document.dart';
import 'properties.dart';
import 'rule_index.dart';
import 'selector.dart';
import 'selector_matcher.dart';
import 'style_environment.dart';
import 'stylesheet.dart';
import 'text_run.dart';
import 'value_computer.dart';

/// Declarações de `style=` do [element]; `null` se não houver.
typedef InlineStyleOf = List<Declaration>? Function(int element);

/// Declarações que os atributos de apresentação do HTML (`align`, `width`,
/// `border`…) dão ao [element]; `null` se não houver.
///
/// A cascata interna os conjuntos pela identidade das declarações: o mesmo
/// par atributo-valor tem de dar sempre os mesmos objetos.
typedef HintsOf = List<Declaration>? Function(int element);

/// Casa as regras de [index] em todos os elementos de [tree] e monta a
/// cascata da editora (spec §8.3, §8.5, §8.6).
///
/// A árvore é percorrida em ordem de documento **sem recursão** (os nós já
/// estão em pré-ordem; uma pilha guarda os ancestrais abertos), mantendo o
/// filtro de ancestrais do [matcher]. Ordem da cascata, crescente: agente
/// normal < [hints] < editora normal (folhas, depois `style=`) < editora
/// `!important` (folhas, depois `style=`) < agente `!important`; dentro do
/// nível, especificidade e depois a posição no índice.
///
/// Duas regras do HTML para o alinhamento da editora (a preferência do
/// leitor vem depois, no `restyle`) são resolvidas aqui, por [_AlignRules]:
/// o `th` só é centralizado se o pai está no valor inicial, e a `table` não
/// herda o alinhamento que veio de atributo ou de `<center>`.
///
/// [media] já traz as condições avaliadas por quem montou o [index]; os
/// conjuntos são internados pela identidade das declarações vencedoras.
/// [hiddenNodes] (crescentes) vão para [MatchedDocument.hiddenNodes].
MatchedDocument cascadeDocument({
  required String path,
  required String? documentLang,
  required StyleSheet userAgentSheet,
  required DocumentTree tree,
  required DocumentRuleIndex index,
  required List<IndexedRule> rules,
  required SelectorMatcher matcher,
  required InlineStyleOf inlineStyle,
  required List<FontFaceRule> fontFaces,
  required PageMargins? pageMargins,
  required MediaChecks media,
  HintsOf? hints,
  String? internalError,
  Int32List? hiddenNodes,
}) {
  final cascade = _Cascade(rules);
  final nodeCount = tree.nodeCount;
  final elementSets = Int32List(nodeCount)..fillRange(0, nodeCount, -1);
  final pseudoElements = <int>[];
  final pseudoKinds = <int>[];
  final pseudoSets = <int>[];
  final open = <int>[];
  final candidates = <int>[];
  final matched = <int>[];
  final align = _AlignRules.of(tree, hints);
  const pseudoCount = 4; // PseudoElement.values.length
  for (var n = 0; n < nodeCount; n++) {
    if (tree.kindOf(n) != NodeKind.element) continue;
    // Pré-ordem: os ancestrais de [n] são o prefixo da pilha que termina
    // no pai; os demais já foram fechados.
    final parent = tree.parentOf(n);
    while (open.isNotEmpty && open.last != parent) {
      matcher.popAncestor(open.removeLast());
    }

    candidates.clear();
    index.candidatesOf(n, candidates);
    matched.clear();
    var pseudoMask = 0;
    for (final c in candidates) {
      final selector = rules[c].rule.selector;
      if (matcher.rejectsByAncestors(selector)) continue;
      if (!matcher.matches(selector, n)) continue;
      matched.add(c);
      final pseudo = selector.pseudoElement;
      if (pseudo != null) pseudoMask |= 1 << pseudo.index;
    }
    if (matched.length > 1) matched.sort(cascade.compare);

    final hint = hints == null ? null : hints(n);
    // Só elemento XHTML recebe [hints].
    final image = hint != null && asciiLower(tree.localNameOf(n)) == 'img';
    if (align == null) {
      elementSets[n] = cascade.run(
        matched,
        null,
        inlineStyle(n),
        hint,
        sizesImage: image,
      );
    } else {
      final kind = align.kindOf(n, parent);
      final set = cascade.run(
        matched,
        null,
        inlineStyle(n),
        hint,
        align: kind,
        sizesImage: image,
      );
      elementSets[n] = set;
      align.close(n, parent, kind, cascade, hint);
    }
    if (pseudoMask != 0) {
      for (var k = 0; k < pseudoCount; k++) {
        if (pseudoMask & (1 << k) == 0) continue;
        pseudoElements.add(n);
        pseudoKinds.add(k);
        pseudoSets.add(
          cascade.run(matched, PseudoElement.values[k], null, null),
        );
      }
    }

    matcher.pushAncestor(n);
    open.add(n);
  }
  final sets = List<CascadedValues>.unmodifiable(cascade.sets);
  final environment = media.environment;
  final marks = classifyTextRuns(
    tree: tree,
    sets: sets,
    elementSets: elementSets,
    fontFaces: fontFaces,
    pageWidth: environment.pageWidth,
    pageHeight: environment.pageHeight,
  );
  var viewportFontSize = false;
  for (final set in sets) {
    final size = set.valueOf(PropertyId.fontSize);
    if (size is CssLengthSpec && (size.vw != 0 || size.vh != 0)) {
      viewportFontSize = true;
      break;
    }
  }
  return MatchedDocument(
    path: path,
    documentLang: documentLang,
    userAgentSheet: userAgentSheet,
    internalError: internalError,
    viewportFontSize: viewportFontSize,
    tree: tree,
    sets: sets,
    elementSets: elementSets,
    pseudoElements: Int32List.fromList(pseudoElements),
    pseudoKinds: Uint8List.fromList(pseudoKinds),
    pseudoSets: Int32List.fromList(pseudoSets),
    fontFaces: List.unmodifiable(fontFaces),
    pageMargins: pageMargins,
    pageWidth: environment.pageWidth,
    pageHeight: environment.pageHeight,
    flags: marks.flags,
    bodyFontSize: marks.bodyFontSize,
    publisherFamilies: marks.publisherFamilies,
    familyTable: marks.familyTable,
    mediaQueries: List.unmodifiable(media.queries),
    mediaResults: List.unmodifiable(media.results),
    hiddenNodes: hiddenNodes,
  );
}

/// O que a cascata faz com o `text-align` de um elemento, além do comum.
enum _AlignKind {
  /// Nada: só registra o vencedor, para os filhos.
  plain,

  /// `<center>`: o alinhamento da folha padrão conta como o de um atributo.
  center,

  /// `th` com pai fora do valor inicial: herda, sem o centro da folha padrão.
  inheritingHeader,

  /// `table` que herdaria o alinhamento de um atributo: volta a `start`.
  resetTable,
}

/// As regras do HTML para `th` e `table`, com o estado por nó de que elas
/// dependem.
///
/// - `th` (§15.3.8): o centro da folha padrão só vale se o `text-align` do
///   pai é o inicial.
/// - `table`: o alinhamento herdado de um atributo (`<div align="right">`,
///   `<td align="center">`) ou de `<center>` não entra nela. A norma não
///   descreve, mas Blink, WebKit e Gecko fazem assim. O alinhamento vindo
///   do CSS do livro, ou declarado na própria tabela, continua valendo.
final class _AlignRules {
  _AlignRules._(this._tree, this._header, this._table, this._center)
    : _nodes = Uint8List(_tree.nodeCount)..[_tree.documentNode] = _initial;

  /// `null` se nenhuma regra pode agir em [tree].
  static _AlignRules? of(DocumentTree tree, HintsOf? hints) {
    final names = tree.names;
    var header = const <int>[];
    var table = const <int>[];
    var center = const <int>[];
    for (var id = 0; id < names.length; id++) {
      // O comprimento descarta quase todos os nomes sem tocar no texto.
      final local = names.localNameOf(id);
      final length = local.length;
      if (length != 2 && length != 5 && length != 6) continue;
      if (names.namespaceOf(id) != Namespaces.xhtml) continue;
      if (length == 2) {
        if (asciiLower(local) == 'th') header = [...header, id];
      } else if (length == 5) {
        if (asciiLower(local) == 'table') table = [...table, id];
      } else if (asciiLower(local) == 'center') {
        center = [...center, id];
      }
    }
    if (hints == null && center.isEmpty) table = const [];
    if (header.isEmpty && table.isEmpty) return null;
    return _AlignRules._(tree, header, table, center);
  }

  /// O `text-align` calculado é o inicial (`start`).
  static const int _initial = 1;

  /// O `text-align` calculado veio de um atributo ou de `<center>`.
  static const int _legacy = 2;

  final DocumentTree _tree;
  final List<int> _header;
  final List<int> _table;
  final List<int> _center;

  /// Por nó já fechado: [_initial] e [_legacy].
  final Uint8List _nodes;

  _AlignKind kindOf(int element, int parent) {
    final name = _tree.nameOf(element);
    final above = _nodes[parent];
    if (above & _initial == 0 && _header.contains(name)) {
      return _AlignKind.inheritingHeader;
    }
    if (above & _legacy != 0 && _table.contains(name)) {
      return _AlignKind.resetTable;
    }
    return _center.contains(name) ? _AlignKind.center : _AlignKind.plain;
  }

  /// Registra o alinhamento do [element], logo depois do `run` dele em
  /// [cascade].
  void close(
    int element,
    int parent,
    _AlignKind kind,
    _Cascade cascade,
    List<Declaration>? hints,
  ) {
    final winner = cascade.alignWinner;
    if (winner == null || _inherits(winner)) {
      _nodes[element] = _nodes[parent];
      return;
    }
    final value = winner.value;
    if (value is! CssKeyword) return;
    switch (value.id) {
      case CssKeywords.start || CssKeywords.initial:
        _nodes[element] = _initial;
      case CssKeywords.left || CssKeywords.right || CssKeywords.center:
        // As declarações dos atributos são reconhecidas pela identidade,
        // como no internamento.
        if (kind == _AlignKind.center &&
            identical(winner, cascade.agentAlign)) {
          _nodes[element] = _legacy;
        } else if (hints != null) {
          for (final d in hints) {
            if (identical(d, winner)) _nodes[element] = _legacy;
          }
        }
    }
  }
}

/// Se [declaration] só repete o valor herdado (numa propriedade herdada).
bool _inherits(Declaration declaration) {
  final value = declaration.value;
  return value is CssKeyword &&
      (value.id == CssKeywords.inherit || value.id == CssKeywords.unset);
}

/// Casamento de reserva só com a folha padrão [userAgentSheet] (sem folhas
/// do livro, `style=`, `@font-face` nem `@page`), marcado com
/// [internalError]: o que sobra quando o casamento ou o `restyle` têm um
/// defeito interno.
///
/// Se até essa cascata lançar, devolve um casamento em que todo elemento
/// tem o conjunto vazio (valores iniciais e herança). Só [GalleyException]
/// escapa.
MatchedDocument userAgentMatch({
  required String path,
  required String? documentLang,
  required StyleSheet userAgentSheet,
  required DocumentTree tree,
  required StyleEnvironment environment,
  required String internalError,
  Int32List? hiddenNodes,
}) {
  try {
    final media = MediaChecks(environment);
    final index =
        userAgentRuleIndex(userAgentSheet) ??
        RuleIndex([
          for (final rule in userAgentSheet.rules)
            if (media.all(rule.conditions)) IndexedRule(rule, userAgent: true),
        ]);
    return cascadeDocument(
      path: path,
      documentLang: documentLang,
      userAgentSheet: userAgentSheet,
      tree: tree,
      index: index.bind(tree),
      rules: index.rules,
      matcher: SelectorMatcher(tree, documentLang: documentLang),
      inlineStyle: (_) => null,
      fontFaces: const [],
      pageMargins: null,
      media: media,
      internalError: internalError,
      hiddenNodes: hiddenNodes,
    );
  } on GalleyException {
    rethrow;
  } on Object {
    return _emptyMatch(
      path: path,
      documentLang: documentLang,
      userAgentSheet: userAgentSheet,
      tree: tree,
      environment: environment,
      internalError: internalError,
      hiddenNodes: hiddenNodes,
    );
  }
}

/// Casamento em que todo elemento tem [CascadedValues.empty]; não depende
/// de folha, seletor nem classificação de texto corrido.
MatchedDocument _emptyMatch({
  required String path,
  required String? documentLang,
  required StyleSheet userAgentSheet,
  required DocumentTree tree,
  required StyleEnvironment environment,
  required String internalError,
  required Int32List? hiddenNodes,
}) {
  final nodeCount = tree.nodeCount;
  final elementSets = Int32List(nodeCount);
  final families = Int32List(nodeCount)..fillRange(0, nodeCount, -1);
  for (var n = 0; n < nodeCount; n++) {
    if (tree.kindOf(n) != NodeKind.element) elementSets[n] = -1;
  }
  return MatchedDocument(
    path: path,
    documentLang: documentLang,
    userAgentSheet: userAgentSheet,
    internalError: internalError,
    viewportFontSize: false,
    tree: tree,
    sets: List.unmodifiable([CascadedValues.empty]),
    elementSets: elementSets,
    pseudoElements: Int32List(0),
    pseudoKinds: Uint8List(0),
    pseudoSets: Int32List(0),
    fontFaces: const [],
    pageMargins: null,
    pageWidth: environment.pageWidth,
    pageHeight: environment.pageHeight,
    flags: Uint8List(nodeCount),
    bodyFontSize: kInitialFontSize,
    publisherFamilies: families,
    familyTable: const [],
    mediaQueries: const [],
    mediaResults: const [],
    hiddenNodes: hiddenNodes,
  );
}

/// Estado da cascata de um documento: vencedor por propriedade e a tabela
/// de internamento.
final class _Cascade {
  _Cascade(this._rules);

  final List<IndexedRule> _rules;

  /// Vencedor atual por propriedade (reposto a `null` depois de cada
  /// elemento).
  final List<Declaration?> _slots = List<Declaration?>.filled(
    kPropertyCount,
    null,
  );
  final List<int> _touched = [];

  /// Se alguma passada do [run] atual pulou uma declaração da outra
  /// importância (nas normais, um `!important`).
  bool _skipped = false;

  /// `text-align` que vence no último [run] com `align`.
  Declaration? alignWinner;

  /// O da folha padrão (normal) no mesmo [run].
  Declaration? agentAlign;

  static const Declaration _startAlign = Declaration(
    PropertyId.textAlign,
    CssKeyword(CssKeywords.start),
  );

  final Map<_WinnerKey, int> _interned = {};
  final List<CascadedValues> sets = [];

  /// Ordem crescente de prioridade: agente antes da editora; depois
  /// especificidade; depois a posição.
  int compare(int a, int b) {
    final ra = _rules[a];
    final rb = _rules[b];
    if (ra.userAgent != rb.userAgent) return ra.userAgent ? -1 : 1;
    final sa = ra.rule.selector.specificity;
    final sb = rb.rule.selector.specificity;
    if (sa != sb) return sa < sb ? -1 : 1;
    return a - b;
  }

  void _apply(Declaration d) {
    final p = d.property;
    if (_slots[p] == null) _touched.add(p);
    _slots[p] = d;
  }

  void _pass(
    List<int> sorted,
    PseudoElement? pseudo, {
    required bool userAgent,
    required bool important,
  }) {
    for (final i in sorted) {
      final r = _rules[i];
      if (r.userAgent != userAgent || r.rule.selector.pseudoElement != pseudo) {
        continue;
      }
      for (final d in r.rule.declarations) {
        if (d.important == important) {
          _apply(d);
        } else {
          _skipped = true;
        }
      }
    }
  }

  void _inline(List<Declaration>? inline, {required bool important}) {
    if (inline == null) return;
    for (final d in inline) {
      if (d.important == important) {
        _apply(d);
      } else {
        _skipped = true;
      }
    }
  }

  /// Acerta [hints], os de um `<img>`, com o que o livro declara: um tamanho
  /// de verdade num lado descarta o atributo do outro, para valer a proporção
  /// da imagem; `auto` anula só o do mesmo lado, que ele já venceu.
  void _dropImageSize(List<Declaration> hints) {
    Declaration? width;
    Declaration? height;
    for (final d in hints) {
      if (d.property == PropertyId.width) width = d;
      if (d.property == PropertyId.height) height = d;
    }
    final winnerW = _slots[PropertyId.width];
    final winnerH = _slots[PropertyId.height];
    final bookW = !identical(winnerW, width);
    final bookH = !identical(winnerH, height);
    if (!bookW && !bookH) return;
    final sized = bookW && !_isAuto(winnerW) || bookH && !_isAuto(winnerH);
    for (final d in hints) {
      // O `object-fit` só serve aos dois atributos juntos.
      if (!sized && d.property != PropertyId.objectFit) continue;
      if (!identical(_slots[d.property], d)) continue;
      _slots[d.property] = null;
      _touched.remove(d.property);
    }
  }

  /// `width` ou `height` que dá em `auto`.
  static bool _isAuto(Declaration? d) => switch (d?.value) {
    null => true,
    CssKeyword(:final id) =>
      id == CssKeywords.auto ||
          id == CssKeywords.initial ||
          id == CssKeywords.unset,
    _ => false,
  };

  /// Cascata das regras [sorted] (já em ordem crescente de prioridade) que
  /// têm o pseudo-elemento [pseudo], mais [hints] e [inline]; devolve o
  /// índice do conjunto internado.
  ///
  /// Com [align], aplica a regra dele ao `text-align` e deixa o vencedor em
  /// [alignWinner] e o da folha padrão em [agentAlign]. Com [sizesImage], os
  /// [hints] são o tamanho de um `<img>` ([_dropImageSize]).
  int run(
    List<int> sorted,
    PseudoElement? pseudo,
    List<Declaration>? inline,
    List<Declaration>? hints, {
    _AlignKind? align,
    bool sizesImage = false,
  }) {
    _skipped = false;
    _pass(sorted, pseudo, userAgent: true, important: false);
    if (align != null) {
      agentAlign = _slots[PropertyId.textAlign];
      if (align == _AlignKind.inheritingHeader && agentAlign != null) {
        _slots[PropertyId.textAlign] = null;
        _touched.remove(PropertyId.textAlign);
      }
    }
    // Atributos do HTML: nunca são `!important`.
    if (hints != null) _inline(hints, important: false);
    _pass(sorted, pseudo, userAgent: false, important: false);
    _inline(inline, important: false);
    // Sem nenhum `!important` nas passadas acima, não há o que repetir.
    if (_skipped) {
      _pass(sorted, pseudo, userAgent: false, important: true);
      _inline(inline, important: true);
      _pass(sorted, pseudo, userAgent: true, important: true);
    }
    if (hints != null && sizesImage) _dropImageSize(hints);
    if (align != null) {
      final winner = _slots[PropertyId.textAlign];
      if (align == _AlignKind.resetTable &&
          (winner == null || _inherits(winner))) {
        _apply(_startAlign);
      }
      alignWinner = _slots[PropertyId.textAlign];
    }

    final touched = _touched..sort();
    final winners = List<Declaration>.generate(
      touched.length,
      (i) => _slots[touched[i]]!,
      growable: false,
    );
    for (final p in touched) {
      _slots[p] = null;
    }
    touched.clear();

    final key = _WinnerKey(winners);
    final known = _interned[key];
    if (known != null) return known;
    final properties = Int32List(winners.length);
    for (var i = 0; i < winners.length; i++) {
      properties[i] = winners[i].property;
    }
    final set = winners.isEmpty
        ? CascadedValues.empty
        : CascadedValues(
            properties,
            List.unmodifiable([for (final d in winners) d.value]),
          );
    sets.add(set);
    return _interned[key] = sets.length - 1;
  }
}

/// Chave de internamento: a lista das declarações vencedoras, comparadas
/// por identidade.
final class _WinnerKey {
  _WinnerKey(this.declarations) : hashCode = _hash(declarations);

  final List<Declaration> declarations;

  @override
  final int hashCode;

  static int _hash(List<Declaration> list) {
    var h = list.length;
    for (final d in list) {
      h = (h * 31 + identityHashCode(d)) & 0x3FFFFFFF;
    }
    return h;
  }

  @override
  bool operator ==(Object other) {
    if (other is! _WinnerKey) return false;
    final a = declarations;
    final b = other.declarations;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }
}
