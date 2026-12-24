/// O texto de leitura de uma página para a semântica de acessibilidade
/// (SP6 §8.10): as partes na ordem dos itens de pintura, sem Flutter.
///
/// O rótulo é o texto pintado das linhas que a página mostra, sem o que não
/// se vê: U+00AD (o da hifenização e o do livro, `hyphens: manual`),
/// U+FFFC (recuo, caixas em linha) e a marca de direção que o layout põe no
/// fim de uma linha remontada. A linha partida num hífen suave é
/// remontada pelo layout como um parágrafo à parte com um `-` no lugar do
/// U+00AD ([ParagraphSource.hyphen]): o `-` sai, e a linha seguinte
/// continua a mesma parte sem espaço — a palavra fica inteira. Um hífen de
/// verdade (`bem-vindo`) está no nó e fica.
///
/// Origem (spec SP7 §8.2a): cada [TextPart] diz se o texto vem do documento
/// ([TextPart.fromDocument], pelo `SourceMap` do parágrafo,
/// [PageContent.sources]). O marcador de lista, o texto gerado
/// (`::before`/`::after`, o `alt` de uma imagem ilegível) e a anotação de
/// um ruby (parágrafo sem mapa) saem em partes à parte com `false`, coladas
/// à leitura em que aparecem ([TextPart.continued]): o rótulo
/// ([semanticsText]) não muda.
///
/// Partes: as linhas do mesmo parágrafo de layout vão juntas pela faixa do
/// texto (`LineInfo.start`/`end`, que já inclui os espaços finais). O
/// layout parte um bloco em vários parágrafos medidos (hífen, palavra que
/// não cabe, pedaço longo, faixa de float), todos com o mesmo mapa
/// ([ParagraphSource.map]). Um de outro mapa, ou sem mapa, continua a parte
/// se a anterior parou num espaço ou num hífen inserido e abre outra caso
/// contrário (fim de bloco). Só contam as linhas dentro do recorte
/// ([spanShownOnPage]): um float cortado repete linhas de páginas
/// anteriores acima dele.
///
/// Marcadores de lista (o texto visível, `3.`, `•`): lidos na frente da
/// linha com a mesma linha de base (a primeira do item), abrindo uma
/// leitura; um marcador sem linha na página (item só com imagem) é lido
/// sozinho.
///
/// Trechos com `vertical-align` (`sup`, `sub`): o layout os põe num parágrafo
/// próprio, depois das linhas do dono; aqui são lidos no lugar deles, no
/// U+FFFC do parágrafo dono ([_ShiftedItems]).
///
/// Imagens: com `alt` não vazio, uma [ImagePart] no lugar do item; sem
/// `alt` (ou com `alt=""`, a marca HTML de imagem decorativa) a imagem é
/// omitida — sem texto alternativo não há o que ler, e um rótulo genérico
/// ("imagem") em cada ilustração só atrapalha a leitura corrida.
library;

import 'dart:math' as math;

import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:meta/meta.dart';

/// Uma parte do texto de leitura de uma página.
sealed class SemanticsPart {
  const SemanticsPart();
}

/// Texto de um parágrafo (ou do trecho dele na página), na direção do
/// parágrafo.
final class TextPart extends SemanticsPart {
  /// Cria a parte.
  const TextPart(
    this.text, {
    this.rtl = false,
    this.fromDocument = true,
    this.continued = false,
  });

  /// O texto pintado, sem os caracteres que não se veem (U+00AD, U+FFFC).
  final String text;

  /// O parágrafo é da direita para a esquerda.
  final bool rtl;

  /// O texto vem do documento: `false` no marcador de lista, no texto
  /// gerado (`::before`/`::after`, `alt` de imagem ilegível) e na anotação
  /// de um ruby.
  final bool fromDocument;

  /// A parte continua a anterior na mesma leitura (só a origem muda): o
  /// rótulo as junta sem quebra; os brancos entre elas estão no [text].
  final bool continued;

