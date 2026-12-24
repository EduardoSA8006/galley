import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../../core/diagnostics/diagnostic.dart';
import '../../../core/diagnostics/diagnostic_codes.dart';
import '../../../core/diagnostics/diagnostic_sink.dart';
import '../../../core/errors/galley_exception.dart';
import '../../document/domain/document_tree.dart';
import '../../document/domain/names.dart';
import 'cascade.dart';
import 'computed_style.dart';
import 'counters.dart';
import 'css_value.dart';
import 'matched_document.dart';
import 'preference_pass.dart';
import 'properties.dart';
import 'reader_preferences.dart';
import 'selector.dart';
import 'style_environment.dart';
import 'styled_document.dart';
import 'text_run.dart';
import 'value_computer.dart';

/// Calcula os estilos do documento a partir do casamento guardado
/// [matched] (passos 4–5 da spec §8.1): valores calculados com herança,
/// internamento e conteúdo gerado.
///
/// A árvore é percorrida uma vez em ordem de documento, **sem recursão**
/// (pai antes do filho; uma pilha guarda os elementos abertos para fechar
/// `::after` depois dos descendentes). Um memo `(estilo do pai, conjunto,
/// tipo) → índice do estilo` evita recalcular o mesmo resultado, o que
/// cobre o atalho de irmãos da §8.6 e também primos e níveis repetidos; as
/// marcas de [MatchedDocument.flags] também entram na chave.
///
/// [preferences] são aplicadas pela [PreferencePass] (spec §8.5, §8.7):
/// cada estilo é calculado a partir do pai já ajustado e transformado em
/// seguida; o tamanho da fonte entra no próprio cálculo. Por isso a chave
/// do memo inclui também as marcas do pai (a fronteira do escopo), se o
/// elemento é o `body` (fundo do tema, margens com o espaçamento forçado)
/// e, quando a família da editora é mantida, essa família. Com ajustes de
/// texto corrido, guarda em paralelo o herdado da editora
/// ([PublisherSnapshot]) dos elementos de texto corrido, e o instantâneo do
/// pai também entra na chave. Sem preferências, o resultado é o do livro.
///
/// Os elementos de [MatchedDocument.hiddenNodes] recebem `display: none`
/// depois da cascata (vence até `!important`), em todo `restyle` e também
/// nos estilos de reserva do [guardRestyle].
///
/// Só [GalleyException] escapa: um defeito interno (exceção inesperada)
/// vira os estilos da folha padrão, sem preferências, com
/// [StyledDocument.internalError] e `css.internalError` (error) em [sink]
/// (ver [guardRestyle]). O [StyledDocument.internalError] do casamento é
/// copiado para o resultado.
StyledDocument restyle(
  MatchedDocument matched,
  ReaderPreferences preferences, {
  DiagnosticSink? sink,
}) => guardRestyle(matched, () => _restyle(matched, preferences), sink: sink);

/// O catch-all de [restyle]: roda [body] e transforma qualquer exceção que
/// não seja [GalleyException] nos estilos de reserva do documento de
/// [matched]: a folha padrão sozinha (`userAgentMatch`), sem preferências,
/// com [StyledDocument.internalError] = tipo da exceção e
/// `css.internalError` em [sink]. Se até a reserva lançar, todo elemento
/// recebe os valores iniciais. Separado só para os testes exercitarem esse
/// caminho, que o cálculo real não alcança sem um bug.
@visibleForTesting
StyledDocument guardRestyle(
  MatchedDocument matched,
  StyledDocument Function() body, {
  DiagnosticSink? sink,
}) {
  try {
    return body();
  } on GalleyException {
    rethrow;
  } on Object catch (e) {
    final type = '${e.runtimeType}';
    (sink ?? const NullDiagnosticSink()).report(
      Diagnostic(
        severity: DiagnosticSeverity.error,
        code: DiagnosticCodes.cssInternalError,
        message:
            'unexpected error while styling ($type); '
            'using only the default stylesheet styles',
        location: matched.path,
      ),
    );
    return _fallback(matched, type);
  }
}

