/// Texto de um capítulo em ordem de leitura, ligado às posições do
/// documento (spec §8.2e): serve à seleção, às notas, à busca e à fala.
library;

import 'dart:typed_data';

import '../../document/domain/document_tree.dart';
import '../../document/domain/names.dart';
import '../../layout/domain/document_position.dart';
import '../../layout/domain/estimate.dart' show isBlockLevelDisplay;
import '../../style/domain/css_value.dart';
import '../../style/domain/properties.dart';
import '../../style/domain/styled_document.dart';
import 'chapter_links.dart';
import 'notes.dart';

/// Papel de uma faixa do [ReadingText] (marcação de leitura, para a fala
/// pular e a busca destacar; quem decide o evento do toque é a
/// classificação da nota).
enum TextRole {
  /// Chamada de nota (`1` de `<sup><a>1</a></sup>`).
  noteRef,

  /// Corpo de nota que fica no fluxo: elemento com marca de nota (nota de
  /// fim, nota não oculta) e, com [NoteContext], os blocos das notas que a
  /// classificação do popup reconhece (EPUB 2 sem marcação).
  noteBody,

  /// Link de volta da nota para a chamada (`↩`, `Voltar`): marca
  /// `backlink`/`doc-backlink`, texto só de seta ([isBacklinkText]) ou,
  /// com [NoteContext], `href` para uma chamada reconhecida.
  backlink,

  /// Anotação de ruby (`rt`).
  rubyAnnotation,

  /// Os demais links.
  link,
}

/// Caractere que ocupa o lugar de uma imagem no texto.
const String _objectReplacementChar = '￼';
const int _softHyphen = 0x00AD;

/// O texto visível de um capítulo, em ordem de leitura, e o mapa de cada
/// trecho dele para o documento.
///
/// O texto é dividido em trechos contíguos: o trecho `i` começa em
/// `pieceStart[i]` e cobre o nó `pieceNode[i]` a partir do deslocamento
/// `pieceOffset[i]`, um caractere do texto por unidade UTF-16 do nó; −1 em
/// `pieceOffset` é um elemento (`br`, imagem), que ocupa um caractere. O
/// `\n` entre blocos aponta para o que vem depois dele.
final class ReadingText {
  /// Cria o texto; use [buildReadingText].
  ReadingText({
    required this.spine,
    required this.nodeCount,
    required this.text,
    required this.pieceStart,
    required this.pieceNode,
    required this.pieceOffset,
    required Map<int, String> imageAlts,
    required List<({int start, int end, TextRole role})> roles,
    Int32List? hiddenNodes,
    Int32List? languageRunStart,
    List<String?> languageRunValue = const [],
    Int32List? closingBreaks,
  }) : hiddenNodes = hiddenNodes ?? Int32List(0),
       closingBreaks = closingBreaks ?? Int32List(0),
       languageRunStart = languageRunStart ?? Int32List(0),
       languageRunValue = List.unmodifiable(languageRunValue),
       assert(
         pieceStart.length == pieceNode.length &&
             pieceStart.length == pieceOffset.length,
         'trechos não paralelos',
       ),
       assert(
         (languageRunStart?.length ?? 0) == languageRunValue.length,
         'corridas de idioma não paralelas',
       ),
       imageAlts = Map.unmodifiable(imageAlts),
       roles = List.unmodifiable(roles);

  /// O item do spine.
  final int spine;

  /// Nós do documento (o [end] do capítulo).
  final int nodeCount;

  /// O texto: sem `display: none`, `visibility: hidden` nem notas
  /// ocultas; espaços colapsados como o CSS manda; `\n` entre blocos e em
  /// `br`; sem U+00AD do livro; U+FFFC por imagem; sem `text-transform`.
  final String text;

  /// Início de cada trecho no [text] (crescente).
  final Int32List pieceStart;

  /// Nó de cada trecho.
  final Int32List pieceNode;

  /// Deslocamento no nó do início de cada trecho; −1 = elemento.
  final Int32List pieceOffset;

  /// `alt` de cada imagem, pelo índice do U+FFFC dela no [text] (só as
  /// que têm texto alternativo).
  final Map<int, String> imageAlts;

  /// Faixas `[start, end)` do [text] com papel, por `start` crescente.
  final List<({int start, int end, TextRole role})> roles;

  /// Os nós ocultos, em pares `[início, fim)` de nós, crescentes e sem
  /// sobreposição: subárvores com `display: none`, notas ocultas, imagens
  /// e textos com `visibility: hidden`, conteúdo estrangeiro sem texto e
  /// os textos fora do `body`. Uma posição num deles não cai no texto.
  final Int32List hiddenNodes;

  /// Início de cada corrida de idioma no [text] (crescente): a corrida `i`
  /// vai de `languageRunStart[i]` ao início da seguinte. Vazio se o texto
  /// é vazio.
  final Int32List languageRunStart;

  /// Idioma de cada corrida (ver [languageAt]).
  final List<String?> languageRunValue;

  /// Os `\n` de `br`, `pre` ou `pre-line` que fecham um bloco
  /// (crescentes): depois de um `\n` o separador entre blocos não é
  /// escrito, e este `\n` faz as vezes dele em [isBlockBreak].
  final Int32List closingBreaks;