  @override
  bool operator ==(Object other) =>
      other is TextPart &&
      other.text == text &&
      other.rtl == rtl &&
      other.fromDocument == fromDocument &&
      other.continued == continued;

  @override
  int get hashCode => Object.hash(text, rtl, fromDocument, continued);

  @override
  String toString() =>
      'TextPart("$text"${rtl ? ', rtl' : ''}'
      '${fromDocument ? '' : ', gerado'}${continued ? ', continua' : ''})';
}

/// Uma imagem com texto alternativo.
final class ImagePart extends SemanticsPart {
  /// Cria a parte; [rect] é a caixa da imagem na página e [node], o
  /// elemento dela.
  const ImagePart(this.alt, {required this.node, this.rect});

  /// O `alt` da imagem.
  final String? alt;

  /// O elemento da imagem no documento.
  final int node;

  /// A caixa da imagem, em coordenadas da página.
  final LayoutRect? rect;

  @override
  bool operator ==(Object other) =>
      other is ImagePart &&
      other.alt == alt &&
      other.node == node &&
      other.rect == rect;

  @override
  int get hashCode => Object.hash(alt, node, rect);

  @override
  String toString() => 'ImagePart("$alt", $rect)';
}

/// As partes do texto de leitura de [page], na ordem dos itens.
///
/// Partes só com espaço saem. Um parágrafo ou item com índice fora da
/// página é ignorado (nada lança).
List<SemanticsPart> pageSemanticsParts(PageContent page) =>
    _semanticsParts(page, null);

/// Um trecho contíguo do texto do documento numa página: o primeiro
/// caractere dele em ([node], [offset]) do documento.
typedef _DocRun = ({int node, int offset, String text});

List<SemanticsPart> _semanticsParts(PageContent page, List<_DocRun>? runs) {
  final out = <SemanticsPart>[];
  // Os marcadores de lista visíveis: cada um vai na frente da linha com a
  // mesma linha de base (a primeira do item); o que não acha linha é lido
  // sozinho, no lugar dele.
  final markers = [
    for (final i in page.items)
      if (i is ListMarkerItem &&
          i.text.trim().isNotEmpty &&
          _markerShown(page, i))
        i,
  ];
  final matched = <ListMarkerItem>{};
  if (markers.isNotEmpty) {
    for (final item in page.items) {
      if (item is! TextLinesItem) continue;
      _forShownLines(page, item, (m, l, line) {
        final marker = _markerAt(markers, item.dy + line.baseline);
        if (marker != null) matched.add(marker);
      });
    }
  }
  final used = <ListMarkerItem>{};
  final shifted = _ShiftedItems(page);
  _Pending? pending;

  void flush() {
    final p = pending;
    pending = null;
    if (p == null) return;
    p.emit(out);
    if (runs != null) runs.addAll(p.docRuns);
  }

  for (final i in _inReadingOrder(page)) {
    final item = page.items[i];
    switch (item) {
      case TextLinesItem():
        // Já lido no lugar dele, dentro do parágrafo dono.
        if (shifted.used.contains(i)) continue;
        final paragraph = item.paragraph;
        if (paragraph < 0 || paragraph >= page.paragraphs.length) continue;
        final m = page.paragraphs[paragraph];
        final text = m.spec.text;
        final rtl = m.spec.direction == TextDirectionSpec.rtl;
        final source = page.sourceOf(paragraph);
        final owner = shifted.cursorOf(i, item, m);
        final last = item.firstLine + item.lineCount;
        for (var l = item.firstLine; l < last; l++) {
          if (l < 0 || l >= m.lineCount) continue;
          final line = m.lineAt(l);
          if (!_lineShown(page, item, line)) continue;
          final p = pending;
          final marker = markers.isEmpty
              ? null
              : _markerAt(markers, item.dy + line.baseline, skip: used);
          final continues =
              marker == null &&
              p != null &&
              (p.paragraph == paragraph && p.nextLine == l ||
                  source != null && identical(p.map, source.map) ||
                  p.paragraph != paragraph && p.open && p.rtl == rtl);
          if (!continues) {
            flush();
            pending = _Pending(rtl: rtl, collect: runs != null);
            if (marker != null) {
              used.add(marker);
              pending!.write('${marker.text.trim()} ', fromDocument: false);
            }
          }
          pending!
            ..paragraph = paragraph
            ..nextLine = l + 1
            ..resumeAt(line.start, source);
          if (owner == null) {
            pending!.append(text, line.start, line.end, source);
          } else {
            shifted.appendLine(pending!, owner, line);
          }
        }
      case ImageItem(:final alt, :final rect, :final node):
        if (alt == null || alt.trim().isEmpty) continue;
        if (!_rectShown(page, rect)) continue;
        flush();
        out.add(ImagePart(alt.trim(), node: node, rect: rect));
      case ListMarkerItem():
        if (!markers.contains(item) || matched.contains(item)) continue;
        flush();
        out.add(TextPart(item.text.trim(), fromDocument: false));
      case BoxDecorationItem() || TableRegionItem():
        break;
    }
  }
  flush();
  return out;
}