/// Estilos da folha padrão sozinha para a árvore de [matched], marcados
/// com [internalError]; valores iniciais em tudo se até isso lançar.
StyledDocument _fallback(MatchedDocument matched, String internalError) {
  try {
    final reserve = userAgentMatch(
      path: matched.path,
      documentLang: matched.documentLang,
      userAgentSheet: matched.userAgentSheet,
      tree: matched.tree,
      environment: StyleEnvironment(
        pageWidth: matched.pageWidth,
        pageHeight: matched.pageHeight,
      ),
      internalError: internalError,
      hiddenNodes: matched.hiddenNodes,
    );
    return _restyle(reserve, ReaderPreferences.none);
  } on GalleyException {
    rethrow;
  } on Object {
    final tree = matched.tree;
    final nodeCount = tree.nodeCount;
    final elementStyles = Int32List(nodeCount);
    for (var n = 0; n < nodeCount; n++) {
      if (tree.kindOf(n) != NodeKind.element) elementStyles[n] = -1;
    }
    return StyledDocument(
      styles: List.unmodifiable([ComputedStyle(ValueComputer.initialValues)]),
      elementStyles: elementStyles,
      pseudoElements: Int32List(0),
      pseudoKinds: Uint8List(0),
      pseudoStyles: Int32List(0),
      generatedTexts: const [],
      fontFaces: const [],
      pageMargins: null,
      internalError: internalError,
    );
  }
}

