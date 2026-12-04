import 'dart:typed_data';

import '../../document/domain/document_tree.dart';
import 'css_value.dart';
import 'style_environment.dart';
import 'stylesheet.dart';

/// Resultado da cascata da editora para um elemento (ou pseudo-elemento):
/// o valor vencedor de cada propriedade declarada, antes da herança e da
/// passada de preferências (spec §8.5, §8.6).
///
/// Internado dentro de um [MatchedDocument]: elementos com as mesmas
/// declarações vencedoras apontam para o mesmo objeto.
final class CascadedValues {
  /// Cria o conjunto; [properties] em ordem crescente, [values] paralelo.
  CascadedValues(this.properties, this.values)
    : assert(properties.length == values.length, 'arranjos não paralelos');

  /// Conjunto sem nenhuma declaração.
  static final CascadedValues empty = CascadedValues(Int32List(0), const []);

  /// Ids de `PropertyId` declarados, em ordem crescente.
  final Int32List properties;

  /// Valor vencedor de cada item de [properties].
  final List<CssValue> values;

  /// Valor vencedor de [property], ou `null` se não foi declarada.
  CssValue? valueOf(int property) {
    final i = _indexOf(property);
    return i < 0 ? null : values[i];
  }

  /// Se [property] foi declarada.
  bool declares(int property) => _indexOf(property) >= 0;

  int _indexOf(int property) {
    final p = properties;
    var lo = 0;
    var hi = p.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final v = p[mid];
      if (v == property) return mid;
      if (v < property) {
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return -1;
  }

  /// Bytes retidos: o arranjo, as referências e os cabeçalhos (os valores
  /// em si são compartilhados com as folhas).
  int get retainedBytes => 32 + properties.lengthInBytes + values.length * 8;
}

/// O casamento guardado de um documento (spec §8.6): a cascata da editora
/// por elemento e pseudo-elemento, autocontida para o `restyle` refazer só
/// a passada de preferências.
final class MatchedDocument {
  /// Cria o resultado; use `matchDocument`.
  MatchedDocument({
    required this.path,
    required this.documentLang,
    required this.userAgentSheet,
    required this.tree,
    required this.sets,
    required this.elementSets,
    required this.pseudoElements,
    required this.pseudoKinds,
    required this.pseudoSets,
    required this.fontFaces,
    required this.pageMargins,
    required this.pageWidth,
    required this.pageHeight,
    required this.flags,
    required this.bodyFontSize,
    required this.publisherFamilies,
    required this.familyTable,
    required this.viewportFontSize,
    required List<MediaQueryList> mediaQueries,
    required List<bool> mediaResults,
    this.internalError,
    Int32List? hiddenNodes,
  }) : hiddenNodes = hiddenNodes ?? _noNodes,
       validity = MediaValidity(
         queries: mediaQueries,
         results: mediaResults,
         viewportFontSize: viewportFontSize,
         pageWidth: pageWidth,
         pageHeight: pageHeight,
       );

  static final Int32List _noNodes = Int32List(0);

  /// Caminho do documento no zip (local dos diagnósticos do `restyle`).
  final String path;

  /// Idioma do documento (do `<head>`), usado por `:lang()` quando nenhum
  /// ancestral declara `xml:lang`/`lang`.
  final String? documentLang;

  /// A folha padrão usada no casamento; é dela que sai o estilo de reserva
  /// quando o `restyle` encontra um erro interno.
  final StyleSheet userAgentSheet;

  /// Tipo da exceção inesperada que fez o casamento cair para a folha
  /// padrão sozinha (sinal de bug do Galley, como
  /// `ParsedDocument.internalError`); `null` no caso normal.
  final String? internalError;

  /// Se algum valor em cascata de `font-size` usa `vw`/`vh`: aí o tamanho
  /// calculado (e tudo o que depende de `em`) muda com a página, e
  /// [isValidFor] exige a mesma [pageWidth] × [pageHeight].
  final bool viewportFontSize;

  /// A árvore do documento.
  final DocumentTree tree;

  /// Elementos que saem do fluxo, em ordem crescente: o `restyle` lhes dá
  /// `display: none` depois da cascata (vence até `!important`). São as
  /// notas de rodapé semânticas referidas no mesmo documento
  /// (`ChapterLinks.hiddenNotes`, spec §8.5), que só aparecem no popup.
  /// Vazio por padrão.
  final Int32List hiddenNodes;

  /// Conjuntos distintos de valores em cascata.
  final List<CascadedValues> sets;

  /// Por nó da árvore: índice em [sets]; −1 para nós que não são elemento.
  final Int32List elementSets;

  /// Elementos com pseudo-elemento casado, em ordem de documento (um item
  /// por pseudo-elemento; paralelo a [pseudoKinds] e [pseudoSets]).
  final Int32List pseudoElements;

  /// Índice de `PseudoElement` de cada item; dentro do mesmo elemento, em
  /// ordem crescente.
  final Uint8List pseudoKinds;

  /// Índice em [sets] de cada item.
  final Int32List pseudoSets;

  /// `@font-face` das folhas que se aplicam ao documento, na ordem da
  /// cascata.
  final List<FontFaceRule> fontFaces;

  /// Margens do `@page`: por lado, a do último `@page` com condições
  /// verdadeiras que a declara; `null` se nenhum declara margem.
  final PageMargins? pageMargins;