/// Os itens de [page] com os de cada parágrafo de layout juntos, no lugar do
/// primeiro: um parágrafo é uma leitura só, e o que está nas caixas das
/// linhas dele (ruby, `sup`, imagem, `inline-block`) vem depois, como quando
/// nenhuma linha é remontada. Sem parágrafo interrompido, os próprios itens.
List<int> _inReadingOrder(PageContent page) {
  final items = page.items;
  SourceMap? mapOf(PaintItem item) =>
      item is TextLinesItem ? page.sourceOf(item.paragraph)?.map : null;
  final last = Map<SourceMap, int>.identity();
  var interrupted = false;
  for (var i = 0; i < items.length; i++) {
    final map = mapOf(items[i]);
    if (map == null) continue;
    final before = last[map];
    if (before != null && before != i - 1) interrupted = true;
    last[map] = i;
  }
  if (!interrupted) return [for (var i = 0; i < items.length; i++) i];
  final out = <int>[];
  final done = Set<SourceMap>.identity();
  for (var i = 0; i < items.length; i++) {
    final map = mapOf(items[i]);
    if (map == null) {
      out.add(i);
    } else if (done.add(map)) {
      for (var j = i; j <= last[map]!; j++) {
        if (identical(mapOf(items[j]), map)) out.add(j);
      }
    }
  }
  return out;
}

/// Chama [visit] para cada linha de [item] dentro do recorte de [page].
void _forShownLines(
  PageContent page,
  TextLinesItem item,
  void Function(MeasuredParagraph m, int index, LineInfo line) visit,
) {
  if (item.paragraph < 0 || item.paragraph >= page.paragraphs.length) return;
  final m = page.paragraphs[item.paragraph];
  final last = item.firstLine + item.lineCount;
  for (var l = item.firstLine; l < last; l++) {
    if (l < 0 || l >= m.lineCount) continue;
    final line = m.lineAt(l);
    if (_lineShown(page, item, line)) visit(m, l, line);
  }
}

/// O marcador de [markers] (fora de [skip]) com a linha de base em
/// [baseline] (até meio px), ou `null`.
ListMarkerItem? _markerAt(
  List<ListMarkerItem> markers,
  double baseline, {
  Set<ListMarkerItem> skip = const {},
}) {
  for (final m in markers) {
    if (skip.contains(m)) continue;
    if ((m.baseline - baseline).abs() <= 0.5) return m;
  }
  return null;
}

/// O marcador [m] aparece no recorte de [page] (a caixa da linha dele:
/// uma altura de fonte acima da linha de base).
bool _markerShown(PageContent page, ListMarkerItem m) {
  final size = m.textStyle.fontSize;
  final h = size.isFinite && size > 0 ? size : 1.0;
  return _rectShown(page, LayoutRect(m.x, m.baseline - h, 1, h));
}