StyledDocument _restyle(
  MatchedDocument matched,
  ReaderPreferences preferences,
) {
  final tree = matched.tree;
  final nodeCount = tree.nodeCount;
  final computer = ValueComputer(
    internalFamilies: bookFamilyNames(matched.fontFaces),
    pageWidth: matched.pageWidth,
    pageHeight: matched.pageHeight,
  );
  // Estilos de saída: valores iguais com marcas diferentes (link,
  // raiz/`body` e, com tema, as cores da editora — SP6) têm índices
  // diferentes, na ordem de primeira aparição (ver [_TaggedStyles]).
  final out = _TaggedStyles();
  final styles = out.styles;
  final elementStyles = Int32List(nodeCount)..fillRange(0, nodeCount, -1);
  // Elementos fora do fluxo ([MatchedDocument.hiddenNodes]): cada conjunto
  // deles ganha uma variante com `display: none` depois dos conjuntos da
  // editora, aplicada depois da cascata (vence até `!important`).
  final hidden = matched.hiddenNodes;
  final (sets, hiddenSets) = _withHiddenVariants(matched);
  final setCount = sets.length;
  final memo = <int, int>{};
  final pass = PreferencePass(preferences, matched);
  final active = pass.isActive;
  final familyTable = matched.familyTable;
  final familyCount = familyTable.length + 1;
  // Instantâneos da editora dos elementos de texto corrido (ver
  // [PublisherSnapshot]), internados; por nó, o índice (−1 = nenhum).
  final tracks = pass.tracksPublisher;
  final snapshots = <PublisherSnapshot>[];
  final snapshotIndex = <PublisherSnapshot, int>{};
  final elementSnapshots = tracks
      ? (Int32List(nodeCount)..fillRange(0, nodeCount, -1))
      : null;
  // Com instantâneos, o resultado depende também do instantâneo do pai: o
  // memo passa a ser (chave, instantâneo do pai) → (estilo, instantâneo).
  final trackedMemo = <(int, int), (int, int)>{};
  var lastSnapshot = -1;
  // Com tema, as cores da editora (antes do tema: `color`,
  // `background-color`, bordas, decoração, ênfase) entram na marca de
  // intern: o tema as sobrescreve, e dois elementos com cores de editora
  // diferentes não podem dividir um índice — senão o `remap` para outro
  // tema (ou sem tema) daria a ambos a cor do representante (SP6). As cores
  // da editora internadas em [publisherColors]; o índice de saída as
  // determina (estão na marca), então cada estilo de saída guarda o índice
  // delas ([stylePublisher]).
  final themed = pass.theme != null;
  final publisherColors = <_PublisherColors>[];
  final publisherIndex = <_PublisherColors, int>{};
  // Com tema, o cálculo é memorizado pelos **valores** do pai, não pelo
  // índice de saída: os valores do filho só dependem deles, e as cores da
  // editora (que separam os índices de saída) dependem só das do pai e são
  // resolvidas à parte. Sem isso, cada índice que as cores separam refaria
  // o cálculo de todos os filhos. [values] interna os valores sem marca;
  // por índice de saída, o dos valores ([styleValues]). O memo (ou o de
  // instantâneos) leva a uma entrada do cálculo: valores, marca,
  // instantâneo, conjunto e as cores calculadas antes da passada (de onde
  // saem as da editora); (entrada, cores da editora do pai) leva ao estilo
  // de saída.
  final values = StyleInterner();
  final styleValues = <int>[];
  final stylePublisher = <int>[];
  final trackedEntries = <(int, int), int>{};
  final entryValues = <int>[];
  final entryTag = <int>[];
  final entrySnapshot = <int>[];
  final entrySet = <int>[];
  final entryColors = <List<CssValue>>[];
  final themedMemo = <int, int>{};
  final themedStyles = <int, int>{};
  // Por entrada, as cores da editora do pai da última consulta (−2 =
  // nenhuma) e o estilo de saída dela.
  final entryLastParent = <int>[];
  final entryLastResult = <int>[];
  // Por índice de cores da editora, se as que não herdam estão no valor
  // inicial; por conjunto, se ele declara alguma das cores (0 = ainda não
  // visto, 1 = não, 2 = sim).
  final publisherRestInitial = <bool>[];
  // Se algum estilo do livro tem fundo visível (que o tema apaga).
  var publisherPaints = false;
  final setColors = themed ? Uint8List(setCount) : null;

  bool declaresColors(int set) {
    var state = setColors![set];
    if (state == 0) {
      final cascaded = sets[set];
      state = 1;
      for (final p in _themedColorProperties) {
        if (cascaded.valueOf(p) != null) {
          state = 2;
          break;
        }
      }
      setColors[set] = state;
    }
    return state == 2;
  }

  int styleFor(
    int parentStyle,
    int set,
    int kind,
    int flags, {
    required bool isRoot,
    int parentFlags = 0,
    bool isBody = false,
    int family = -1,
    int parentSnapshot = -1,
    int tag = 0,
  }) {
    // kind: 0 = elemento, 1 + PseudoElement.index para pseudo-elementos.
    // As marcas de texto corrido entram na chave: elementos com marcas
    // diferentes nunca compartilham o cálculo (a passada de preferências
    // depende delas). [tag]: a marca de intern do elemento (link,
    // raiz/`body`).
    final parent = themed
        ? (parentStyle < 0 ? -1 : styleValues[parentStyle])
        : parentStyle;
    var key =
        ((((parentStyle < 0 ? 0 : parent + 1) * setCount + set) * 5 + kind) *
                    ElementFlags.limit +
                flags) *
            4 +
        tag;
    if (active) {
      // Escopo do pai (texto corrido, título), `body` e família mantida.
      final scope =
          parentFlags & (ElementFlags.inTextRun | ElementFlags.heading);
      key =
          ((key * 8 + scope) * 2 + (isBody ? 1 : 0)) * familyCount + family + 1;
    }
    int? entry;
    if (themed) {
      entry = tracks ? trackedEntries[(key, parentSnapshot)] : memo[key];
    } else if (tracks) {
      final known = trackedMemo[(key, parentSnapshot)];
      if (known != null) {
        lastSnapshot = known.$2;
        return known.$1;
      }
    } else {
      final known = memo[key];
      if (known != null) return known;
    }
    if (entry == null) {
      final cascaded = sets[set];
      final computed = computer.compute(
        cascaded,
        parent: parentStyle < 0 ? null : styles[parentStyle],
        isRoot: isRoot,
        pseudo: kind == 0 ? null : PseudoElement.values[kind - 1],
        fontScale: pass.fontScale,
      );
      // As cores antes da passada (que as sobrescreve no lugar).
      final colors = themed ? _computedColors(computed) : null;
      PublisherSnapshot? own;
      if (active) {
        own = pass.apply(
          computed,
          cascaded,
          flags: flags,
          parentFlags: parentFlags,
          isRoot: isRoot,
          isBody: isBody,
          isPseudo: kind != 0,
          publisherFamily: family < 0 ? null : familyTable[family],
          parentPublisher: parentSnapshot < 0
              ? null
              : snapshots[parentSnapshot],
        );
      }
      var snapshot = -1;
      if (tracks && own != null) {
        snapshot = snapshotIndex[own] ??= snapshots.length;
        if (snapshot == snapshots.length) snapshots.add(own);
      }
      if (!themed) {
        final style = out.indexOf(ComputedStyle(computed), tag);
        if (!tracks) return memo[key] = style;
        trackedMemo[(key, parentSnapshot)] = (style, snapshot);
        lastSnapshot = snapshot;
        return style;
      }
      entry = entryValues.length;
      entryValues.add(values.indexOf(computed));
      entryTag.add(tag);
      entrySnapshot.add(snapshot);
      entrySet.add(set);
      entryColors.add(colors!);
      entryLastParent.add(-2);
      entryLastResult.add(-1);
      if (tracks) {
        trackedEntries[(key, parentSnapshot)] = entry;
      } else {
        memo[key] = entry;
      }
    }
    lastSnapshot = entrySnapshot[entry];
    final parentPublisher = parentStyle < 0 ? -1 : stylePublisher[parentStyle];
    // Quase sempre a entrada volta com as mesmas cores da editora do pai da
    // última vez: confere isso antes do mapa.
    if (entryLastParent[entry] == parentPublisher) {
      return entryLastResult[entry];
    }
    final themedKey = entry * _indexLimit + parentPublisher + 1;
    var style = themedMemo[themedKey];
    if (style == null) {
      final set = entrySet[entry];
      final int publisher;
      if (parentPublisher >= 0 &&
          publisherRestInitial[parentPublisher] &&
          !declaresColors(set)) {
        // Sem cor declarada, as cores da editora são as do pai com as que
        // não herdam no valor inicial: se as do pai já estão assim, são
        // as mesmas (o mesmo índice).
        publisher = parentPublisher;
      } else {
        final colors = _publisherColors(
          sets[set],
          entryColors[entry],
          parentPublisher < 0 ? null : publisherColors[parentPublisher].values,
        );
        publisher = publisherIndex[colors] ??= publisherColors.length;
        if (publisher == publisherColors.length) {
          publisherColors.add(colors);
          publisherRestInitial.add(_restInitial(colors.values));
          publisherPaints |= isVisibleColor(colors.values[_backgroundIndex]);
        }
      }
      // (marca, valores) → índice de saída: com tema, todo estilo de saída
      // nasce aqui, e os valores já estão internados em [values].
      final valuesIndex = entryValues[entry];
      final outKey =
          (entryTag[entry] + 4 * (publisher + 1)) * _indexLimit + valuesIndex;
      style = themedStyles[outKey];
      if (style == null) {
        style = styles.length;
        styles.add(values.styles[valuesIndex]);
        styleValues.add(valuesIndex);
        stylePublisher.add(publisher);
        themedStyles[outKey] = style;
      }
      themedMemo[themedKey] = style;
    }
    entryLastParent[entry] = parentPublisher;
    entryLastResult[entry] = style;
    return style;
  }

  final pseudoIn = matched.pseudoElements;
  final pseudoKindsIn = matched.pseudoKinds;
  final pseudoSetsIn = matched.pseudoSets;
  var cursor = 0;
  final pseudoElements = <int>[];
  final pseudoKinds = <int>[];
  final pseudoStyles = <int>[];
  final generated = <String?>[];

  final quotes = _QuoteState();
  // Contadores, só se algum `content` do capítulo os cita. Quem o livro
  // esconde (`display: none` da editora), com tudo dentro dele, não conta;
  // quem o Galley esconde ([hidden]) conta, para os números serem os do
  // livro: por isso o `display` vem da cascata da editora, não do estilo
  // calculado. `display: contents` também não conta, mas o que está dentro
  // dele, sim. [uncounted]: elementos abertos a partir do primeiro
  // escondido.
  final counters = pseudoIn.isEmpty ? null : CounterState.forSets(sets);
  var uncounted = 0;
  // Elementos abertos e, paralelo, a entrada de `::after` pendente (−1).
  final open = <int>[];
  final pendingAfter = <int>[];
  // O conjunto de cada `::after` pendente (só dos elementos que o têm).
  final pendingSets = <int>[];

  /// Texto do pseudo-elemento de [element] com o conjunto [set] e o estilo
  /// [style], contando o que ele conta.
  String generatedText(int element, int set, ComputedStyle style) {
    final counts =
        counters != null &&
        uncounted == 0 &&
        !_isHiddenByBook(sets[set]) &&
        !_isContents(sets[set], style);
    if (counts) {
      counters.open(
        style[PropertyId.counterReset],
        style[PropertyId.counterIncrement],
      );
    }
    final text = _generatedText(tree, element, style, quotes, counters);
    if (counts) counters.close();
    return text;
  }

  void close() {
    final element = open.removeLast();
    final after = pendingAfter.removeLast();
    if (after >= 0) {
      generated[after] = generatedText(
        element,
        pendingSets.removeLast(),
        styles[pseudoStyles[after]],
      );
    }
    if (counters == null) return;
    if (uncounted > 0) {
      uncounted--;
    } else {
      counters.close();
    }
  }

  // Id do nome `body` do XHTML (−1 se o documento não o tem).
  final bodyName = tree.names.lookup(Namespaces.xhtml, 'body') ?? -1;
  var rootSeen = false;
  var hiddenCursor = 0;
  for (var n = 0; n < nodeCount; n++) {
    if (tree.kindOf(n) != NodeKind.element) continue;
    var set = matched.elementSets[n];
    if (hiddenCursor < hidden.length) {
      while (hiddenCursor < hidden.length && hidden[hiddenCursor] < n) {
        hiddenCursor++;
      }
      if (hiddenCursor < hidden.length && hidden[hiddenCursor] == n) {
        set = hiddenSets[set]!;
      }
    }
    final parent = tree.parentOf(n);
    while (open.isNotEmpty && open.last != parent) {
      close();
    }
    final parentStyle = parent >= 0 ? elementStyles[parent] : -1;
    final isRoot = parentStyle < 0;
    final flags = matched.flags[n];
    final body = tree.nameOf(n) == bodyName;
    // Marca de intern (SP6): o que o tema trata de forma diferente — link
    // (cor de link) e raiz/`body` (fundo) — separa os índices mesmo com
    // valores iguais, com ou sem tema ativo. Pseudo-elementos: só o link
    // (o tema os trata como não raiz).
    final link = flags & ElementFlags.link != 0 ? 1 : 0;
    final style = styleFor(
      parentStyle,
      set,
      0,
      flags,
      isRoot: isRoot,
      parentFlags: isRoot ? 0 : matched.flags[parent],
      isBody: pass.dependsOnBody && body,
      family: pass.keepsPublisherFamily(flags)
          ? matched.publisherFamilies[n]
          : -1,
      parentSnapshot: elementSnapshots == null || isRoot
          ? -1
          : elementSnapshots[parent],
      tag: link | (isRoot || body ? 2 : 0),
    );
    if (elementSnapshots != null) elementSnapshots[n] = lastSnapshot;
    elementStyles[n] = style;
    if (isRoot && !rootSeen) {
      rootSeen = true;
      computer.rootFontSize =
          (styles[style][PropertyId.fontSize] as CssLength).px;
    }
    if (counters != null) {
      if (uncounted > 0 || _isHiddenByBook(sets[matched.elementSets[n]])) {
        uncounted++;
      } else {
        final own = styles[style];
        if (!isRoot && _isContents(sets[matched.elementSets[n]], own)) {
          counters.openTransparent();
        } else {
          counters.open(
            own[PropertyId.counterReset],
            own[PropertyId.counterIncrement],
          );
        }
      }
    }

    var after = -1;
    while (cursor < pseudoIn.length && pseudoIn[cursor] < n) {
      cursor++;
    }
    for (; cursor < pseudoIn.length && pseudoIn[cursor] == n; cursor++) {
      final kind = PseudoElement.values[pseudoKindsIn[cursor]];
      final index = styleFor(
        style,
        pseudoSetsIn[cursor],
        kind.index + 1,
        flags,
        isRoot: false,
        parentFlags: flags,
        tag: link,
      );
      final isBeforeOrAfter =
          kind == PseudoElement.before || kind == PseudoElement.after;
      if (isBeforeOrAfter && styles[index][PropertyId.content] is! CssContent) {
        continue; // `content: none`/`normal`: o pseudo-elemento não existe.
      }
      pseudoElements.add(n);
      pseudoKinds.add(kind.index);
      pseudoStyles.add(index);
      switch (kind) {
        case PseudoElement.before:
          generated.add(generatedText(n, pseudoSetsIn[cursor], styles[index]));
        case PseudoElement.after:
          after = generated.length;
          pendingSets.add(pseudoSetsIn[cursor]);
          generated.add(''); // preenchido ao fechar o elemento
        case PseudoElement.firstLetter || PseudoElement.firstLine:
          generated.add(null);
      }
    }
    open.add(n);
    pendingAfter.add(after);
  }
  while (open.isNotEmpty) {
    close();
  }

  return StyledDocument(
    styles: List.unmodifiable(styles),
    elementStyles: elementStyles,
    pseudoElements: Int32List.fromList(pseudoElements),
    pseudoKinds: Uint8List.fromList(pseudoKinds),
    pseudoStyles: Int32List.fromList(pseudoStyles),
    generatedTexts: List.unmodifiable(generated),
    fontFaces: matched.fontFaces,
    pageMargins: matched.pageMargins,
    pageBackground: pass.theme?.background,
    publisherBackgrounds: publisherPaints
        ? _visibleBackgrounds(stylePublisher, publisherColors)
        : null,
    internalError: matched.internalError,
  );
}