  /// `true` se o nó [node] está oculto (ver [hiddenNodes]).
  bool isHiddenNode(int node) {
    final h = hiddenNodes;
    // Último par com início <= node.
    var lo = 0;
    var hi = (h.length >> 1) - 1;
    var k = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (h[2 * mid] <= node) {
        k = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return k >= 0 && node < h[2 * k + 1];
  }

  /// O fim do capítulo: depois do último nó.
  DocumentPosition get end => DocumentPosition(spine, nodeCount, 0);

  /// A posição do caractere [offset] do [text] (`text.length` → [end]).
  DocumentPosition positionAt(int offset) {
    RangeError.checkValueInInterval(offset, 0, text.length, 'offset');
    if (offset == text.length) return end;
    final k = _pieceAt(offset);
    final o = pieceOffset[k];
    return DocumentPosition(
      spine,
      pieceNode[k],
      o < 0 ? 0 : o + offset - pieceStart[k],
    );
  }

  /// `true` se o caractere [offset] é o `\n` entre blocos. O `\n` de `br`,
  /// `pre` e `pre-line` não é, salvo quando fecha o bloco e faz as vezes
  /// do separador ([closingBreaks]: `<p>um<br/></p><p>dois</p>`).
  bool isBlockBreak(int offset) {
    RangeError.checkValidIndex(offset, text, 'offset', text.length);
    final k = _pieceAt(offset);
    if (pieceStart[k] == offset && _isSeparator(k)) return true;
    var lo = 0;
    var hi = closingBreaks.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final v = closingBreaks[mid];
      if (v == offset) return true;
      if (v < offset) {
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return false;
  }

  /// O idioma declarado mais próximo do nó do caractere [offset], subindo
  /// até o `<html>`: `xml:lang` vence `lang` no mesmo elemento, o valor é
  /// aparado. `null` sem declaração; `''` para `lang=""` explícito (o
  /// idioma do livro fica por conta de quem chama).
  String? languageAt(int offset) {
    RangeError.checkValidIndex(offset, text, 'offset', text.length);
    var lo = 0;
    var hi = languageRunStart.length - 1;
    var k = 0;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (languageRunStart[mid] <= offset) {
        k = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return languageRunValue[k];
  }

  /// A posição logo depois do caractere `end − 1` do [text]: o fim
  /// exclusivo de um resultado de busca ou de uma frase. Num trecho de
  /// texto é `(nó, deslocamento + 1)`; num elemento (`br`, imagem) e no
  /// `\n` entre blocos, [positionAt] de [end]; `0` → `positionAt(0)`.
  DocumentPosition endPositionAt(int end) {
    RangeError.checkValueInInterval(end, 0, text.length, 'end');
    if (end == 0) return positionAt(0);
    final k = _pieceAt(end - 1);
    final o = pieceOffset[k];
    if (o < 0 || (pieceStart[k] == end - 1 && _isSeparator(k))) {
      return positionAt(end);
    }
    return DocumentPosition(spine, pieceNode[k], o + end - pieceStart[k]);
  }

  /// O índice no [text] do próximo ponto visível a partir de [p] (o
  /// próprio caractere, se [p] aponta para um). O `\n` entre blocos não é
  /// ponto visível: o que cai nele vai para o começo do bloco seguinte.
  ///
  /// [p] de outro item do spine → [ArgumentError].
  int offsetOf(DocumentPosition p) {
    if (p.spineIndex != spine) {
      throw ArgumentError.value(p, 'p', 'position of another chapter ($spine)');
    }
    final count = pieceStart.length;
    final pn = p.node;
    final po = p.offset;
    // Último trecho com (nó, deslocamento) <= p; no empate, o último (o
    // caractere ganha do `\n` que aponta para ele).
    var lo = 0;
    var hi = count - 1;
    var k = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final n = pieceNode[mid];
      final o = pieceOffset[mid] < 0 ? 0 : pieceOffset[mid];
      if (n < pn || (n == pn && o <= po)) {
        k = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    if (k < 0) return 0;
    final start = pieceStart[k];
    final o = pieceOffset[k];
    if (pieceNode[k] == pn) {
      if (o < 0 && po == 0) return start;
      final delta = po - o;
      if (o >= 0 && delta < _pieceEnd(k) - start) return start + delta;
    }
    // Depois do trecho k: o início do seguinte, pulando o `\n` entre
    // blocos (ele aponta para o conteúdo que vem depois e não é visível).
    if (k + 1 >= count) return text.length;
    return _isSeparator(k + 1) ? pieceStart[k + 2] : pieceStart[k + 1];
  }

  int _pieceEnd(int k) =>
      k + 1 < pieceStart.length ? pieceStart[k + 1] : text.length;

  /// `true` se o trecho [k] é o `\n` entre blocos: um caractere com a
  /// mesma posição do trecho seguinte.
  bool _isSeparator(int k) =>
      k + 1 < pieceStart.length &&
      pieceNode[k] == pieceNode[k + 1] &&
      pieceOffset[k] == pieceOffset[k + 1] &&
      pieceStart[k + 1] == pieceStart[k] + 1;

  /// O trecho que contém o caractere [offset] (`0 <= offset < length`).
  int _pieceAt(int offset) {
    var lo = 0;
    var hi = pieceStart.length - 1;
    var k = 0;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (pieceStart[mid] <= offset) {
        k = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return k;
  }

  /// O fim de um intervalo que acaba em [p]: [offsetOf], sem o `\n` entre
  /// blocos logo antes (o intervalo acaba no bloco anterior).
  int endOffsetOf(DocumentPosition p) {
    final r = offsetOf(p);
    if (r == 0) return r;
    final k = _pieceAt(r - 1);
    return pieceStart[k] == r - 1 && _isSeparator(k) ? r - 1 : r;
  }

  /// O texto entre [a] e [b] (em qualquer ordem), de [offsetOf] do
  /// primeiro a [endOffsetOf] do segundo, sem os U+FFFC das imagens.
  /// Posições de outro item do spine → [ArgumentError].
  String textBetween(DocumentPosition a, DocumentPosition b) {
    if (a.spineIndex != spine || b.spineIndex != spine) {
      throw ArgumentError('range outside chapter $spine: $a, $b');
    }
    if (a > b) (a, b) = (b, a);
    final start = offsetOf(a);
    final end = endOffsetOf(b);
    if (end <= start) return '';
    return text.substring(start, end).replaceAll(_objectReplacementChar, '');
  }

  /// Bytes retidos (estimativa).
  int get retainedBytes {
    var bytes =
        64 +
        16 +
        text.length * 2 +
        pieceStart.lengthInBytes +
        pieceNode.lengthInBytes +
        pieceOffset.lengthInBytes +
        roles.length * 40 +
        languageRunStart.lengthInBytes +
        closingBreaks.lengthInBytes +
        languageRunValue.length * 8;
    for (final alt in imageAlts.values) {
      bytes += 32 + alt.length * 2;
    }
    for (final lang in languageRunValue) {
      if (lang != null) bytes += 16 + lang.length * 2;
    }
    return bytes;
  }
}

/// `true` se [a] e [b], estilos do mesmo documento, dão o mesmo
/// [buildReadingText]: o texto e os papéis só leem `display`,
/// `visibility`, `white-space` e `vertical-align` de cada elemento (a
/// fonte, o tamanho, o espaçamento e as cores não mudam o texto).
///
/// O worker usa isto para não refazer o texto num `restyle` que não muda
/// a estrutura do capítulo. Custo linear no número de nós.
bool sameReadingStyle(StyledDocument a, StyledDocument b) {
  if (identical(a, b)) return true;
  final ea = a.elementStyles;
  final eb = b.elementStyles;
  if (ea.length != eb.length) return false;
  final ka = _readingKeys(a);
  final kb = _readingKeys(b);
  for (var n = 0; n < ea.length; n++) {
    final sa = ea[n];
    final sb = eb[n];
    if (sa < 0 || sb < 0) {
      if (sa != sb) return false;
      continue;
    }
    if (ka[sa] != kb[sb]) return false;
  }
  return true;
}

/// Por estilo: os valores que [buildReadingText] lê.
List<(CssValue, CssValue, CssValue, CssValue)> _readingKeys(
  StyledDocument styled,
) => [
  for (final s in styled.styles)
    (
      s[PropertyId.display],
      s[PropertyId.visibility],
      s[PropertyId.whiteSpace],
      s[PropertyId.verticalAlign],
    ),
];

int _displayOf(StyledDocument styled, int style) {
  final v = styled.styles[style][PropertyId.display];
  return v is CssKeyword ? v.id : CssKeywords.inline;
}

/// `true` se a chamada [element] está em sobrescrito: ela ou um ancestral
/// até o bloco é `<sup>` ou tem `vertical-align: super`, ou todo o texto
/// visível dela está dentro de descendentes assim (`<a><sup>1</sup></a>`).
bool callIsSuperscript(DocumentTree tree, StyledDocument styled, int element) {
  final styles = styled.elementStyles;
  for (
    var el = element;
    el >= 0 && tree.kindOf(el) == NodeKind.element;
    el = tree.parentOf(el)
  ) {
    final style = styles[el];
    if (el != element &&
        style >= 0 &&
        isBlockLevelDisplay(_displayOf(styled, style))) {
      break;
    }
    if (_isSuperscriptElement(tree, styled, el)) return true;
  }
  return _textAllSuperscript(tree, styled, element);
}

/// `true` se [el] é `<sup>` ou tem `vertical-align: super`.
bool _isSuperscriptElement(DocumentTree tree, StyledDocument styled, int el) {
  if (tree.namespaceOf(el) == Namespaces.xhtml &&
      tree.localNameOf(el) == 'sup') {
    return true;
  }
  final style = styled.elementStyles[el];
  if (style < 0) return false;
  final v = styled.styles[style][PropertyId.verticalAlign];
  return v is CssKeyword && v.id == CssKeywords.superKeyword;
}

final RegExp _nonBlank = RegExp(r'\S');

/// `true` se todo o texto visível (não branco, fora de `display: none`) de
/// [element] está dentro de descendentes em sobrescrito
/// (`<a><sup>1</sup></a>`), e há algum.
bool _textAllSuperscript(
  DocumentTree tree,
  StyledDocument styled,
  int element,
) {
  final styles = styled.elementStyles;
  final end = subtreeEnd(tree, element);
  var any = false;
  var n = element + 1;
  while (n < end) {
    if (tree.kindOf(n) == NodeKind.element) {
      final style = styles[n];
      if (style >= 0 && _displayOf(styled, style) == CssKeywords.none) {
        n = subtreeEnd(tree, n);
        continue;
      }
      if (_isSuperscriptElement(tree, styled, n)) {
        // Texto desta subárvore está em sobrescrito.
        final subEnd = subtreeEnd(tree, n);
        for (var t = n + 1; t < subEnd; t++) {
          if (tree.kindOf(t) == NodeKind.text &&
              _nonBlank.hasMatch(tree.textOf(t))) {
            any = true;
            break;
          }
        }
        n = subEnd;
        continue;
      }
    } else if (tree.kindOf(n) == NodeKind.text &&
        _nonBlank.hasMatch(tree.textOf(n))) {
      return false;
    }
    n++;
  }
  return any;
}

/// O que [buildReadingText] precisa saber das notas do livro além do
/// próprio capítulo, para os papéis [TextRole.noteBody] e
/// [TextRole.backlink] das notas reconhecidas pela classificação do popup.
final class NoteContext {
  /// Cria o contexto.
  const NoteContext({
    required this.path,
    this.incoming = const {},
    this.isNavTarget,
  });

  /// Caminho no zip do capítulo (o de [linkPass]).
  final String path;

  /// As chamadas de outros arquivos que apontam para este, pelo `id` do
  /// alvo.
  final Map<String, List<NoteCallSignals>> incoming;

  /// `true` se `(path, id)` é alvo da navegação do livro; sem ele, nenhum
  /// alvo é.
  final bool Function(String path, String id)? isNavTarget;
}

/// Monta o [ReadingText] do capítulo [spine] a partir da árvore, do estilo
/// calculado e da tabela de links ([linkPass]).
///
/// Percorre o `body` em pré-ordem e pula `display: none`,
/// `visibility: hidden` e as notas de [ChapterLinks.hiddenNotes]. Os papéis
/// ([ReadingText.roles]) não mudam [links]:
/// - `backlink` para o link com marca de volta ([hasBacklinkMark]), com
///   texto só de seta ([isBacklinkText]) ou, com [notes], que aponta para
///   uma chamada reconhecida (do mesmo documento ou de
///   [NoteContext.incoming]);
/// - `noteRef` para a chamada semântica ou com texto curto
///   ([isNoteRefText]) em sobrescrito ([callIsSuperscript]) e, com [notes],
///   para a que a classificação do popup reconhece no mesmo documento, com
///   forma de chamada ([_looksLikeCall]: o "3" de "ver nota 3" é texto) e
///   texto antes dela no bloco (o número que abre a linha de um sumário não
///   é chamada);
/// - `noteBody` para elemento com marca de nota ([hasNoteMark]) que fica
///   no fluxo e, com [notes], para os blocos ([extractNote]) das notas que
///   a classificação do popup ([targetSignals]) reconhece: as dos links
///   internos do mesmo documento e as das chamadas de outros arquivos;
/// - `rubyAnnotation` para `rt`; `link` para os demais links.
///
/// [styled] de outro documento (número de nós diferente) →
/// [ArgumentError].
ReadingText buildReadingText(
  int spine,
  DocumentTree tree,
  StyledDocument styled,
  ChapterLinks links, {
  NoteContext? notes,
}) {
  if (styled.elementStyles.length != tree.nodeCount) {
    throw ArgumentError('style of another document');
  }
  final builder = _TextBuilder(tree, styled, links)
    ..walk()
    ..finishLanguageRuns();
  final pieceStart = Int32List.fromList(builder.starts);
  final text = ReadingText(
    spine: spine,
    nodeCount: tree.nodeCount,
    text: builder.out.toString(),
    pieceStart: pieceStart,
    pieceNode: Int32List.fromList(builder.nodes),
    pieceOffset: Int32List.fromList(builder.offsets),
    imageAlts: builder.alts,
    roles: const [],
    hiddenNodes: Int32List.fromList(builder.hidden),
    languageRunStart: Int32List.fromList(builder.langStarts),
    languageRunValue: builder.langValues,
    closingBreaks: Int32List.fromList(builder.closingBreaks),
  );
  final roles = _roles(text, tree, styled, links, builder.rubyTexts, notes);
  if (roles.isEmpty) return text;
  return ReadingText(
    spine: spine,
    nodeCount: tree.nodeCount,
    text: text.text,
    pieceStart: text.pieceStart,
    pieceNode: text.pieceNode,
    pieceOffset: text.pieceOffset,
    imageAlts: text.imageAlts,
    roles: roles,
    hiddenNodes: text.hiddenNodes,
    languageRunStart: text.languageRunStart,
    languageRunValue: text.languageRunValue,
    closingBreaks: text.closingBreaks,
  );
}

List<({int start, int end, TextRole role})> _roles(
  ReadingText text,
  DocumentTree tree,
  StyledDocument styled,
  ChapterLinks links,
  List<int> rubyTexts,
  NoteContext? notes,
) {
  final spine = text.spine;
  final out = <({int start, int end, TextRole role})>[];
  void add(int element, int end, TextRole role) {
    final s = text.offsetOf(DocumentPosition(spine, element, 0));
    final e = text.endOffsetOf(DocumentPosition(spine, end, 0));
    if (s < e) out.add((start: s, end: e, role: role));
  }

  // Notas reconhecidas pela classificação do popup: os `id`s das chamadas
  // do mesmo documento, as chamadas recebidas (`caminho\0id`) e os blocos
  // de nota já marcados.
  final callIds = <String>{};
  final calls = <int>{};
  final incomingCalls = <String>{};
  if (notes != null) {
    final bodies = <int>{};
    void addBody(int target, List<String> ids) {
      if (!bodies.add(noteBlockOf(tree, target))) return;
      final note = extractNote(
        tree,
        target,
        callId: ids.isEmpty ? null : ids.first,
      );
      if (note == null) return;
      add(
        note.blocks.first,
        subtreeEnd(tree, note.blocks.last),
        TextRole.noteBody,
      );
    }

    final path = notes.path;
    final isNavTarget = notes.isNavTarget;
    // Em ordem de documento: um link para uma chamada já reconhecida é de
    // volta, não outra nota (o número sobrescrito de volta na nota).
    for (final entry in links.entries) {
      final id = entry.targetId;
      if (id == null || entry.targetPath != path || callIds.contains(id)) {
        continue;
      }
      final a = entry.element;
      if (hasBacklinkMark(tree, a) || isBacklinkSubtree(tree, a)) {
        continue;
      }
      final target = tree.elementById(id);
      if (target == null) continue;
      final call = callSignals(
        tree,
        a,
        path: path,
        superscript: callIsSuperscript(tree, styled, a),
      );
      final signals = targetSignals(
        call,
        tree,
        target,
        targetIsNavTarget: isNavTarget?.call(path, id) ?? false,
        sameDocument: true,
      );
      if (signals.detection == null) continue;
      callIds.addAll(call.callIds);
      if (!call.superscript &&
          _looksLikeCall(text, a, entry.subtreeEnd, short: call.shortText) &&
          _hasTextBefore(tree, a)) {
        calls.add(a);
      }
      // Alvo com marca: o elemento marcado já é `noteBody` (abaixo).
      if (!signals.semanticTarget) addBody(target, call.callIds);
    }
    for (final MapEntry(key: id, value: calls) in notes.incoming.entries) {
      final target = tree.elementById(id);
      if (target == null) continue;
      final navTarget = isNavTarget?.call(path, id) ?? false;
      for (final call in calls) {
        // Um link de volta de outro arquivo (`<sup><a href="cap1#r1">1`
        // nas notas) chega como chamada: o alvo é a própria chamada deste
        // arquivo, não uma nota.
        if (call.path != path &&
            _isCallBackTo(tree, styled, links, target, call.path)) {
          continue;
        }
        final signals = targetSignals(
          call,
          tree,
          target,
          targetIsNavTarget: navTarget,
          sameDocument: call.path == path,
        );
        if (signals.detection == null) continue;
        for (final c in call.callIds) {
          incomingCalls.add('${call.path}\u0000$c');
        }
        if (!signals.semanticTarget) addBody(target, call.callIds);
      }
    }
  }

  // Sem o token `backlink` nem atributo `role` no documento, nenhum link
  // tem marca de volta (evita a lista de `epubTypesOf` por link).
  final anyBacklinkMark =
      tree.tokens.lookup('backlink') != null ||
      tree.names.lookup(Namespaces.none, 'role') != null;

  bool pointsToCall(LinkEntry entry) {
    final id = entry.targetId;
    if (id == null) return false;
    if (callIds.isNotEmpty &&
        entry.targetPath == notes!.path &&
        callIds.contains(id)) {
      return true;
    }
    return incomingCalls.isNotEmpty &&
        incomingCalls.contains('${entry.targetPath}\u0000$id');
  }

  for (final entry in links.entries) {
    final a = entry.element;
    final internal = entry.kind == LinkKind.internal;
    final TextRole role;
    if ((internal && pointsToCall(entry)) ||
        (anyBacklinkMark && hasBacklinkMark(tree, a)) ||
        isBacklinkSubtree(tree, a)) {
      role = TextRole.backlink;
    } else if (entry.semanticRef ||
        calls.contains(a) ||
        (internal &&
            isNoteRefText(textContentOf(tree, a)) &&
            callIsSuperscript(tree, styled, a))) {
      role = TextRole.noteRef;
    } else {
      role = TextRole.link;
    }
    add(a, entry.subtreeEnd, role);
  }
  for (final rt in rubyTexts) {
    add(rt, subtreeEnd(tree, rt), TextRole.rubyAnnotation);
  }
  // Notas no fluxo (as ocultas não têm texto: faixa vazia).
  var n = 0;
  while (n < tree.nodeCount) {
    if (tree.kindOf(n) == NodeKind.element && hasNoteMark(tree, n)) {
      final end = subtreeEnd(tree, n);
      add(n, end, TextRole.noteBody);
      n = end;
      continue;
    }
    n++;
  }
  out.sort((x, y) => x.start != y.start ? x.start - y.start : y.end - x.end);
  return out;
}

/// `true` se o alvo [target] de uma chamada vinda de [fromPath] é uma
/// chamada deste documento de volta para [fromPath]: [target] é (ou está
/// dentro de) um link interno para [fromPath], ou é um elemento em linha
/// (`<sup id="r1"><a href="notas.xhtml#n1">`) que o contém, **e** há texto
/// antes dele no bloco.
///
/// Chamada e nota costumam apontar uma para a outra (`<a id="r1"
/// href="notas#n1">` ↔ `<a id="n1" href="cap1#r1">`); o que as separa é a
/// posição: a chamada vem depois do texto que anota, o marcador da nota
/// abre o bloco dela.
bool _isCallBackTo(
  DocumentTree tree,
  StyledDocument styled,
  ChapterLinks links,
  int target,
  String fromPath,
) {
  bool back(LinkEntry? e) =>
      e != null && e.kind == LinkKind.internal && e.targetPath == fromPath;
  var link = back(links.linkAt(target));
  if (!link) {
    final style = styled.elementStyles[target];
    if (style >= 0 && isBlockLevelDisplay(_displayOf(styled, style))) {
      return false;
    }
    // Primeira entrada depois de [target], dentro da subárvore dele.
    final entries = links.entries;
    var lo = 0;
    var hi = entries.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (entries[mid].element <= target) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final end = subtreeEnd(tree, target);
    for (var i = lo; i < entries.length && entries[i].element < end; i++) {
      if (back(entries[i])) {
        link = true;
        break;
      }
    }
  }
  return link && _hasTextBefore(tree, target);
}

final RegExp _bracketedCall = RegExp(r'^(\[[^\[\]()]+\]|\([^\[\]()]+\))$');
final RegExp _symbolCall = RegExp(r'^[\[(]?[*†‡§¶]+[\])]?$');
final RegExp _bareCall = RegExp(r'^[a-zA-Z0-9]+$');

/// O fim de um texto em que se cola uma chamada: letra (com os acentos dela)
/// ou pontuação de fecho. `.`, `,`, `:` e `;` depois de um dígito juntam
/// números ("3,4"); aspas só fecham coladas ao que vem antes delas.
final RegExp _callAnchor = RegExp(
  r'([\p{L}\p{M}!?…)\]}。、，．！？；：）」』】〉》]'
  r'|(?<!\p{Nd})[.,:;]'
  r'|[\p{L}\p{M}\p{Nd}.,:;!?…)\]}"”’»›“‘«‹'
  "'"
  r']["”’»›“‘«‹'
  "'"
  r'])$',
  unicode: true,
);

/// `true` se o link `[element, end)`, sem sobrescrito nem marca de chamada,
/// tem forma de chamada de nota, e não de texto da frase ("ver nota 3"):
/// entre colchetes ou parênteses, um símbolo de nota, ou colado ao texto
/// antes dele ([_callAnchor]). [short]: [NoteCallSignals.shortText].
bool _looksLikeCall(
  ReadingText text,
  int element,
  int end, {
  required bool short,
}) {
  final from = text.offsetOf(DocumentPosition(text.spine, element, 0));
  final to = text.endOffsetOf(DocumentPosition(text.spine, end, 0));
  if (from >= to) return false;
  final link = text.text.substring(from, to);
  final label = link.trim();
  if (_symbolCall.hasMatch(label)) return true;
  if (!short) return false;
  if (_bracketedCall.hasMatch(label)) return true;
  // Com o espaço de antes dentro do link, não está colado.
  return _bareCall.hasMatch(link.trimRight()) &&
      _callAnchor.hasMatch(text.text.substring(from < 4 ? 0 : from - 4, from));
}

/// `true` se há texto antes de [node] no bloco dele ([noteBlockOf]).
bool _hasTextBefore(DocumentTree tree, int node) {
  for (var n = noteBlockOf(tree, node) + 1; n < node; n++) {
    if (tree.kindOf(n) == NodeKind.text && tree.textOf(n).trim().isNotEmpty) {
      return true;
    }
  }
  return false;
}

bool _isCollapsible(int c) =>
    c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C;

/// Tratamento de espaço de um estilo.
enum _Space { collapse, preLine, preserve }

final class _TextBuilder {
  _TextBuilder(this.tree, this.styled, ChapterLinks links)
    : _hidden = links.hiddenNotes,
      _spaces = List<_Space?>.filled(styled.styles.length, null),
      _invisible = List<bool?>.filled(styled.styles.length, null),
      _xmlLangId = tree.names.lookup(Namespaces.xml, 'lang') ?? -1,
      _langId = tree.names.lookup(Namespaces.none, 'lang') ?? -1;

  final DocumentTree tree;
  final StyledDocument styled;
  final Int32List _hidden;
  final List<_Space?> _spaces;
  final List<bool?> _invisible;

  /// Ids dos atributos `xml:lang` e `lang` (−1 se o documento não os tem).
  final int _xmlLangId;
  final int _langId;

  final StringBuffer out = StringBuffer();
  final List<int> starts = [];
  final List<int> nodes = [];
  final List<int> offsets = [];
  final Map<int, String> alts = {};

  /// Ver [ReadingText.closingBreaks].
  final List<int> closingBreaks = [];

  /// `rt` visíveis, para o papel [TextRole.rubyAnnotation].
  final List<int> rubyTexts = [];

  /// Nós ocultos, em pares `[início, fim)` crescentes (ver
  /// [ReadingText.hiddenNodes]).
  final List<int> hidden = [];

  /// Marca `[start, end)` como oculto (em ordem; junta com o anterior).
  void _hide(int start, int end) {
    if (end <= start) return;
    if (hidden.isNotEmpty && hidden.last >= start) {
      if (end > hidden.last) hidden.last = end;
      return;
    }
    hidden
      ..add(start)
      ..add(end);
  }

  /// Marca os nós de texto de `[start, end)` como ocultos.
  void _hideTexts(int start, int end) {
    for (var n = start; n < end; n++) {
      if (tree.kindOf(n) == NodeKind.text) _hide(n, n + 1);
    }
  }

  /// Corridas de idioma (ver [ReadingText.languageRunStart]).
  final List<int> langStarts = [];
  final List<String?> langValues = [];

  /// Idioma do elemento corrente. Os elementos que o mudam empilham o nó
  /// ([_langNodes]) e o idioma de fora ([_langOuter]); os demais herdam.
  String? _lang;
  final List<int> _langNodes = [];
  final List<String?> _langOuter = [];

  /// O idioma do espaço pendente foi guardado em [_spaceLang] (o idioma
  /// mudou depois de ele nascer).
  bool _spaceLangSet = false;

  /// O último nó em [_langNodes] (−1 = nenhum).
  int _langTop = -1;

  /// Idioma do espaço colapsado pendente.
  String? _spaceLang;

  int _length = 0;
  int _hiddenAt = 0;

  // Trecho corrente (para estender): nó e próximo deslocamento; −1 = não
  // estende.
  int _curNode = -1;
  int _curNext = -1;

  /// O último caractere escrito foi `\n`.
  bool _endsWithNewline = false;

  /// Início de linha ou depois de espaço: espaços colapsáveis somem.
  bool _afterSpace = true;

  /// Espaço colapsado à espera de conteúdo depois dele (−1 = nenhum).
  int _spaceNode = -1;
  int _spaceOffset = 0;

  /// Fronteira de bloco à espera de conteúdo depois dela.
  bool _pendingBreak = false;

  _Space _spaceOf(int style) => _spaces[style] ??= () {
    final v = styled.styles[style][PropertyId.whiteSpace];
    final id = v is CssKeyword ? v.id : CssKeywords.normal;
    if (id == CssKeywords.pre ||
        id == CssKeywords.preWrap ||
        id == CssKeywords.breakSpaces) {
      return _Space.preserve;
    }
    return id == CssKeywords.preLine ? _Space.preLine : _Space.collapse;
  }();

  bool _isInvisible(int style) => _invisible[style] ??= () {
    final v = styled.styles[style][PropertyId.visibility];
    return v is CssKeyword &&
        (v.id == CssKeywords.hidden || v.id == CssKeywords.collapse);
  }();

  bool _isHiddenNote(int n) {
    final h = _hidden;
    while (_hiddenAt < h.length && h[_hiddenAt] < n) {
      _hiddenAt++;
    }
    return _hiddenAt < h.length && h[_hiddenAt] == n;
  }

  /// O `body` XHTML (ou o elemento raiz; ou o nó do documento).
  int _root() {
    final bodies = tree.elementsNamed(Namespaces.xhtml, 'body');
    return bodies.isEmpty ? tree.documentNode : bodies.first;
  }

  /// O idioma declarado por [el]: `xml:lang` vence `lang`, aparado;
  /// `null` sem declaração.
  String? _declaredLang(int el) {
    final v = tree.attributeByIdOr(el, _xmlLangId, _langId);
    return v?.trim();
  }

  /// Muda o idioma corrente para [value], abrindo uma corrida no ponto em
  /// que o texto está (uma corrida vazia é refeita; as redundantes saem em
  /// [finishLanguageRuns]).
  void _setLang(String? value) {
    if (_spaceNode >= 0 && !_spaceLangSet) {
      _spaceLang = _lang;
      _spaceLangSet = true;
    }
    _lang = value;
    if (langStarts.last == _length) {
      langValues.last = value;
    } else if (langValues.last != value) {
      langStarts.add(_length);
      langValues.add(value);
    }
  }

  /// Tira as corridas sem caractere (a última, se começa no fim do texto)
  /// e junta as vizinhas de mesmo idioma; sem texto, nenhuma corrida.
  void finishLanguageRuns() {
    if (_length == 0) {
      langStarts.clear();
      langValues.clear();
      return;
    }
    var w = 0;
    for (var r = 0; r < langStarts.length; r++) {
      if (langStarts[r] >= _length) break;
      if (w > 0 && langValues[w - 1] == langValues[r]) continue;
      langStarts[w] = langStarts[r];
      langValues[w] = langValues[r];
      w++;
    }
    langStarts.length = w;
    langValues.length = w;
  }

  void walk() {
    final styles = styled.elementStyles;
    final root = _root();
    // Idioma herdado pelo `body`: o mais próximo de [root] para cima.
    for (var el = root; el != -1; el = tree.parentOf(el)) {
      if (tree.kindOf(el) != NodeKind.element) continue;
      final declared = _declaredLang(el);
      if (declared != null) {
        _lang = declared;
        break;
      }
    }
    langStarts.add(0);
    langValues.add(_lang);
    final rootEnd = subtreeEnd(tree, root);
    // Fora do `body` (o `head`): texto que não se lê.
    _hideTexts(0, root);
    if (root != tree.documentNode) {
      final s = styles[root];
      if (s >= 0 && _displayOf(styled, s) == CssKeywords.none) {
        _hide(root, rootEnd);
        _hideTexts(rootEnd, tree.nodeCount);
        return;
      }
    }
    _walkFrom(root);
    _hideTexts(rootEnd, tree.nodeCount);
  }

  void _walkFrom(int root) {
    final styles = styled.elementStyles;
    var n = tree.firstChildOf(root);
    while (n != -1 && n != root) {
      var descend = false;
      switch (tree.kindOf(n)) {
        case NodeKind.text:
          final style = styles[tree.parentOf(n)];
          if (style >= 0 && !_isInvisible(style)) {
            _text(n, _spaceOf(style));
          } else {
            _hide(n, n + 1);
          }
        case NodeKind.element:
          final outer = _lang;
          final declared = _declaredLang(n);
          if (declared != null) _setLang(declared);
          descend = _enter(n, styles[n]);
          if (declared != null) {
            if (descend) {
              _langNodes.add(n);
              _langOuter.add(outer);
              _langTop = n;
            } else {
              _setLang(outer);
            }
          }
        case NodeKind.document:
          break;
      }
      if (descend && tree.firstChildOf(n) != -1) {
        n = tree.firstChildOf(n);
        continue;
      }
      if (descend) _leave(n);
      while (n != root && tree.nextSiblingOf(n) == -1) {
        n = tree.parentOf(n);
        if (n != root) _leave(n);
      }
      if (n == root) break;
      n = tree.nextSiblingOf(n);
    }
  }

  /// Entra no elemento [n]; `true` se os filhos entram no texto.
  bool _enter(int n, int style) {
    if (_isHiddenNote(n) ||
        (style >= 0 && _displayOf(styled, style) == CssKeywords.none)) {
      _hide(n, subtreeEnd(tree, n));
      return false;
    }
    final name = tree.localNameOf(n);
    if (tree.namespaceOf(n) != Namespaces.xhtml) {
      if (name == 'svg' || name == 'image') {
        _image(n, style);
      } else {
        _hide(n, subtreeEnd(tree, n));
      }
      return false;
    }
    if (style < 0) return true;
    switch (name) {
      case 'img':
        _image(n, style);
        return false;
      case 'br':
        _lineBreak(n);
        return false;
      case 'rt':
        rubyTexts.add(n);
    }
    if (isBlockLevelDisplay(_displayOf(styled, style))) _boundary();
    return true;
  }

  void _leave(int n) {
    if (_langTop == n) {
      _langNodes.removeLast();
      _langTop = _langNodes.isEmpty ? -1 : _langNodes.last;
      _setLang(_langOuter.removeLast());
    }
    final style = styled.elementStyles[n];
    if (style >= 0 && isBlockLevelDisplay(_displayOf(styled, style))) {
      _boundary();
    }
  }

  void _boundary() {
    _spaceNode = -1;
    _spaceLangSet = false;
    _afterSpace = true;
    _pendingBreak = true;
  }

  void _image(int n, int style) {
    if (style >= 0 && _isInvisible(style)) {
      _hide(n, subtreeEnd(tree, n));
      return;
    }
    _beforeContent(n, -1);
    final alt = _altOf(n);
    if (alt != null) alts[_length] = alt;
    _append(_objectReplacementChar, n, -1);
    _afterSpace = false;
  }

  String? _altOf(int n) {
    final alt =
        tree.attribute(n, Namespaces.none, 'alt') ??
        tree.attribute(n, Namespaces.none, 'aria-label') ??
        _svgTitle(n);
    if (alt == null) return null;
    final t = alt.trim();
    return t.isEmpty ? null : t;
  }

  String? _svgTitle(int n) {
    for (var c = tree.firstChildOf(n); c != -1; c = tree.nextSiblingOf(c)) {
      if (tree.kindOf(c) == NodeKind.element &&
          tree.localNameOf(c) == 'title') {
        return textContentOf(tree, c);
      }
    }
    return null;
  }

  void _lineBreak(int br) {
    _spaceNode = -1;
    _spaceLangSet = false;
    _beforeContent(br, -1);
    _append('\n', br, -1);
    _afterSpace = true;
  }

  /// Antes de conteúdo em ([node], [offset]): a fronteira de bloco e o
  /// espaço pendentes.
  void _beforeContent(int node, int offset) {
    if (_pendingBreak) {
      _pendingBreak = false;
      if (_length > 0 && !_endsWithNewline) {
        _append('\n', node, offset);
        // O `\n` aponta para o que vem depois: não estende.
        _curNode = -1;
      } else if (_length > 0 &&
          (closingBreaks.isEmpty || closingBreaks.last != _length - 1)) {
        // O `\n` de `br`/`pre` no fim do bloco é a fronteira.
        closingBreaks.add(_length - 1);
      }
    }
    if (_spaceNode >= 0) {
      final node = _spaceNode;
      _spaceNode = -1;
      if (_spaceLangSet) {
        // O idioma mudou depois do espaço: ele é do idioma de onde nasceu.
        final current = _lang;
        _spaceLangSet = false;
        _setLang(_spaceLang);
        _append(' ', node, _spaceOffset);
        _setLang(current);
      } else {
        _append(' ', node, _spaceOffset);
      }
    }
  }

  void _append(String s, int node, int offset) {
    if (offset < 0 || node != _curNode || offset != _curNext) {
      starts.add(_length);
      nodes.add(node);
      offsets.add(offset);
    }
    out.write(s);
    _length += s.length;
    _curNode = offset < 0 ? -1 : node;
    _curNext = offset < 0 ? -1 : offset + s.length;
    _endsWithNewline = s.codeUnitAt(s.length - 1) == 0x0A;
  }

  void _text(int n, _Space space) {
    final text = tree.textOf(n);
    final length = text.length;
    var i = 0;
    while (i < length) {
      final c = text.codeUnitAt(i);
      if (c == _softHyphen) {
        i++;
        continue;
      }
      if (space != _Space.preserve && _isCollapsible(c)) {
        if (c == 0x0A && space == _Space.preLine) {
          _spaceNode = -1;
          _spaceLangSet = false;
          _beforeContent(n, i);
          _append('\n', n, i);
          _afterSpace = true;
        } else if (!_afterSpace) {
          _spaceNode = n;
          _spaceOffset = i;
          _afterSpace = true;
        }
        i++;
        continue;
      }
      // Um trecho de conteúdo até o próximo espaço colapsável ou U+00AD.
      var j = i + 1;
      while (j < length) {
        final d = text.codeUnitAt(j);
        if (d == _softHyphen) break;
        if (space != _Space.preserve && _isCollapsible(d)) break;
        j++;
      }
      _beforeContent(n, i);
      _append(text.substring(i, j), n, i);
      _afterSpace = false;
      i = j;
    }
  }
}
