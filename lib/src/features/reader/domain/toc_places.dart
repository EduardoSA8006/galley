/// Onde começa cada entrada do sumário dentro do arquivo dela: o sumário
/// agrupado por item do spine e a regra dos lugares. Funções puras, usadas
/// pelo worker (com a árvore do arquivo) e pela sessão (sem ela).
library;

import 'dart:typed_data';

import 'package:galley/src/core/text/white_space.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';

/// Os lugares do sumário num arquivo lido (o item [spine] do spine): os pares
/// de [placeToc].
typedef TocPlaces = ({int spine, Int32List places});

/// O sumário em ordem, sem as entradas que não dão nome: as sem link, fora
/// do spine ou sem texto. Cada entrada tem um número, o mesmo no worker e no
/// raiz (os dois leem o sumário do mesmo livro).
final class TocEntries {
  /// Agrupa [toc] pelos itens do spine a que os caminhos levam
  /// ([spineOfPath], de `spineIndexByPath`).
  factory TocEntries(List<NavPoint> toc, Map<String, int> spineOfPath) {
    final points = <NavPoint>[];
    final depths = <int>[];
    final bySpine = <int, List<int>>{};
    final anchored = <int>{};
    // Entradas vizinhas costumam ser do mesmo arquivo: os mapas só são
    // consultados quando o caminho muda.
    String? path;
    int? spine;
    List<int>? entries;
    // Pilha explícita: as listas abertas e onde cada uma está.
    final lists = [toc];
    final next = [0];
    while (lists.isNotEmpty) {
      final level = lists.length - 1;
      final i = next[level]++;
      if (i >= lists[level].length) {
        lists.removeLast();
        next.removeLast();
        continue;
      }
      final p = lists[level][i];
      if (p.path != path) {
        path = p.path;
        spine = path == null ? null : spineOfPath[path];
        entries = bySpine[spine];
      }
      if (spine != null && _hasText(p.label, 0, p.label.length)) {
        (entries ??= bySpine[spine] = []).add(points.length);
        points.add(p);
        depths.add(level);
        if (_anchorOf(p) != null) anchored.add(spine);
      }
      if (p.children.isNotEmpty) {
        lists.add(p.children);
        next.add(0);
      }
    }
    return TocEntries._(
      points,
      depths,
      bySpine,
      anchored,
      Int32List.fromList(bySpine.keys.toList()..sort()),
    );
  }

  TocEntries._(
    this._points,
    this._depths,
    this._bySpine,
    this._anchored,
    this.spines,
  );

  final List<NavPoint> _points;
  final List<int> _depths;
  final Map<int, List<int>> _bySpine;
  final Set<int> _anchored;

  /// Os arquivos com entrada, em ordem crescente.
  final Int32List spines;

  /// A entrada de número [entry].
  NavPoint pointAt(int entry) => _points[entry];

  /// [point] é uma entrada do sumário que leva ao arquivo [spine], a mesma
  /// instância: não a de uma lista de páginas, nem uma criada pelo app.
  bool holds(NavPoint point, int spine) =>
      entriesOf(spine).any((i) => identical(_points[i], point));

  /// O nível de [entry] no sumário (0 = o de fora).
  int depthOf(int entry) => _depths[entry];

  /// As entradas do arquivo [spine], na ordem do sumário; vazia sem nenhuma.
  List<int> entriesOf(int spine) => _bySpine[spine] ?? const [];

  /// Alguma entrada de [spine] tem âncora.
  bool hasAnchors(int spine) => _anchored.contains(spine);
}

/// O `id` a que [p] leva, ou `null` se leva ao começo do arquivo.
String? _anchorOf(NavPoint p) {
  final fragment = p.fragment;
  return fragment == null || fragment.isEmpty ? null : fragment;
}