/// Profundidade das aspas, em ordem de documento (CSS Generated Content).
final class _QuoteState {
  int depth = 0;
}

/// Texto de `content` do pseudo-elemento com estilo [style] em [element]:
/// strings, `attr()` (vazio se o atributo faltar), aspas pela profundidade
/// e contadores no valor atual de [counters] (vazios sem ele).
///
/// A soma dos contadores, das aspas e das repetições de um mesmo `attr()`
/// para em [kMaxGeneratedLength]: sem isso, um livro pequeno que os repete
/// gera um texto quadrático no tamanho dele. A primeira citação de cada
/// atributo sai inteira, e as strings também: cada uma está escrita no
/// próprio `content`. A profundidade das aspas anda mesmo com o texto
/// cortado.
String _generatedText(
  DocumentTree tree,
  int element,
  ComputedStyle style,
  _QuoteState quotes,
  CounterState? counters,
) {
  final content = style[PropertyId.content];
  if (content is! CssContent) return '';
  final q = style[PropertyId.quotes];
  final pairs = q is CssQuotes ? q.pairs : const <(String, String)>[];
  final out = StringBuffer();
  var budget = kMaxGeneratedLength;
  Set<String>? cited;

  void limited(String text) {
    final cut = cutText(text, budget);
    budget -= cut.length;
    out.write(cut);
  }

  for (final item in content.items) {
    switch (item) {
      case ContentText(:final text):
        out.write(text);
      case ContentAttr(:final name):
        final value = tree.attribute(element, Namespaces.none, name) ?? '';
        if ((cited ??= {}).add(name)) {
          out.write(value);
        } else {
          limited(value);
        }
      case ContentCounter():
        if (counters != null) limited(counters.textOf(item, budget));
      case ContentQuote(:final kind):
        switch (kind) {
          case QuoteKind.open:
            if (pairs.isNotEmpty) {
              limited(pairs[_level(quotes.depth, pairs.length)].$1);
            }
            quotes.depth++;
          case QuoteKind.close:
            if (quotes.depth == 0) break;
            quotes.depth--;
            if (pairs.isNotEmpty) {
              limited(pairs[_level(quotes.depth, pairs.length)].$2);
            }
          case QuoteKind.noOpen:
            quotes.depth++;
          case QuoteKind.noClose:
            if (quotes.depth > 0) quotes.depth--;
        }
    }
  }
  return out.toString();
}

