/// O texto de leitura de uma página para a semântica de acessibilidade
/// (SP6 §8.10): as partes na ordem dos itens de pintura, sem Flutter.
///
/// O texto vem das linhas que a página mostra: o de um parágrafo medido não
/// é o do nó (a hifenização insere U+00AD; o recuo e as caixas em linha são
/// U+FFFC), então esses caracteres saem pelo mesmo critério da geometria da
/// página ([isInsertedText], A12(b)). A linha partida num hífen suave é
/// remontada pelo layout como um parágrafo à parte com um `-` a mais no
/// fim, fora do texto do nó: o fim coberto pelos trechos do parágrafo
/// ([textOffsetForNodeOffset] sobre as [PositionSpan], A12(b)) corta esse
/// `-`, e a linha seguinte continua a mesma parte sem espaço — a palavra
/// fica inteira. Um hífen de verdade (`bem-vindo`) está no nó e fica.
///
/// Partes: as linhas seguidas do mesmo parágrafo medido vão juntas pela
/// faixa do texto (`LineInfo.start`/`end`, que já inclui os espaços
/// finais); um parágrafo medido novo continua a parte se a anterior parou
/// num espaço ou num hífen inserido (o layout parte um bloco em vários
/// parágrafos medidos: hífen, pedaço longo, faixa de float) e abre outra
/// caso contrário (fim de bloco). Só contam as linhas dentro do recorte
/// ([spanShownOnPage]): um float cortado repete linhas de páginas
/// anteriores acima dele.
///
/// Marcadores de lista (o texto visível, `3.`, `•`): lidos na frente da
/// linha com a mesma linha de base (a primeira do item), abrindo uma parte;
/// um marcador sem linha na página (item só com imagem) é lido sozinho.
///
/// Imagens: com `alt` não vazio, uma [ImagePart] no lugar do item; sem
/// `alt` (ou com `alt=""`, a marca HTML de imagem decorativa) a imagem é
/// omitida — sem texto alternativo não há o que ler, e um rótulo genérico
/// ("imagem") em cada ilustração só atrapalha a leitura corrida.
library;

import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

/// Uma parte do texto de leitura de uma página.
sealed class SemanticsPart {
  const SemanticsPart();
}

/// Texto de um parágrafo (ou do trecho dele na página), na direção do
/// parágrafo.
final class TextPart extends SemanticsPart {
  /// Cria a parte.
  const TextPart(this.text, {this.rtl = false});

  /// O texto, sem os caracteres inseridos pelo layout.
  final String text;

  /// O parágrafo é da direita para a esquerda.
  final bool rtl;

  @override
  bool operator ==(Object other) =>
      other is TextPart && other.text == text && other.rtl == rtl;

  @override
  int get hashCode => Object.hash(text, rtl);

  @override
  String toString() => 'TextPart("$text"${rtl ? ', rtl' : ''})';
}

/// Uma imagem com texto alternativo.
final class ImagePart extends SemanticsPart {
  /// Cria a parte; [rect] é a caixa da imagem na página.
  const ImagePart(this.alt, {this.rect});

  /// O `alt` da imagem.
  final String? alt;

  /// A caixa da imagem, em coordenadas da página.
  final LayoutRect? rect;

  @override
  bool operator ==(Object other) =>
      other is ImagePart && other.alt == alt && other.rect == rect;

  @override
  int get hashCode => Object.hash(alt, rect);

  @override
  String toString() => 'ImagePart("$alt", $rect)';
}