/// A direção dominante das partes de texto: `true` se o texto da direita
/// para a esquerda é maior que o outro (em unidades UTF-16).
bool dominantRtl(List<SemanticsPart> parts) {
  var rtl = 0;
  var ltr = 0;
  for (final p in parts) {
    if (p is! TextPart) continue;
    if (p.rtl) {
      rtl += p.text.length;
    } else {
      ltr += p.text.length;
    }
  }
  return rtl > ltr;
}

/// O texto de leitura das partes de texto, uma leitura (parágrafo) por
/// linha: as partes que continuam a anterior ([TextPart.continued]) vão
/// coladas a ela.
String semanticsText(List<SemanticsPart> parts) {
  final out = StringBuffer();
  var first = true;
  for (final p in parts) {
    if (p is! TextPart) continue;
    if (!first && !p.continued) out.write('\n');
    out.write(p.text);
    first = false;
  }
  return out.toString();
}

/// A [line] do item [item] aparece no recorte de [page] (o critério de
/// [spanShownOnPage]).
bool _lineShown(PageContent page, TextLinesItem item, LineInfo line) =>
    _rectShown(
      page,
      LayoutRect(
        item.dx + line.left,
        item.dy + line.top,
        line.width,
        line.height,
      ),
    );

bool _rectShown(PageContent page, LayoutRect rect) =>
    spanShownOnPage(PositionSpan(rect, -1, 0, 0), page);

/// Os trechos com `vertical-align` (`sup`, `sub`) de [page], lidos no
/// U+FFFC do parágrafo dono em vez de no fim dele, onde o layout os põe.
final class _ShiftedItems {
  _ShiftedItems(this.page);

  final PageContent page;

  /// Índices, em `page.items`, dos trechos já lidos no lugar.
  final Set<int> used = {};

  /// O cursor do parágrafo [m] do item [index], ou `null` se ele não tem
  /// trecho com `vertical-align` (o caso comum: nada a procurar).
  _OwnerCursor? cursorOf(int index, TextLinesItem item, MeasuredParagraph m) {
    for (final p in m.spec.placeholders) {
      if (p.kind == PlaceholderKind.verticalAlign) {
        return _OwnerCursor(index, item, m, page.sourceOf(item.paragraph));
      }
    }
    return null;
  }

  /// Acrescenta a [out] a linha [line] do parágrafo de [owner], com cada
  /// trecho deslocado no lugar dele. Trechos aninhados (`sup` dentro de
  /// `sup`) vão numa pilha, sem recursão.
  void appendLine(_Pending out, _OwnerCursor owner, LineInfo line) {
    owner
      ..at = line.start
      ..end = line.end;
    final stack = [owner];
    var inShifted = false;
    var empty = true;
    while (stack.isNotEmpty) {
      final c = stack.last;
      final from = c.at;
      final inner = _next(c);
      final to = inner == null ? c.end : c.at;
      if (to > from || (empty && inner == null && stack.length == 1)) {
        out.append(c.m.spec.text, from, to, c.source);
        inShifted = stack.length > 1;
        empty = false;
      }
      // O texto do trecho é de outro nó: na conservação, um trecho à parte.
      if (out.collect) out._docBreak();
      if (inner == null) {
        stack.removeLast();
      } else {
        c.at++;
        stack.add(inner);
      }
    }
    // A linha acaba num trecho deslocado: o último caractere dele não diz se
    // o bloco acabou. A leitura só continua no mesmo parágrafo de layout.
    if (inShifted) out.open = false;
    out
      ..map = owner.source?.map
      .._end = owner.source == null
          ? -1
          : math.min(line.end, owner.source!.textEnd ?? line.end) -
                owner.source!.delta;
  }