/// Se a editora esconde com `display: none` quem tem o conjunto [cascaded]
/// (`display: inherit` de um pai escondido já está dentro dele).
bool _isHiddenByBook(CascadedValues cascaded) =>
    cascaded.valueOf(PropertyId.display) == _none;

/// Se quem tem o conjunto [cascaded] e o estilo [style] é
/// `display: contents`: pela editora (o Galley pode tê-lo escondido) ou
/// herdado.
bool _isContents(CascadedValues cascaded, ComputedStyle style) =>
    cascaded.valueOf(PropertyId.display) == _contents ||
    style[PropertyId.display] == _contents;

int _level(int depth, int count) => depth < count ? depth : count - 1;

/// Propriedades de cor que o tema sobrescreve (`PreferencePass`): `color`,
/// `background-color` e as que ele fixa em `currentcolor`.
const List<int> _themedColorProperties = [
  PropertyId.color,
  PropertyId.backgroundColor,
  PropertyId.borderTopColor,
  PropertyId.borderRightColor,
  PropertyId.borderBottomColor,
  PropertyId.borderLeftColor,
  PropertyId.textDecorationColor,
  PropertyId.textEmphasisColor,
];

/// Por estilo de saída, 1 se as cores da editora dele têm fundo visível.
Uint8List _visibleBackgrounds(
  List<int> stylePublisher,
  List<_PublisherColors> publisherColors,
) {
  final out = Uint8List(stylePublisher.length);
  for (var i = 0; i < out.length; i++) {
    final colors = publisherColors[stylePublisher[i]].values;
    if (isVisibleColor(colors[_backgroundIndex])) out[i] = 1;
  }
  return out;
}