  /// Largura da página do ambiente do casamento, em px: base de `vw` onde o
  /// valor calculado precisa ser absoluto (`font-size`).
  final double pageWidth;

  /// Altura da página do ambiente do casamento, em px: base de `vh` onde o
  /// valor calculado precisa ser absoluto (`font-size`).
  final double pageHeight;

  /// Por nó da árvore: as marcas de `ElementFlags` (texto corrido, título,
  /// link, monoespaçada, item de lista), calculadas uma vez no casamento
  /// com os valores da editora (spec §8.7); 0 para nós que não são
  /// elemento.
  final Uint8List flags;

  /// Tamanho de fonte calculado da editora (sem preferências) do primeiro
  /// `body` XHTML, em px; sem `body`, o da raiz. Referência do texto
  /// corrido e do tamanho "forçado".
  final double bodyFontSize;

  /// Por nó da árvore: índice em [familyTable] da família calculada da
  /// editora; −1 para nós que não são elemento.
  final Int32List publisherFamilies;

  /// Famílias calculadas distintas da editora (já com os nomes internos do
  /// livro).
  final List<CssFontFamilies> familyTable;

  /// O que decide se o casamento vale num ambiente novo ([isValidFor]),
  /// sem segurar o documento: o worker o guarda junto do texto de leitura.
  final MediaValidity validity;

  /// `true` se todas as media queries avaliadas no casamento dão o mesmo
  /// resultado em [env]: o casamento continua valendo e só a passada de
  /// preferências precisa ser refeita. Com `vw`/`vh` em `font-size`
  /// ([viewportFontSize]), a página também precisa ter o mesmo tamanho: o
  /// `restyle` usa [pageWidth] e [pageHeight] do casamento. Ver
  /// [MediaValidity.isValidFor].
  bool isValidFor(StyleEnvironment env) => validity.isValidFor(env);

  /// Bytes retidos: a árvore, os arranjos e os conjuntos (estimativa).
  int get retainedBytes {
    var bytes =
        tree.retainedBytes +
        elementSets.lengthInBytes +
        pseudoElements.lengthInBytes +
        pseudoKinds.lengthInBytes +
        pseudoSets.lengthInBytes +
        flags.lengthInBytes +
        publisherFamilies.lengthInBytes +
        hiddenNodes.lengthInBytes +
        familyTable.length * 8 +
        sets.length * 8 +
        fontFaces.length * 8 +
        validity.queryCount * 9;
    for (final s in sets) {
      bytes += s.retainedBytes;
    }
    return bytes;
  }
}

/// A validade de um casamento noutro ambiente: as media queries avaliadas
/// nele, os resultados e o tamanho da página quando `font-size` usa
/// `vw`/`vh`. Só depende da mídia (as preferências do leitor não entram):
/// um texto de leitura guardado continua valendo enquanto [isValidFor].
final class MediaValidity {
  /// Cria a validade; [queries] e [results] paralelos.
  MediaValidity({
    required List<MediaQueryList> queries,
    required List<bool> results,
    required this.viewportFontSize,
    required this.pageWidth,
    required this.pageHeight,
  }) : assert(queries.length == results.length, 'arranjos não paralelos'),
       _queries = queries,
       _results = results;

  final List<MediaQueryList> _queries;
  final List<bool> _results;

  /// `font-size` usa `vw`/`vh` (ver `MatchedDocument.viewportFontSize`).
  final bool viewportFontSize;

  /// Largura da página do casamento, em px.
  final double pageWidth;

  /// Altura da página do casamento, em px.
  final double pageHeight;

  /// Quantas media queries foram avaliadas.
  int get queryCount => _queries.length;

  /// `true` se todas as media queries dão o mesmo resultado em [env] e,
  /// com [viewportFontSize], a página tem o mesmo tamanho.
  bool isValidFor(StyleEnvironment env) {
    if (viewportFontSize &&
        (env.pageWidth != pageWidth || env.pageHeight != pageHeight)) {
      return false;
    }
    for (var i = 0; i < _queries.length; i++) {
      if (_queries[i].evaluate(env) != _results[i]) return false;
    }
    return true;
  }
}

/// Avalia e registra as media queries usadas no casamento, para
/// [MatchedDocument.isValidFor]. Cada lista é avaliada uma vez (por
/// identidade).
final class MediaChecks {
  /// Cria o registro para o ambiente [environment].
  MediaChecks(this.environment);

  /// O ambiente do casamento.
  final StyleEnvironment environment;

  final Map<MediaQueryList, int> _seen = Map.identity();

  /// Listas avaliadas, em ordem.
  final List<MediaQueryList> queries = [];

  /// Resultado de cada item de [queries].
  final List<bool> results = [];

  /// Resultado de [list] no ambiente, registrado.
  bool evaluate(MediaQueryList list) {
    final known = _seen[list];
    if (known != null) return results[known];
    final value = list.evaluate(environment);
    _seen[list] = queries.length;
    queries.add(list);
    results.add(value);
    return value;
  }

  /// Se todas as [conditions] valem (para na primeira falsa: as seguintes
  /// só importam enquanto ela for falsa, e ela já está registrada).
  bool all(List<MediaQueryList> conditions) {
    for (final c in conditions) {
      if (!evaluate(c)) return false;
    }
    return true;
  }
}