  /// Leva [c] até o próximo U+FFFC de um trecho deslocado que está na
  /// página, marca o item dele como lido e devolve o cursor dele; `null`
  /// (com [c] parado onde estava) se não há mais nenhum.
  _OwnerCursor? _next(_OwnerCursor c) {
    final text = c.m.spec.text;
    final specs = c.m.spec.placeholders;
    final end = c.end < text.length ? c.end : text.length;
    for (var k = c.at; k < end; k++) {
      if (text.codeUnitAt(k) != _objectReplacement) continue;
      final ordinal = c.ordinalAt(k);
      if (ordinal >= specs.length) return null;
      if (specs[ordinal].kind != PlaceholderKind.verticalAlign) continue;
      final inner = _take(c, k, ordinal);
      if (inner == null) continue;
      c.at = k;
      return inner;
    }
    return null;
  }

  /// O item do trecho deslocado do U+FFFC em [k] (o placeholder [ordinal])
  /// de [c]: o próximo ainda não lido, com o topo no da caixa reservada (até
  /// meio px) e o texto dentro do elemento do U+FFFC. Só o topo não basta: um
  /// float ou outra coluna pode ter um `sup` na mesma altura. O `x` não
  /// conta: numa linha justificada a pintura o muda.
  _OwnerCursor? _take(_OwnerCursor c, int k, int ordinal) {
    final source = c.source;
    if (source == null) return null;
    final boxes = c.m.placeholderBoxes;
    if (ordinal >= boxes.length) return null;
    final top = c.item.dy + boxes[ordinal].top;
    final element = source.map.nodeAt(k - source.delta);
    final elementEnd = source.map.sourceEndAt(k - source.delta).node;
    for (var i = c.nextItem; i < page.items.length; i++) {
      final item = page.items[i];
      if (item is! TextLinesItem || used.contains(i)) continue;
      // Defesa: o primeiro item dentro do elemento já é o trecho em todo caso
      // conhecido. Se ele faltasse na página, o topo impede ler no lugar dele
      // outro texto do elemento (um bloco dentro do `sup`).
      if ((item.dy - top).abs() > 0.5) continue;
      final paragraph = item.paragraph;
      if (paragraph < 0 || paragraph >= page.paragraphs.length) continue;
      final inner = page.sourceOf(paragraph);
      if (inner == null) continue;
      final node = inner.map.nodeAt(0);
      if (node < element || node >= elementEnd) continue;
      used.add(i);
      // Os trechos de um parágrafo vêm na ordem do texto dele.
      c.nextItem = i + 1;
      final m = page.paragraphs[paragraph];
      final out = _OwnerCursor(i, item, m, inner);
      _forShownLines(page, item, (_, _, line) {
        if (out.end == 0) out.at = line.start;
        out.end = line.end;
      });
      return out;
    }
    return null;
  }
}

/// Onde a leitura de um parágrafo com trechos deslocados está.
final class _OwnerCursor {
  _OwnerCursor(int index, this.item, this.m, this.source)
    : nextItem = index + 1;

  final TextLinesItem item;
  final MeasuredParagraph m;
  final ParagraphSource? source;

  /// A faixa do texto por ler.
  int at = 0;
  int end = 0;

  /// O primeiro item da página que ainda pode ser um trecho deste
  /// parágrafo.
  int nextItem;

  int _counted = 0;
  int _ordinal = 0;

  /// O índice do placeholder do U+FFFC em [k] ([k] não volta atrás).
  int ordinalAt(int k) {
    final text = m.spec.text;
    for (; _counted < k; _counted++) {
      if (text.codeUnitAt(_counted) == _objectReplacement) _ordinal++;
    }
    return _ordinal;
  }
}

/// Uma leitura em montagem: trechos seguidos de mesma origem, que viram
/// [TextPart]s.
final class _Pending {
  _Pending({required this.rtl, this.collect = false});

  /// Coleta os [docRuns] (só a conservação do texto: a semântica de
  /// produção não paga por isso).
  final bool collect;

  final bool rtl;
  final List<(bool, StringBuffer)> _runs = [];

  /// O parágrafo medido da última linha e a linha seguinte a ela.
  int paragraph = -1;
  int nextLine = 0;