/// Posição do `background-color` em [_themedColorProperties].
const int _backgroundIndex = 1;

/// As cores da editora de um elemento (as de [_themedColorProperties], na
/// ordem), calculadas como o `ValueComputer` faria sem tema: [computed] são
/// as mesmas propriedades calculadas **antes** da passada (com o pai já
/// tematizado; ver [_computedColors]) e
/// [parent], as cores da editora do pai (`null` na raiz). Só `color` herda;
/// o que vem do pai (herança, `inherit`, `unset`, `color: currentcolor`)
/// sai de [parent], o resto de [computed].
_PublisherColors _publisherColors(
  CascadedValues cascaded,
  List<CssValue> computed,
  List<CssValue>? parent,
) {
  final initial = ValueComputer.initialValues;
  final out = List<CssValue>.filled(_themedColorProperties.length, initial[0]);
  for (var i = 0; i < _themedColorProperties.length; i++) {
    final p = _themedColorProperties[i];
    final inherited = parent == null ? initial[p] : parent[i];
    final inherits = p == PropertyId.color;
    final specified = cascaded.valueOf(p);
    out[i] = switch (specified) {
      null => inherits ? inherited : initial[p],
      CssKeyword(id: CssKeywords.inherit) => inherited,
      CssKeyword(id: CssKeywords.initial) => initial[p],
      CssKeyword(id: CssKeywords.unset) => inherits ? inherited : initial[p],
      CssKeyword(id: CssKeywords.currentcolor) when inherits => inherited,
      _ => computed[i],
    };
  }
  return _PublisherColors(out);
}

