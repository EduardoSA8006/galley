/// A tabela dos lugares do sumário de um livro aberto: que entrada vale numa
/// posição e qual começa num intervalo de páginas. Dart puro.
library;

import 'dart:typed_data';

import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/toc_places.dart';

/// A página local de um lugar no arquivo dele, ou `null` enquanto não se
/// sabe.
typedef PageOfPlace = int? Function(DocumentPosition place);

/// Até quantos lugares por arquivo as páginas são olhadas uma a uma.
const int kScannedPlaces = 64;

/// Os lugares do sumário, arquivo por arquivo, como chegam do worker.
///
/// Um arquivo por ler cujas entradas não têm âncora já tem o lugar delas: o
/// começo. Com alguma âncora, só depois de [put] ou de [finish].
final class TocTable {
  /// A tabela do sumário [_toc], ainda sem lugar lido.
  TocTable(this._toc) : _places = List.filled(_toc.spines.length, null);

  final TocEntries _toc;

  /// Os pares de `placeToc` de cada arquivo de `TocEntries.spines`.
  final List<Int32List?> _places;

  bool _finished = false;

  /// O sumário não tem entrada que dê nome.
  bool get isEmpty => _toc.spines.isEmpty;

  /// Ver [TocEntries.holds].
  bool holds(NavPoint point, int spine) => _toc.holds(point, spine);

  /// Guarda os lugares lidos de um arquivo, no lugar dos que houver.
  void put(TocPlaces places) {
    final i = _lastFileUpTo(places.spine);
    if (i < 0 || _toc.spines[i] != places.spine) return;
    _places[i] = places.places;
  }

  /// O fim da estatística: o que falta vai para o começo do arquivo dele.
  /// `true`, uma vez só, se alguma resposta deixou de ser `null` desde a
  /// abertura: por [put] ou agora.
  bool finish() {
    if (_finished) return false;
    _finished = true;
    // Só os arquivos com âncora começam sem resposta, e agora todos têm.
    return _toc.spines.any(_toc.hasAnchors);
  }

  /// A última entrada com lugar até [p]; `null` antes da primeira, e num
  /// arquivo por ler que tenha âncora.
  NavPoint? entryAt(DocumentPosition p) {
    var i = _lastFileUpTo(p.spineIndex);
    if (i < 0) return null;
    if (_toc.spines[i] == p.spineIndex) {
      final places = _placesOf(i);
      if (places == null) return null;
      final k = _firstWhere(places.length ~/ 2, (k) => places[2 * k] > p.node);
      if (k > 0) return _toc.pointAt(places[2 * k - 1]);
      // Antes da primeira do arquivo: herda a do anterior.
      if (--i < 0) return null;
    }
    // Herdada de um arquivo por ler: a última na ordem do sumário.
    final entry = _placesOf(i)?.last ?? _toc.entriesOf(_toc.spines[i]).last;
    return _toc.pointAt(entry);
  }

  /// A primeira entrada de [spine], na ordem do texto, cuja página está em
  /// `[first, last]`.
  ///
  /// A página pode descer de um lugar para o seguinte (células lado a lado,
  /// floats): até [kScannedPlaces] lugares no arquivo, todos são olhados.
  /// Acima disso é busca binária, que nesses casos pode errar. Um lugar sem
  /// página conta como depois de [last].
  NavPoint? entryStartingIn(
    int spine,
    int first,
    int last,
    PageOfPlace pageOf,
  ) {
    final i = _lastFileUpTo(spine);
    if (i < 0 || _toc.spines[i] != spine) return null;
    final places = _placesOf(i);
    if (places == null) return null;
    final count = places.length ~/ 2;
    int? page(int k) => pageOf(DocumentPosition(spine, places[2 * k], 0));
    bool starts(int? page) => page != null && page >= first && page <= last;
    if (count <= kScannedPlaces) {
      for (var k = 0; k < count; k++) {
        if (starts(page(k))) return _toc.pointAt(places[2 * k + 1]);
      }
      return null;
    }
    final k = _firstWhere(count, (k) {
      final p = page(k);
      return p == null || p >= first;
    });
    return k < count && starts(page(k))
        ? _toc.pointAt(places[2 * k + 1])
        : null;
  }

  /// Onde começa a primeira entrada depois da vista que acaba na página [last]
  /// de [spine]: a da menor página depois dela. Com [after] (rolagem), a
  /// primeira do texto depois dessa posição, que pode já estar na tela.
  ///
  /// `known: false` se ela está num arquivo por ler; `place` nulo, com `known`,
  /// se não há mais entradas no livro. As páginas são olhadas como em
  /// [entryStartingIn]; enquanto o arquivo do lugar não está todo paginado, a
  /// menor pode mudar.
  ({DocumentPosition? place, bool known}) nextStart(
    int spine,
    int last,
    PageOfPlace pageOf, {
    DocumentPosition? after,
  }) {
    final from = after?.spineIndex ?? spine;
    var i = _lastFileUpTo(from);
    if (i >= 0 && _toc.spines[i] == from) {
      final places = _placesOf(i);
      if (places == null) return (place: null, known: false);
      final node = after == null
          ? _nodeAfterPage(places, from, last, pageOf)
          : _nodeAfter(places, after.node);
      if (node != null) {
        return (place: DocumentPosition(from, node, 0), known: true);
      }
    }
    if (++i >= _toc.spines.length) return (place: null, known: true);
    final places = _placesOf(i);
    if (places == null) return (place: null, known: false);
    final next = _toc.spines[i];
    // No começo do arquivo, ou sem página ainda: a primeira do texto.
    final node = places.first == 0
        ? 0
        : _nodeAfterPage(places, next, -1, pageOf) ?? places.first;
    return (place: DocumentPosition(next, node, 0), known: true);
  }

  /// O nó do primeiro lugar depois de [node].
  static int? _nodeAfter(Int32List places, int node) {
    final count = places.length ~/ 2;
    final k = _firstWhere(count, (k) => places[2 * k] > node);
    return k < count ? places[2 * k] : null;
  }

  /// O nó do lugar de menor página depois de [last].
  static int? _nodeAfterPage(
    Int32List places,
    int spine,
    int last,
    PageOfPlace pageOf,
  ) {
    final count = places.length ~/ 2;
    int? page(int k) => pageOf(DocumentPosition(spine, places[2 * k], 0));
    if (count > kScannedPlaces) {
      final k = _firstWhere(count, (k) {
        final p = page(k);
        return p == null || p > last;
      });
      return k < count ? places[2 * k] : null;
    }
    int? node;
    int? least;
    for (var k = 0; k < count; k++) {
      final p = page(k);
      if (p == null || p <= last || least != null && p >= least) continue;
      least = p;
      node = places[2 * k];
    }
    return node;
  }

  /// O índice do último arquivo com entrada até [spine]; −1 sem nenhum.
  int _lastFileUpTo(int spine) =>
      _firstWhere(_toc.spines.length, (i) => _toc.spines[i] > spine) - 1;

  /// Os lugares do arquivo de índice [i], ou `null` se ainda não se sabe.
  Int32List? _placesOf(int i) {
    final known = _places[i];
    if (known != null) return known;
    final spine = _toc.spines[i];
    if (!_finished && _toc.hasAnchors(spine)) return null;
    return _places[i] = placeToc(_toc, spine);
  }

  /// O primeiro índice em `[0, count)` para o qual [test] vale, ou [count]:
  /// dali em diante, ele vale para todos.
  static int _firstWhere(int count, bool Function(int i) test) {
    var lo = 0;
    var hi = count;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (test(mid)) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    return lo;
  }
}