  /// O mapa do parágrafo de layout da última linha: as linhas dele são uma
  /// leitura só, seja qual for o parágrafo medido em que estão.
  SourceMap? map;

  /// Onde a última linha parou, no texto do parágrafo de layout (−1 sem mapa).
  int _end = -1;

  /// A última linha parou num espaço ou num hífen inserido: um parágrafo
  /// medido novo continua esta leitura.
  bool open = false;

  /// Os trechos contíguos do texto do documento (para a conservação).
  final List<_DocRun> docRuns = [];
  int _runNode = -1;
  int _runOffset = 0;
  StringBuffer? _run;

  void _docUnit(int u, int node, int offset) {
    var r = _run;
    if (r == null) {
      r = _run = StringBuffer();
      _runNode = node;
      _runOffset = offset;
    }
    r.writeCharCode(u);
  }

  void _docBreak() {
    final r = _run;
    if (r == null) return;
    _run = null;
    docRuns.add((node: _runNode, offset: _runOffset, text: r.toString()));
  }

  /// Acrescenta [text] com a origem [fromDocument].
  void write(String text, {required bool fromDocument}) {
    for (var k = 0; k < text.length; k++) {
      _unit(text.codeUnitAt(k), fromDocument);
    }
  }

  void _unit(int u, bool fromDocument) {
    if (_runs.isEmpty || _runs.last.$1 != fromDocument) {
      _runs.add((fromDocument, StringBuffer()));
    }
    _runs.last.$2.writeCharCode(u);
  }

  /// Antes de uma linha que começa em [start]: devolve o espaço do fim da anterior.
  void resumeAt(int start, ParagraphSource? source) {
    if (source != null && identical(source.map, map) && !open) {
      final at = start - source.delta;
      if (at > _end && _end >= 0 && _end < source.map.length) {
        final fromDocument = source.map.fromDocument(_end);
        _unit(0x20, fromDocument);
        if (collect && fromDocument) {
          _docUnit(
            0x20,
            source.map.nodeAt(_end),
            source.map.nodeOffsetAt(_end),
          );
        }
      }
    }
  }

  /// Acrescenta `text[start, end)` sem o que não se vê (U+00AD, U+FFFC) e
  /// sem o `-` de uma linha hifenizada ([ParagraphSource.hyphen]), cada
  /// caractere com a origem dada por [source] (sem mapa: fora do
  /// documento).
  ///
  /// Uma linha remontada perde os espaços do fim: se [source] continua o
  /// parágrafo depois deles, volta um.
  void append(String text, int start, int end, ParagraphSource? source) {
    final a = start.clamp(0, text.length);
    final b = end.clamp(a, text.length);
    map = source?.map;
    var hyphen = false;
    var space = false;
    // As marcas de direção no fim do texto medido (a da linha remontada)
    // não se veem nem são do livro; o `-` inserido vem logo antes delas.
    final last = insertedHyphenIndex(text);
    final inserted = source != null && source.hyphen ? last : -1;
    for (var k = a; k < b; k++) {
      if (k > last) break;
      final u = text.codeUnitAt(k);
      if (u == _softHyphen) {
        hyphen = true;
        continue;
      }
      if (u == _objectReplacement) {
        // Uma caixa (ruby, `inline-block`): o texto dela vem em outro
        // parágrafo.
        if (collect) _docBreak();
        hyphen = false;
        continue;
      }
      if (k == inserted) {
        // O `-` no lugar do U+00AD: a palavra continua.
        hyphen = true;
        continue;
      }
      final fromDocument =
          source != null && source.map.fromDocument(k - source.delta);
      // O espaço lateral de um elemento em linha não é texto.
      if (!fromDocument && (u == kInlineSpace || u == kInlineSpaceStart)) {
        continue;
      }
      _unit(u, fromDocument);
      if (collect) {
        if (fromDocument) {
          final o = k - source.delta;
          _docUnit(u, source.map.nodeAt(o), source.map.nodeOffsetAt(o));
        } else {
          _docBreak();
        }
      }
      hyphen = false;
      space = _isSpace(u);
    }
    open = hyphen || space;
    _end = source == null
        ? -1
        : (source.textEnd != null && b > source.textEnd!
                  ? source.textEnd!
                  : b) -
              source.delta;
  }