/// As partes do texto de leitura de [page], na ordem dos itens.
///
/// Partes só com espaço saem. Um parágrafo ou item com índice fora da
/// página é ignorado (nada lança).
List<SemanticsPart> pageSemanticsParts(PageContent page) {
  final out = <SemanticsPart>[];
  final covered = <int, int>{};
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
  _Pending? pending;

  void flush() {
    final p = pending;
    pending = null;
    if (p == null) return;
    final text = p.buffer.toString().trim();
    if (text.isNotEmpty) out.add(TextPart(text, rtl: p.rtl));
  }

  for (final item in page.items) {
    switch (item) {
      case TextLinesItem():
        final paragraph = item.paragraph;
        if (paragraph < 0 || paragraph >= page.paragraphs.length) continue;
        final m = page.paragraphs[paragraph];
        final text = m.spec.text;
        final rtl = m.spec.direction == TextDirectionSpec.rtl;
        final limit = covered[paragraph] ??= _coveredEnd(page, paragraph);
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
              (p.paragraph == paragraph
                  ? p.nextLine == l
                  : p.open && p.rtl == rtl);
          if (!continues) {
            flush();
            pending = _Pending(rtl: rtl);
            if (marker != null) {
              used.add(marker);
              pending!.buffer
                ..write(marker.text.trim())
                ..write(' ');
            }
          }
          pending!
            ..paragraph = paragraph
            ..nextLine = l + 1
            ..append(text, line.start, line.end, limit);
        }
      case ImageItem(:final alt, :final rect):
        if (alt == null || alt.trim().isEmpty) continue;
        if (!_rectShown(page, rect)) continue;
        flush();
        out.add(ImagePart(alt.trim(), rect: rect));
      case ListMarkerItem():
        if (!markers.contains(item) || matched.contains(item)) continue;
        flush();
        out.add(TextPart(item.text.trim()));
      case BoxDecorationItem():
        break;
    }
  }
  flush();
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

/// Onde termina, no texto do parágrafo [paragraph] de [page], o que vem do
/// nó: o maior fim dos trechos dele, quando o que passa disso é só o `-`
/// acrescentado à linha remontada; senão (sem trechos, ou um resto que não
/// é o `-`, como um texto gerado por `::after`), o texto todo.
int _coveredEnd(PageContent page, int paragraph) {
  final text = page.paragraphs[paragraph].spec.text;
  var end = -1;
  for (final s in page.positions) {
    if (s.paragraph != paragraph) continue;
    if (s.textStart < 0 || s.textStart > text.length) continue;
    final e = textOffsetForNodeOffset(text, s.textStart, s.start, s.end);
    if (e > end) end = e;
  }
  if (end < 0 || end >= text.length) return text.length;
  return text.substring(end) == '-' ? end : text.length;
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

/// O texto de leitura das partes de texto, um parágrafo por linha.
String semanticsText(List<SemanticsPart> parts) => [
  for (final p in parts)
    if (p is TextPart) p.text,
].join('\n');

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

/// Uma [TextPart] em montagem.
final class _Pending {
  _Pending({required this.rtl});

  final bool rtl;
  final StringBuffer buffer = StringBuffer();

  /// O parágrafo medido da última linha e a linha seguinte a ela.
  int paragraph = -1;
  int nextLine = 0;

  /// A última linha parou num espaço ou num hífen inserido: um parágrafo
  /// medido novo continua esta parte.
  bool open = false;

  /// Acrescenta `text[start, end)` sem os caracteres inseridos e sem o que
  /// passa de [limit] (o fim do que vem do nó).
  void append(String text, int start, int end, int limit) {
    final a = start.clamp(0, text.length);
    final b = end.clamp(a, text.length);
    final c = b.clamp(a, limit.clamp(a, text.length));
    var hyphen = c < b;
    var space = false;
    for (var k = a; k < c; k++) {
      final u = text.codeUnitAt(k);
      if (isInsertedText(u)) {
        hyphen = u == _softHyphen;
        continue;
      }
      buffer.writeCharCode(u);
      hyphen = false;
      space = _isSpace(u);
    }
    // O que passou de [limit] é o `-` acrescentado: a palavra continua.
    if (c < b) hyphen = true;
    open = hyphen || space;
  }
}

const int _softHyphen = 0xAD;

bool _isSpace(int u) =>
    u == 0x20 || u == 0x09 || u == 0x0A || u == 0x0D || u == 0xA0;