/// Se as cores da editora [colors] (na ordem de [_themedColorProperties])
/// estão no valor inicial em todas as propriedades que não herdam (todas
/// menos `color`).
bool _restInitial(List<CssValue> colors) {
  final initial = ValueComputer.initialValues;
  for (var i = 0; i < _themedColorProperties.length; i++) {
    final p = _themedColorProperties[i];
    if (p != PropertyId.color && colors[i] != initial[p]) return false;
  }
  return true;
}

/// As propriedades de [_themedColorProperties] de [computed], na ordem.
List<CssValue> _computedColors(List<CssValue> computed) => [
  for (final p in _themedColorProperties) computed[p],
];

/// Fator das chaves inteiras que juntam dois índices (cada um < 2³²).
const int _indexLimit = 0x100000000;

/// Os conjuntos de [matched] seguidos das variantes com `display: none`
/// dos conjuntos dos elementos de [MatchedDocument.hiddenNodes], e o
/// índice da variante de cada um desses conjuntos. Sem elementos ocultos,
/// os próprios conjuntos.
(List<CascadedValues>, Map<int, int>) _withHiddenVariants(
  MatchedDocument matched,
) {
  final hidden = matched.hiddenNodes;
  if (hidden.isEmpty) return (matched.sets, const {});
  final tree = matched.tree;
  final sets = [...matched.sets];
  final variants = <int, int>{};
  for (final n in hidden) {
    if (n < 0 || n >= tree.nodeCount) continue;
    if (tree.kindOf(n) != NodeKind.element) continue;
    final set = matched.elementSets[n];
    if (variants.containsKey(set)) continue;
    variants[set] = sets.length;
    sets.add(_displayNone(matched.sets[set]));
  }
  return (sets, variants);
}