  /// As partes da leitura em [out]: sem os brancos das bordas da leitura
  /// inteira e sem trechos vazios.
  void emit(List<SemanticsPart> out) {
    if (collect) _docBreak();
    final runs = [for (final (doc, b) in _runs) (doc, b.toString())];
    var lo = 0;
    var hi = runs.length;
    while (lo < hi) {
      final t = runs[lo].$2.trimLeft();
      if (t.isNotEmpty) {
        runs[lo] = (runs[lo].$1, t);
        break;
      }
      lo++;
    }
    while (hi > lo) {
      final t = runs[hi - 1].$2.trimRight();
      if (t.isNotEmpty) {
        runs[hi - 1] = (runs[hi - 1].$1, t);
        break;
      }
      hi--;
    }
    var first = true;
    for (var i = lo; i < hi; i++) {
      final (doc, t) = runs[i];
      if (t.isEmpty) continue;
      out.add(TextPart(t, rtl: rtl, fromDocument: doc, continued: !first));
      first = false;
    }
  }
}

const int _softHyphen = 0xAD;
const int _objectReplacement = 0xFFFC;

bool _isSpace(int u) =>
    u == 0x20 || u == 0x09 || u == 0x0A || u == 0x0D || u == 0xA0;

/// Separador provisório entre trechos no texto das páginas: casa com um
/// espaço do [ReadingText] ou com nenhum (a linha que termina num hífen
/// suave junta a palavra; o branco da borda de uma leitura sai do trecho).
const String _boundary = '\u0001';

final RegExp _blankRun = RegExp('[\\s\u0001]+');

/// Conservação do texto (spec SP7 §10): o texto do documento que as
/// [pages] mostram, em ordem, é o do [text] do capítulo.
///
/// Lado das páginas: só o texto com origem no documento (o de
/// [TextPart.fromDocument] em [pageSemanticsParts]: sem marcador de lista,
/// conteúdo gerado nem a anotação de ruby, que não tem mapa). Lado do [text]: sem U+FFFC e sem
/// as faixas [TextRole.rubyAnnotation]. As notas ocultas ficam fora dos
/// dois lados por construção. Nos dois: U+FFFC fora, toda sequência de
/// brancos num espaço, aparas nas bordas e `toUpperCase()` (assim
/// `text-transform` e `ß` ≡ `SS` batem).
///
/// Em cada página os trechos entram em ordem do documento (pela posição do
/// primeiro caractere, via `SourceMap`): o texto de um ruby, de um `sup` ou
/// de um float vem em parágrafo próprio, fora da ordem em que a página os
/// lê. Entre páginas a ordem é a das páginas e tem de ser crescente: texto
/// fora do lugar (página trocada ou deslocada) falha. A fronteira entre trechos casa com um espaço ou com
/// nenhum: o hífen suave de uma linha termina a página sem deixar o
/// espaço para a palavra que continua na seguinte.
///
/// `ok` se os dois lados são iguais; senão `at` é o primeiro índice
/// divergente do texto esperado normalizado e `expected`/`actual` mostram
/// 40 caracteres de cada lado dele (`¦` marca uma fronteira de leitura no
/// lado das páginas). [tree] é o do capítulo (reservado).
@internal
({bool ok, int at, String expected, String actual}) textConserved(
  List<PageContent> pages,
  ReadingText text,
  DocumentTree tree,
) {
  final expected = _normalize(_readingSide(text), ' ');
  final side = _pagesSide(pages);
  final actual = _normalize(side.text, _boundary);
  var i = 0;
  var j = 0;
  final order = side.order;
  if (order != null) {
    return (
      ok: false,
      at: 0,
      expected: 'páginas em ordem crescente do documento',
      actual: order,
    );
  }
  while (i < expected.length || j < actual.length) {
    if (j < actual.length && actual[j] == _boundary) {
      if (i < expected.length && expected[i] == ' ') i++;
      j++;
      continue;
    }
    if (i < expected.length &&
        j < actual.length &&
        expected.codeUnitAt(i) == actual.codeUnitAt(j)) {
      i++;
      j++;
      continue;
    }
    return (
      ok: false,
      at: i,
      expected: _window(expected, i),
      actual: _window(actual, j).replaceAll(_boundary, '¦'),
    );
  }
  return (ok: true, at: -1, expected: '', actual: '');
}