/// Os lugares de [spine]: pares (nó, entrada) em ordem de nó, um par por
/// lugar. Sem [tree], toda âncora conta como inexistente.
///
/// O lugar é o nó da âncora, ou 0 (o começo do arquivo) sem âncora ou sem
/// conteúdo antes dela. Entradas sem conteúdo entre elas são um lugar só: o
/// nó é o da primeira âncora, e a entrada, a mais funda (em empate, a
/// primeira). Uma âncora inexistente só conta, no começo, se nenhuma entrada
/// do arquivo tem lugar.
Int32List placeToc(TocEntries toc, int spine, {DocumentTree? tree}) {
  final entries = toc.entriesOf(spine);
  if (entries.isEmpty) return Int32List(0);
  // `nó << 32 | entrada` das que têm lugar: ordenar os inteiros ordena pelo nó
  // e, no mesmo nó, pelo sumário. (O pacote não roda na web.)
  final found = Int64List(entries.length);
  var count = 0;
  var sorted = true;
  var deepest = entries.first;
  for (final entry in entries) {
    if (toc.depthOf(entry) > toc.depthOf(deepest)) deepest = entry;
    final id = _anchorOf(toc.pointAt(entry));
    final node = id == null ? 0 : tree?.elementById(id);
    if (node == null) continue;
    final key = node << 32 | entry;
    if (count > 0 && key < found[count - 1]) sorted = false;
    found[count++] = key;
  }
  if (count == 0) found[count++] = deepest;
  if (!sorted) Int64List.sublistView(found, 0, count).sort();
  final out = Int32List(2 * count);
  var length = 0;
  // Até onde já se olhou: cada nó do arquivo é visto uma vez no máximo.
  var from = -1;
  for (var i = 0; i < count; i++) {
    final node = found[i] >> 32;
    final entry = found[i] & 0xFFFFFFFF;
    var apart = false;
    if (node > 0 && tree != null) {
      if (from < 0) from = _contentStart(tree);
      apart = _hasContent(tree, from, node);
      if (node > from) from = node;
    }
    if (apart || length == 0) {
      out[length++] = apart ? node : 0;
      out[length++] = entry;
    } else if (toc.depthOf(entry) > toc.depthOf(out[length - 1])) {
      out[length - 1] = entry;
    }
  }
  return length == out.length ? out : out.sublist(0, length);
}

/// O nó em que o conteúdo pode começar: o `body` ou, sem ele (um SVG), a raiz.
int _contentStart(DocumentTree tree) =>
    tree.elementsNamed(Namespaces.xhtml, 'body').firstOrNull ?? 0;

/// Elementos que são conteúdo sem ter texto. O `hr` não conta: em muitos
/// livros ele é tudo o que há antes do primeiro título.
const Set<String> _contentElements = {
  'img', 'image', 'svg', 'math', 'video', 'audio', 'object', 'embed', //
  'canvas', 'iframe',
};

/// Há texto que não seja só espaço, imagem ou afim nos nós `[from, to)`.
bool _hasContent(DocumentTree tree, int from, int to) {
  for (var n = from; n < to; n++) {
    switch (tree.kindOf(n)) {
      case NodeKind.document:
        break;
      case NodeKind.element:
        if (_contentElements.contains(tree.localNameOf(n))) return true;
      case NodeKind.text:
        if (_hasText(tree.text, tree.textStartOf(n), tree.textEndOf(n)) &&
            !_isCode(tree, tree.parentOf(n))) {
          return true;
        }
    }
  }
  return false;
}

/// O texto de `style` e `script` nunca aparece.
bool _isCode(DocumentTree tree, int n) {
  if (tree.kindOf(n) != NodeKind.element) return false;
  final name = tree.localNameOf(n);
  return name == 'style' || name == 'script';
}

/// Há algo que se veja em `[start, end)` de [text]: nem espaço, nem o de
/// largura zero (U+200B), nem o hífen opcional (U+00AD).
bool _hasText(String text, int start, int end) {
  for (var i = start; i < end; i++) {
    final c = text.codeUnitAt(i);
    if (!isRegExpSpace(c) && c != 0x200B && c != 0xAD) return true;
  }
  return false;
}