/// [cascaded] com `display: none` no lugar do `display` vencedor.
CascadedValues _displayNone(CascadedValues cascaded) {
  final properties = <int>[];
  final values = <CssValue>[];
  var placed = false;
  for (var i = 0; i < cascaded.properties.length; i++) {
    final p = cascaded.properties[i];
    if (p == PropertyId.display) continue;
    if (!placed && p > PropertyId.display) {
      properties.add(PropertyId.display);
      values.add(_none);
      placed = true;
    }
    properties.add(p);
    values.add(cascaded.values[i]);
  }
  if (!placed) {
    properties.add(PropertyId.display);
    values.add(_none);
  }
  return CascadedValues(
    Int32List.fromList(properties),
    List.unmodifiable(values),
  );
}

const CssValue _none = CssKeyword(CssKeywords.none);
const CssValue _contents = CssKeyword(CssKeywords.contents);

/// Estilos de saída de um documento: estilos iguais por valor **e** de
/// mesma marca viram o mesmo índice em [styles]. Valores iguais com marcas
/// diferentes geram entradas distintas — [styles] pode ter o mesmo valor em
/// mais de um índice. A marca separa elementos que uma restilização (o
/// tema) trata de forma diferente, para que todos os elementos de um índice
/// recebam a mesma cor sob qualquer tema (SP6: a cor é lida pelo índice).
final class _TaggedStyles {
  /// Estilos, na ordem em que apareceram.
  final List<ComputedStyle> styles = [];

  // Marca 0 (a comum sem tema) num mapa direto; as demais, um mapa por
  // marca.
  final Map<ComputedStyle, int> _untagged = {};
  final Map<int, Map<ComputedStyle, int>> _tagged = {};

  /// Índice em [styles] de [style] com a marca [tag] (criado se novo).
  int indexOf(ComputedStyle style, int tag) {
    final map = tag == 0 ? _untagged : (_tagged[tag] ??= {});
    final known = map[style];
    if (known != null) return known;
    styles.add(style);
    return map[style] = styles.length - 1;
  }
}

/// As cores da editora de um elemento (igualdade por valor).
final class _PublisherColors {
  _PublisherColors(this.values) : hashCode = Object.hashAll(values);

  final List<CssValue> values;

  @override
  final int hashCode;

  @override
  bool operator ==(Object other) {
    if (other is! _PublisherColors || other.hashCode != hashCode) return false;
    for (var i = 0; i < values.length; i++) {
      if (other.values[i] != values[i]) return false;
    }
    return true;
  }
}