String _window(String s, int at) =>
    s.substring((at - 40).clamp(0, s.length), (at + 40).clamp(0, s.length));

/// O [text] sem as anotações de ruby.
String _readingSide(ReadingText text) {
  final out = StringBuffer();
  var from = 0;
  for (final r in text.roles) {
    if (r.role != TextRole.rubyAnnotation) continue;
    if (r.start > from) out.write(text.text.substring(from, r.start));
    if (r.end > from) from = r.end;
  }
  if (from < text.text.length) out.write(text.text.substring(from));
  return out.toString();
}

/// O texto do documento das [pages]: os trechos contíguos (um por leitura,
/// partidos por caixa em linha) de cada página, ordenados **dentro** da
/// página pela posição do primeiro caractere — a base de um ruby, um `sup`
/// ou um float vêm em outro parágrafo, depois ou antes do que os cerca.
/// [_boundary] entre os trechos.
///
/// Entre páginas a ordem não se reordena: o primeiro trecho de cada página
/// não pode voltar atrás do maior da anterior; se voltar, `order` diz qual
/// página (índice) e onde.
({String text, String? order}) _pagesSide(List<PageContent> pages) {
  final out = StringBuffer();
  String? order;
  var lastNode = -1;
  var lastOffset = 0;
  for (var p = 0; p < pages.length; p++) {
    final runs = <_DocRun>[];
    _semanticsParts(pages[p], runs);
    final sorted = [for (var i = 0; i < runs.length; i++) i]
      ..sort((a, b) {
        final x = runs[a];
        final y = runs[b];
        if (x.node != y.node) return x.node - y.node;
        return x.offset != y.offset ? x.offset - y.offset : a - b;
      });
    if (sorted.isEmpty) continue;
    final first = runs[sorted.first];
    if (order == null &&
        (first.node < lastNode ||
            (first.node == lastNode && first.offset < lastOffset))) {
      order =
          'página $p volta a (${first.node}, ${first.offset}) depois de '
          '($lastNode, $lastOffset)';
    }
    final last = runs[sorted.last];
    if (last.node > lastNode ||
        (last.node == lastNode && last.offset > lastOffset)) {
      lastNode = last.node;
      lastOffset = last.offset;
    }
    for (final i in sorted) {
      out
        ..write(_boundary)
        ..write(runs[i].text);
    }
  }
  return (text: out.toString(), order: order);
}

/// Sem U+FFFC, brancos (e [_boundary]) colapsados em [gap] (o espaço, ou o
/// separador se a corrida só tem separador), sem as bordas, em maiúsculas.
String _normalize(String s, String gap) {
  final clean = s.replaceAll('\uFFFC', '');
  final collapsed = clean.replaceAllMapped(_blankRun, (m) {
    final run = m[0]!;
    return run.replaceAll(_boundary, '').isNotEmpty ? ' ' : gap;
  });
  var a = 0;
  var b = collapsed.length;
  bool edge(int k) => collapsed[k] == ' ' || collapsed[k] == _boundary;
  while (a < b && edge(a)) {
    a++;
  }
  while (b > a && edge(b - 1)) {
    b--;
  }
  // O `toUpperCase` do Dart não expande `ß`; o layout expande (`SS`).
  return collapsed.substring(a, b).toUpperCase().replaceAll('ß', 'SS');
}
