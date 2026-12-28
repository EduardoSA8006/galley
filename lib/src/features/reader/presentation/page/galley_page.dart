/// A página na tela (SP6 §8.3, §8.11): [RenderGalleyPage] grava a página
/// num `ui.Picture` uma vez ([PagePictureCache], por página e geração de
/// cor) e depois só o repete; as camadas do SP7 ([PageOverlay]) pintam por
/// baixo e por cima dele, nas coordenadas da página.
///
/// Divisão do trabalho (N3): o [PageSnapshot] só existe com os parágrafos
/// de pintura **prontos** (montados pelo agendador, Task 17); gravar o
/// `Picture` não mede nem monta nada. A troca de tema mantém o `Picture`
/// antigo na tela até o dono ter o snapshot novo pronto.
///
/// Semântica (§8.10, Task 21): cada página é um nó com o texto de leitura
/// ([pageSemanticsParts]) como `attributedLabel`, no idioma do livro, e as
/// imagens com `alt` como filhos; calculada do snapshot retido (nunca de
/// parágrafos já liberados) e guardada por conteúdo.
///
/// Falhas (A19): `reader.paintFailed` tem duas origens e uma só
/// deduplicação por (página, geração de cor), guardada no cache: o
/// [PagePictureCache] reporta as falhas de gravação; o [RenderGalleyPage],
/// as das camadas. Nenhuma exceção escapa do `paint` (sem tela vermelha):
/// o que falha vira fundo.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/data/image_cache.dart';
import 'package:galley/src/features/reading/domain/page_semantics.dart';
import 'package:galley/src/features/reading/presentation/marks_painter.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:meta/meta.dart' show experimental, internal;

/// Identidade interna de uma página: item do spine, página local dentro do
/// capítulo e geração da configuração de layout.
@immutable
final class PageKey {
  /// Cria a chave.
  const PageKey(this.spine, this.local, this.generation);

  /// Índice do capítulo no spine.
  final int spine;

  /// Página dentro do capítulo.
  final int local;

  /// Geração da configuração (muda quando a página é reposta).
  final int generation;

  @override
  bool operator ==(Object other) =>
      other is PageKey &&
      other.spine == spine &&
      other.local == local &&
      other.generation == generation;

  @override
  int get hashCode => Object.hash(spine, local, generation);

  @override
  String toString() => 'PageKey($spine, $local, $generation)';
}

/// Uma página pronta para gravar: o conteúdo, a paleta da geração de cor e
/// os parágrafos de pintura **já montados** (o dono deles é quem criou o
/// snapshot, Task 17; nem o cache nem a página os liberam).
final class PageSnapshot {
  /// Cria o snapshot.
  const PageSnapshot({
    required this.key,
    required this.colorGeneration,
    required this.content,
    required this.colors,
    required this.paragraphs,
    required this.pageSize,
    this.paintContext,
  });

  /// Identidade da página.
  final PageKey key;

  /// Geração das cores (tema): muda quando só a cor muda.
  final int colorGeneration;

  /// A página posta.
  final PageContent content;

  /// Paleta do capítulo na época de [content].
  final ChapterColors colors;

  /// Parágrafos de pintura prontos de [content] com [colors].
  final PagePaintParagraphs paragraphs;

  /// Tamanho da página.
  final ui.Size pageSize;

  /// As cores do tema da geração [colorGeneration] (fundo e texto de
  /// reserva). Com ele, a gravação usa estas cores, não as do contexto de
  /// quem pinta: o tema nunca se mistura com a paleta de outra geração
  /// (Fix round 2 da Task 17). `null` → as do contexto de quem pinta.
  final PagePaintContext? paintContext;
}

/// Teto inicial de `Picture` guardados (a medir, Task 25).
const int kMaxCachedPictures = 8;

/// Maior quantidade de (página, geração) já reportadas guardada.
const int _maxReported = 4096;

/// Entrada do cache: a página por (chave, geração de cor).
@immutable
final class _EntryKey {
  const _EntryKey(this.page, this.colorGeneration);
  final PageKey page;
  final int colorGeneration;

  @override
  bool operator ==(Object other) =>
      other is _EntryKey &&
      other.page == page &&
      other.colorGeneration == colorGeneration;

  @override
  int get hashCode => Object.hash(page, colorGeneration);
}

final class _Entry {
  _Entry(this.picture, this.imagePaths, this.images, this.notice);
  final ui.Picture picture;
  final Set<String> imagePaths;

  /// As imagens que o [picture] desenhou, com os bytes (`w × h × 4`) de
  /// quando foram desenhadas: o `Picture` as retém mesmo depois de o cache
  /// de imagens despejá-las (Task 25).
  final Map<ui.Image, int> images;

  /// Os textos do bloco de aviso gravados ([_noticeOf]).
  final _Notice? notice;
}

/// Título e mensagem do bloco de aviso.
typedef _Notice = ({String? title, String message});

/// Os textos do bloco de aviso de [page] em [ctx]; `null` numa página
/// comum.
_Notice? _noticeOf(PageContent page, PagePaintContext ctx) {
  final spine = page.unavailableSpine;
  return spine == null
      ? null
      : (title: ctx.unavailableTitle(spine), message: ctx.unavailableMessage);
}

/// Cache LRU dos `Picture` das páginas, por (página, geração de cor).
///
/// Dono dos `Picture`: o despejado, o invalidado e todos no [clear] e no
/// [dispose] recebem `dispose` (um `Picture` já desenhado numa camada
/// continua válido nela). Gravar uma geração de cor nova de uma página
/// descarta as anteriores dela.
final class PagePictureCache {
  /// Cria o cache com teto [maxPictures]; diagnósticos em [sink].
  PagePictureCache({int maxPictures = kMaxCachedPictures, DiagnosticSink? sink})
    : _max = math.max(1, maxPictures),
      _sink = sink ?? const NullDiagnosticSink();

  final int _max;
  final DiagnosticSink _sink;

  // A ordem de inserção é a de uso (do menos ao mais recente).
  final LinkedHashMap<_EntryKey, _Entry> _entries = LinkedHashMap();

  /// (página, geração de cor) com `reader.paintFailed` já reportado — o
  /// conjunto comum às duas origens (A19).
  final LinkedHashSet<_EntryKey> _reported = LinkedHashSet();

  int _records = 0;
  bool _disposed = false;

  /// `Picture` guardados.
  int get length => _entries.length;

  /// Gravações feitas (inclusive as de falha, só com o fundo).
  @visibleForTesting
  int get recordCount => _records;

  /// Há um `Picture` guardado de [key] (de qualquer geração de cor).
  @visibleForTesting
  bool debugContains(PageKey key) => _entries.keys.any((k) => k.page == key);

  /// As imagens retidas pelos `Picture` guardados (cada uma uma vez, por
  /// identidade), com os bytes (`w × h × 4`) de quando foram desenhadas. A
  /// memória de imagem viva é a do cache de imagens mais a destas que ele
  /// já despejou (Task 25).
  @visibleForTesting
  Map<ui.Image, int> get debugDrawnImages => {
    for (final e in _entries.values) ...e.images,
  };

  /// O `Picture` de [s] (grava se não há); marca como recente. O `Picture`
  /// é emprestado: o cache o libera ao despejá-lo. Uma falha na gravação
  /// vira um `Picture` com o que deu para pintar (ou só o fundo) e um
  /// `reader.paintFailed` por (página, geração).
  ///
  /// A página de um capítulo indisponível é regravada quando os textos do
  /// aviso em [ctx] são outros (o app trocou de idioma, ou a gravação foi
  /// fora da tela, sem o idioma dele).
  ui.Picture pictureFor(PageSnapshot s, PagePaintContext ctx) {
    if (_disposed) throw StateError('PagePictureCache usado depois de dispose');
    final key = _EntryKey(s.key, s.colorGeneration);
    final notice = _noticeOf(s.content, ctx);
    final hit = _entries.remove(key);
    if (hit != null) {
      if (hit.notice == notice) {
        _entries[key] = hit;
        return hit.picture;
      }
      hit.picture.dispose();
    }
    final images = Map<ui.Image, int>.identity();
    final entry = _Entry(
      _record(s, ctx, images),
      _imagePathsOf(s.content),
      images,
      notice,
    );
    _insert(key, entry);
    return entry.picture;
  }

  /// Grava [s] já, fora da tela (as vizinhas), se ainda não está guardada.
  void prerecord(PageSnapshot s, PagePaintContext ctx) {
    if (_disposed) return;
    if (_entries.containsKey(_EntryKey(s.key, s.colorGeneration))) return;
    pictureFor(s, ctx);
  }

  /// Descarta os `Picture` de [key] (todas as gerações de cor).
  void invalidate(PageKey key) {
    _removeWhere((k, _) => k.page == key);
  }

  /// Descarta os `Picture` das páginas com imagem em [path] (a imagem
  /// chegou: a próxima pintura regrava com ela).
  void invalidateImage(String path) {
    _removeWhere((_, e) => e.imagePaths.contains(path));
  }

  /// Descarta todos os `Picture`.
  void clear() {
    for (final e in _entries.values) {
      e.picture.dispose();
    }
    _entries.clear();
  }

  /// Libera o cache (idempotente).
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    clear();
    _reported.clear();
  }

  /// Reporta `reader.paintFailed` de [page] na geração [colorGeneration],
  /// uma vez por par (a deduplicação comum às gravações e às camadas).
  void reportPaintFailure(
    PageKey page,
    int colorGeneration,
    Object error, {
    required String where,
  }) {
    final key = _EntryKey(page, colorGeneration);
    if (!_reported.add(key)) return;
    if (_reported.length > _maxReported) _reported.remove(_reported.first);
    try {
      _sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.error,
          code: DiagnosticCodes.readerPaintFailed,
          message:
              'failed to paint page ${page.local} of chapter '
              '${page.spine} ($where): $error',
        ),
      );
    } on Object {
      // Um sink defeituoso não derruba a pintura.
    }
  }

  /// Grava [s]; as imagens desenhadas vão para [drawn].
  ui.Picture _record(
    PageSnapshot s,
    PagePaintContext ctx,
    Map<ui.Image, int> drawn,
  ) {
    _records++;
    // As cores são as da geração do snapshot; os textos do aviso, os de
    // quem pinta.
    final guarded = (s.paintContext ?? ctx).copyWith(
      unavailableTitle: ctx.unavailableTitle,
      unavailableMessage: ctx.unavailableMessage,
      imageOf: (item) {
        final image = ctx.imageOf(item);
        if (image != null && !drawn.containsKey(image)) {
          drawn[image] = image.width * image.height * 4;
        }
        return image;
      },
      onItemError: (e, i) {
        reportPaintFailure(s.key, s.colorGeneration, e, where: 'item $i');
        ctx.onItemError(e, i);
      },
    );
    final recorder = ui.PictureRecorder();
    try {
      paintPage(
        ui.Canvas(recorder),
        s.content,
        s.pageSize,
        s.paragraphs,
        s.colors,
        guarded,
      );
      return recorder.endRecording();
    } on Object catch (e) {
      // A página inteira falhou: `Picture` vazio (o fundo vem do render).
      if (recorder.isRecording) recorder.endRecording().dispose();
      drawn.clear();
      reportPaintFailure(s.key, s.colorGeneration, e, where: 'recording');
      return _emptyPicture();
    }
  }

  void _insert(_EntryKey key, _Entry entry) {
    // As gerações de cor anteriores da mesma página ficaram velhas.
    _removeWhere(
      (k, _) => k.page == key.page && k.colorGeneration < key.colorGeneration,
    );
    _entries[key] = entry;
    while (_entries.length > _max) {
      _entries.remove(_entries.keys.first)!.picture.dispose();
    }
  }

  void _removeWhere(bool Function(_EntryKey k, _Entry e) test) {
    final gone = [
      for (final MapEntry(:key, :value) in _entries.entries)
        if (test(key, value)) key,
    ];
    for (final k in gone) {
      _entries.remove(k)!.picture.dispose();
    }
  }
}

/// Um `Picture` vazio: reserva de falha da gravação (o fundo é do render).
ui.Picture _emptyPicture() {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder);
  return recorder.endRecording();
}

Set<String> _imagePathsOf(PageContent page) => {
  for (final i in page.items)
    if (i is ImageItem) i.path,
};

/// Tamanho físico (px) em que a imagem de [item] é pedida e procurada:
/// a caixa × [devicePixelRatio], arredondada para cima; `null` se a caixa
/// não é finita ou é vazia.
(int, int)? pageImageSize(ImageItem item, double devicePixelRatio) {
  final r = item.rect;
  final dpr = devicePixelRatio.isFinite && devicePixelRatio > 0
      ? devicePixelRatio
      : 1.0;
  final w = r.width * dpr;
  final h = r.height * dpr;
  if (!w.isFinite || !h.isFinite || w <= 0 || h <= 0) return null;
  return (math.max(1, w.ceil()), math.max(1, h.ceil()));
}

/// A busca de imagem de uma página: a de [fallback] (a do contexto do
/// dono) e, sem ela, a do [images] no tamanho físico ([pageImageSize]). O
/// dono usa a mesma busca no `prerecord` das vizinhas.
ui.Image? Function(ImageItem item) pageImageLookup(
  DecodedImageCache images,
  double devicePixelRatio,
  ui.Image? Function(ImageItem item) fallback,
) => (item) {
  final own = fallback(item);
  if (own != null) return own;
  final size = pageImageSize(item, devicePixelRatio);
  if (size == null) return null;
  return images.lookup(item.path, size.$1, size.$2, fit: item.objectFit);
};

/// Pede ao [images] as imagens de [page] no tamanho físico (não espera:
/// a chegada sai em `DecodedImageCache.arrivals`).
void requestPageImages(
  PageContent page,
  DecodedImageCache images,
  double devicePixelRatio,
) {
  final asked = <(String, int, int, int)>{};
  for (final item in page.items) {
    if (item is! ImageItem) continue;
    final size = pageImageSize(item, devicePixelRatio);
    if (size == null) continue;
    final fit = item.objectFit;
    if (!asked.add((item.path, size.$1, size.$2, fit))) continue;
    unawaited(images.request(item.path, size.$1, size.$2, fit: fit));
  }
}

/// Geometry of a page, in page coordinates, for [PageOverlay]s.
///
/// Experimental: this API may change in any release.
@experimental
abstract interface class PageGeometry {
  /// The content area. In paged modes, glyphs of its first and last lines may
  /// extend slightly past its top and bottom edges.
  Rect get contentRect;

  /// Where the page starts in the document.
  DocumentPosition get start;

  /// The document position under [pagePoint], or `null` (page with no text).
  DocumentPosition? positionAt(Offset pagePoint);

  /// The boxes of the document range `[start, end)` on this page.
  List<Rect> rectsFor(DocumentPosition start, DocumentPosition end);
}

/// A [PageGeometry] de [page] (sobre `positionAtPoint` e `rectsForRange`).
@experimental
PageGeometry pageGeometryOf(PageContent page) => _PageGeometry(page);

final class _PageGeometry implements PageGeometry {
  _PageGeometry(this._page);
  final PageContent _page;

  @override
  Rect get contentRect {
    final c = _page.clip;
    return Rect.fromLTWH(c.left, c.top, c.width, c.height);
  }

  @override
  DocumentPosition get start => _page.start;

  @override
  DocumentPosition? positionAt(Offset pagePoint) =>
      positionAtPoint(_page, pagePoint.dx, pagePoint.dy);

  @override
  List<Rect> rectsFor(DocumentPosition start, DocumentPosition end) => [
    for (final r in rectsForRange(_page, start, end))
      Rect.fromLTWH(r.left, r.top, r.width, r.height),
  ];
}

/// A layer painted below or above the page text (highlights, selection), in
/// page coordinates, without redoing the layout or re-recording the page.
///
/// Experimental: this API may change in any release.
@experimental
abstract class PageOverlay {
  /// Creates the layer; [aboveText] paints it above the page text.
  const PageOverlay({this.aboveText = true});

  /// Whether the layer is painted above (`true`) or below the text.
  final bool aboveText;

  /// Paints on [canvas], whose origin is the page's top-left corner.
  void paint(Canvas canvas, Size pageSize, PageGeometry geometry);

  /// When it notifies, the page repaints (only the layers, not the recorded
  /// page).
  Listenable? get repaint => null;
}

final RegExp _languageSubtag = RegExp(r'^[a-z]{2,8}$');
final RegExp _scriptSubtag = RegExp(r'^[A-Za-z]{4}$');
final RegExp _regionSubtag = RegExp(r'^([A-Za-z]{2}|\d{3})$');

/// O `Locale` da etiqueta de idioma [tag] (`pt-BR`, `zh_Hant_TW`), ou
/// `null` se não há etiqueta ou a língua dela não é válida (2 a 8 letras).
/// Subetiquetas que não são escrita (4 letras) nem região (2 letras ou 3
/// dígitos) são ignoradas.
@internal
Locale? localeOfLanguageTag(String? tag) {
  if (tag == null) return null;
  final parts = tag.trim().replaceAll('_', '-').split('-');
  final language = parts.first.toLowerCase();
  if (!_languageSubtag.hasMatch(language)) return null;
  String? script;
  String? region;
  for (final p in parts.skip(1)) {
    if (script == null && region == null && _scriptSubtag.hasMatch(p)) {
      script = p[0].toUpperCase() + p.substring(1).toLowerCase();
    } else if (region == null && _regionSubtag.hasMatch(p)) {
      region = p.toUpperCase();
    } else {
      break;
    }
  }
  return Locale.fromSubtags(
    languageCode: language,
    scriptCode: script,
    countryCode: region,
  );
}

/// A semântica de uma página: o texto de leitura, a direção dominante e
/// as imagens com `alt` (caixa em coordenadas da página).
@internal
final class PageSemanticsData {
  /// Cria a semântica.
  const PageSemanticsData({
    required this.text,
    required this.textDirection,
    required this.images,
    this.noticeStart,
  });

  /// O texto de leitura (um parágrafo por linha).
  final String text;

  /// Onde começa em [text] a mensagem do bloco de aviso, que está no idioma
  /// do app e não no do livro; `null` numa página comum.
  final int? noticeStart;

  /// A direção da parte dominante.
  final TextDirection textDirection;

  /// As imagens com `alt`.
  final List<({String alt, int node, Rect rect})> images;

  /// O início do texto, até [max] unidades (cortado num espaço quando dá):
  /// o anúncio da página nova.
  /// O do bloco de aviso sai inteiro (a mensagem vem no fim).
  String head({int max = 160}) {
    final t = text.replaceAll('\n', ' ');
    if (t.length <= max || noticeStart != null) return t;
    final cut = t.lastIndexOf(' ', max);
    return t.substring(0, cut > max ~/ 2 ? cut : max);
  }
}

/// A semântica de [page] ([pageSemanticsParts]); `null` se o cálculo
/// falhou (nada lança na semântica). A de um capítulo indisponível é
/// "título. mensagem", com os textos de [notice] (sem ele, vazia).
@internal
PageSemanticsData? pageSemanticsDataOf(
  PageContent page, {
  PagePaintContext? notice,
}) {
  try {
    final block = notice == null ? null : _noticeOf(page, notice);
    if (block != null) {
      final title = block.title;
      final head = title == null || title.isEmpty ? '' : '$title. ';
      return PageSemanticsData(
        text: '$head${block.message}',
        textDirection: TextDirection.ltr,
        images: const [],
        noticeStart: head.length,
      );
    }
    final parts = pageSemanticsParts(page);
    return PageSemanticsData(
      text: semanticsText(parts),
      textDirection: dominantRtl(parts) ? TextDirection.rtl : TextDirection.ltr,
      images: [
        for (final p in parts)
          if (p is ImagePart && p.alt != null && p.rect != null)
            (
              alt: p.alt!,
              node: p.node,
              rect: Rect.fromLTWH(
                p.rect!.left,
                p.rect!.top,
                p.rect!.width,
                p.rect!.height,
              ),
            ),
      ],
    );
  } on Object {
    return null;
  }
}

/// [text] com o idioma [locale] (sem atributo se `null` ou vazio).
@internal
AttributedString attributedInLocale(String text, Locale? locale) =>
    locale == null || text.isEmpty
    ? AttributedString(text)
    : AttributedString(
        text,
        attributes: [
          LocaleStringAttribute(
            range: TextRange(start: 0, end: text.length),
            locale: locale,
          ),
        ],
      );

/// Escreve em [config] o nó de uma página com [data]: rótulo no idioma
/// [locale] e a direção dominante.
@internal
void describePageSemantics(
  SemanticsConfiguration config,
  PageSemanticsData data,
  Locale? locale,
) {
  config
    ..isSemanticBoundary = true
    ..explicitChildNodes = true
    ..textDirection = data.textDirection;
  if (data.text.isNotEmpty) {
    final notice = data.noticeStart;
    config.attributedLabel = notice == null
        ? attributedInLocale(data.text, locale)
        : attributedInLocale(data.text.substring(0, notice), locale) +
              AttributedString(data.text.substring(notice));
  }
}

/// Uma tabela-alvo de uma página, para a semântica: o nome dela, se ele vem
/// do livro (e está no idioma dele) ou do app, a caixa (coordenadas da
/// página) e a ação de ativar.
@internal
typedef PageTableNode = ({
  String label,
  bool ofBook,
  Rect rect,
  VoidCallback onTap,
});

/// O que o leitor de tela pode ativar nas páginas
/// (`GalleyReader.doubleTapTargets` e `longPressTargets`). Igual (`==`)
/// enquanto responde igual.
@internal
abstract interface class PageActivationSemantics {
  /// A ação de ativar da imagem do elemento [node] na página [key], ou `null`
  /// se ela não é um alvo.
  VoidCallback? imageActionOf(PageKey key, int node);

  /// As tabelas-alvo da página [key].
  List<PageTableNode> tablesOf(PageKey key);

  /// A ação de toque longo do link do elemento [element] na página [key], ou
  /// `null` se ele não toma o gesto.
  VoidCallback? linkLongPressOf(PageKey key, int element);
}

/// Os nós das [tables] (reaproveita os de [previous], na ordem), deslocados
/// por [origin]. Vão antes dos de imagem e de link: o que está dentro da
/// tabela fica por cima dela para o toque de exploração.
@internal
List<SemanticsNode> pageTableNodes(
  List<PageTableNode> tables,
  Locale? locale,
  TextDirection textDirection,
  List<SemanticsNode> previous, {
  Offset origin = Offset.zero,
}) {
  final out = <SemanticsNode>[];
  for (var i = 0; i < tables.length; i++) {
    final table = tables[i];
    final node = i < previous.length ? previous[i] : SemanticsNode();
    final config = SemanticsConfiguration()
      ..isButton = true
      ..textDirection = textDirection
      ..attributedLabel = attributedInLocale(
        table.label,
        table.ofBook ? locale : null,
      )
      ..onTap = table.onTap;
    node
      ..rect = table.rect.shift(origin)
      ..updateWith(config: config);
    out.add(node);
  }
  return out;
}

/// Os nós das imagens de [data] (reaproveita os de [previous], na ordem),
/// deslocados por [origin] (o canto da página no nó pai). [actionOf] dá a
/// ação de toque do elemento de cada uma (`null`: nenhuma tem).
@internal
List<SemanticsNode> pageImageNodes(
  PageSemanticsData data,
  Locale? locale,
  List<SemanticsNode> previous, {
  Offset origin = Offset.zero,
  VoidCallback? Function(int node)? actionOf,
}) {
  final out = <SemanticsNode>[];
  for (var i = 0; i < data.images.length; i++) {
    final image = data.images[i];
    final node = i < previous.length ? previous[i] : SemanticsNode();
    final config = SemanticsConfiguration()
      ..isImage = true
      ..textDirection = data.textDirection
      ..attributedLabel = attributedInLocale(image.alt, locale);
    if (actionOf?.call(image.node) case final action?) config.onTap = action;
    node
      ..rect = image.rect.shift(origin)
      ..updateWith(config: config);
    out.add(node);
  }
  return out;
}

/// Um link visível de uma página, para a semântica (spec §8.8): o elemento e
/// o texto dele, a união das caixas (coordenadas da página), o endereço (só de um
/// link externo) e o toque, que segue o mesmo caminho do toque na tela.
@internal
typedef PageLinkNode = ({
  int element,
  String label,
  Rect rect,
  Uri? url,
  VoidCallback onTap,
});

/// Os links visíveis de cada página, para a semântica (a sessão de
/// leitura); avisa quando eles podem ter mudado (o texto de um capítulo
/// chegou).
@internal
abstract interface class PageLinkSemantics implements Listenable {
  /// Os links desenhados na página [key] (vazia se o texto dela ainda não
  /// está no raiz).
  List<PageLinkNode> linksOf(PageKey key);
}

/// Os nós dos [links] (reaproveita os de [previous], na ordem), deslocados
/// por [origin]: rótulo no idioma [locale], marcados como link (os alvos
/// pequenos do texto corrido não seguem o tamanho mínimo de toque) e com a
/// ação de toque. [longPressOf] dá a de toque longo do elemento de cada um
/// (`null`: nenhum tem).
@internal
List<SemanticsNode> pageLinkNodes(
  List<PageLinkNode> links,
  Locale? locale,
  TextDirection textDirection,
  List<SemanticsNode> previous, {
  Offset origin = Offset.zero,
  VoidCallback? Function(int element)? longPressOf,
}) {
  final out = <SemanticsNode>[];
  for (var i = 0; i < links.length; i++) {
    final link = links[i];
    final node = i < previous.length ? previous[i] : SemanticsNode();
    final config = SemanticsConfiguration()
      ..isLink = true
      ..linkUrl = link.url
      ..textDirection = textDirection
      ..attributedLabel = attributedInLocale(link.label, locale)
      ..onTap = link.onTap;
    if (longPressOf?.call(link.element) case final action?) {
      config.onLongPress = action;
    }
    node
      ..rect = link.rect.shift(origin)
      ..updateWith(config: config);
    out.add(node);
  }
  return out;
}

/// Uma página: [snapshot] gravado no [pictures], imagens do [images] e as
/// camadas [overlays]. `snapshot == null` pinta só o fundo.
class GalleyPage extends LeafRenderObjectWidget {
  /// Cria a página.
  const GalleyPage({
    super.key,
    required this.snapshot,
    required this.pictures,
    required this.images,
    required this.paint,
    this.overlays = const [],
    this.marks,
    this.language,
    this.links,
    this.activation,
  });

  /// A página pronta, ou `null`.
  final PageSnapshot? snapshot;

  /// Cache dos `Picture`.
  final PagePictureCache pictures;

  /// Cache das imagens decodificadas.
  final DecodedImageCache images;

  /// Cores do tema e falhas; a busca de imagem dele vem antes da do
  /// [images] (ver [pageImageLookup]).
  final PagePaintContext paint;

  /// Camadas do SP7.
  final List<PageOverlay> overlays;

  /// Marcações e seleção do livro aberto (`null`: nenhuma).
  final MarksPainter? marks;

  /// Idioma do livro (`dc:language`), o da semântica da página.
  final String? language;

  /// Os links da página na semântica (`null`: nenhum).
  final PageLinkSemantics? links;

  /// O que o leitor de tela pode ativar (`null`: nada).
  final PageActivationSemantics? activation;

  @override
  RenderGalleyPage createRenderObject(BuildContext context) => RenderGalleyPage(
    snapshot: snapshot,
    pictures: pictures,
    images: images,
    paint: paint,
    overlays: overlays,
    marks: marks,
    devicePixelRatio: MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0,
    language: language,
    links: links,
    activation: activation,
  );

  @override
  void updateRenderObject(BuildContext context, RenderGalleyPage renderObject) {
    renderObject
      ..snapshot = snapshot
      ..pictures = pictures
      ..images = images
      ..paintContext = paint
      ..overlays = overlays
      ..marks = marks
      ..devicePixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0
      ..language = language
      ..links = links
      ..activation = activation;
  }
}

/// O `RenderBox` de uma página: ocupa `constraints.biggest`, é limite de
/// repintura e pinta, nesta ordem: o fundo, os fundos das marcações
/// ([marks], `below: true`), as camadas de baixo, o `Picture` da página, as
/// camadas de cima e os sublinhados e a seleção (`below: false`). Uma
/// notificação das camadas ou do [marks] repinta só elas (o `Picture`
/// guardado fica).
final class RenderGalleyPage extends RenderBox {
  /// Cria a página.
  RenderGalleyPage({
    required this._snapshot,
    required this._pictures,
    required this._images,
    required PagePaintContext paint,
    this._overlays = const [],
    this._marks,
    double devicePixelRatio = 1.0,
    this._language,
    this._links,
    this._activation,
  }) : _ownerContext = paint,
       _dpr = devicePixelRatio {
    _requestImages();
  }

  PageSnapshot? _snapshot;
  PagePictureCache _pictures;
  DecodedImageCache _images;
  PagePaintContext _ownerContext;
  List<PageOverlay> _overlays;

  /// Os `repaint` ligados por [_listenOverlays], guardados para desligar
  /// exatamente esses: o getter pode devolver um objeto novo a cada leitura.
  List<Listenable> _repaints = const [];
  MarksPainter? _marks;
  double _dpr;
  StreamSubscription<String>? _arrivals;
  PagePaintContext? _effective;
  PageGeometry? _geometry;
  String? _language;

  /// A semântica calculada e o conteúdo de que veio.
  PageContent? _semanticsOf;
  PageSemanticsData? _semantics;
  List<SemanticsNode> _imageNodes = const [];
  List<SemanticsNode> _tableNodes = const [];
  PageLinkSemantics? _links;
  List<SemanticsNode> _linkNodes = const [];

  /// A página pronta, ou `null`. Trocar por outra geração de cor só quando
  /// o dono já tem a nova pronta (N3): até lá, este mantém a antiga.
  PageSnapshot? get snapshot => _snapshot;
  set snapshot(PageSnapshot? value) {
    if (identical(value, _snapshot)) return;
    final contentChanged = !identical(value?.content, _snapshot?.content);
    _snapshot = value;
    _effective = null;
    if (contentChanged) {
      _geometry = null;
      _requestImages();
      markNeedsSemanticsUpdate();
    }
    markNeedsPaint();
  }

  /// Os links da página na semântica.
  PageLinkSemantics? get links => _links;
  set links(PageLinkSemantics? value) {
    if (identical(value, _links)) return;
    if (attached) _links?.removeListener(markNeedsSemanticsUpdate);
    _links = value;
    if (attached) _links?.addListener(markNeedsSemanticsUpdate);
    markNeedsSemanticsUpdate();
  }

  /// O que o leitor de tela pode ativar.
  PageActivationSemantics? get activation => _activation;
  PageActivationSemantics? _activation;
  set activation(PageActivationSemantics? value) {
    if (value == _activation) return;
    _activation = value;
    markNeedsSemanticsUpdate();
  }

  /// Idioma do livro (o do rótulo da semântica).
  String? get language => _language;
  set language(String? value) {
    if (value == _language) return;
    _language = value;
    markNeedsSemanticsUpdate();
  }

  /// Cache dos `Picture`.
  PagePictureCache get pictures => _pictures;
  set pictures(PagePictureCache value) {
    if (identical(value, _pictures)) return;
    _pictures = value;
    markNeedsPaint();
  }

  /// Cache das imagens.
  DecodedImageCache get images => _images;
  set images(DecodedImageCache value) {
    if (identical(value, _images)) return;
    _images = value;
    _effective = null;
    if (attached) {
      _unlistenImages();
      _listenImages();
    }
    _requestImages();
    markNeedsPaint();
  }

  /// Contexto de pintura do dono.
  PagePaintContext get paintContext => _ownerContext;
  set paintContext(PagePaintContext value) {
    if (identical(value, _ownerContext)) return;
    _ownerContext = value;
    _effective = null;
    if (_snapshot?.content.unavailable ?? false) {
      // O rótulo do bloco de aviso vem dos textos do contexto.
      _semanticsOf = null;
      markNeedsSemanticsUpdate();
    }
    markNeedsPaint();
  }

  /// Camadas do SP7.
  List<PageOverlay> get overlays => _overlays;
  set overlays(List<PageOverlay> value) {
    if (listEquals(value, _overlays)) return;
    if (attached) _unlistenOverlays();
    _overlays = value;
    if (attached) _listenOverlays();
    markNeedsPaint();
  }

  /// Marcações e seleção.
  MarksPainter? get marks => _marks;
  set marks(MarksPainter? value) {
    if (identical(value, _marks)) return;
    if (attached) _marks?.removeListener(markNeedsPaint);
    _marks = value;
    if (attached) _marks?.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  /// Densidade de pixels: o tamanho físico em que as imagens são pedidas.
  double get devicePixelRatio => _dpr;
  set devicePixelRatio(double value) {
    if (value == _dpr) return;
    _dpr = value;
    _effective = null;
    _requestImages();
    markNeedsPaint();
  }

  @override
  bool get isRepaintBoundary => true;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.biggest.isFinite
      ? constraints.biggest
      : constraints.constrain(_snapshot?.pageSize ?? Size.zero);

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listenImages();
    _listenOverlays();
    _links?.addListener(markNeedsSemanticsUpdate);
  }

  @override
  void detach() {
    _unlistenImages();
    _unlistenOverlays();
    _links?.removeListener(markNeedsSemanticsUpdate);
    super.detach();
  }

  void _listenImages() {
    _arrivals = _images.arrivals.listen(_onArrival);
  }

  void _unlistenImages() {
    unawaited(_arrivals?.cancel());
    _arrivals = null;
  }

  void _listenOverlays() {
    _repaints = [for (final o in _overlays) ?o.repaint];
    for (final r in _repaints) {
      r.addListener(markNeedsPaint);
    }
    _marks?.addListener(markNeedsPaint);
  }

  void _unlistenOverlays() {
    for (final r in _repaints) {
      r.removeListener(markNeedsPaint);
    }
    _repaints = const [];
    _marks?.removeListener(markNeedsPaint);
  }

  /// Uma imagem chegou: os `Picture` guardados com ela saem (também os das
  /// vizinhas gravadas fora da tela) e, se esta página a tem, repinta —
  /// regravar só reusa os parágrafos prontos.
  void _onArrival(String path) {
    _pictures.invalidateImage(path);
    final page = _snapshot?.content;
    if (page == null) return;
    for (final i in page.items) {
      if (i is ImageItem && i.path == path) {
        markNeedsPaint();
        return;
      }
    }
  }

  void _requestImages() {
    final page = _snapshot?.content;
    if (page == null) return;
    requestPageImages(page, _images, _dpr);
  }

  PagePaintContext get _context => _effective ??= _ownerContext.copyWith(
    imageOf: pageImageLookup(_images, _dpr, _ownerContext.imageOf),
  );

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    final s = _snapshot;
    final base = canvas.getSaveCount();
    canvas
      ..save()
      ..translate(offset.dx, offset.dy)
      ..clipRect(Offset.zero & size);
    try {
      if (s == null) {
        _fill(canvas, _ownerContext.fallbackBackground);
        return;
      }
      final geometry = _geometry ??= pageGeometryOf(s.content);
      _fill(
        canvas,
        s.colors.pageBackground ??
            (s.paintContext ?? _ownerContext).fallbackBackground,
      );
      _paintMarks(canvas, s, below: true);
      _layers(canvas, s, geometry, above: false);
      try {
        canvas.drawPicture(_pictures.pictureFor(s, _context));
      } on Object catch (e) {
        _report(s, e, 'recording');
      }
      _layers(canvas, s, geometry, above: true);
      _paintMarks(canvas, s, below: false);
    } on Object catch (e) {
      // Nada escapa do `paint`.
      if (s != null) _report(s, e, 'page');
    } finally {
      canvas.restoreToCount(base);
    }
  }

  void _layers(
    Canvas canvas,
    PageSnapshot s,
    PageGeometry geometry, {
    required bool above,
  }) {
    for (final o in _overlays) {
      if (o.aboveText != above) continue;
      final depth = canvas.getSaveCount();
      canvas.save();
      try {
        o.paint(canvas, s.pageSize, geometry);
      } on Object catch (e) {
        _report(s, e, 'layer ${o.runtimeType}');
      } finally {
        canvas.restoreToCount(depth);
      }
    }
  }

  void _paintMarks(Canvas canvas, PageSnapshot s, {required bool below}) {
    final marks = _marks;
    if (marks == null) return;
    final depth = canvas.getSaveCount();
    canvas.save();
    try {
      final range = drawnRangeOf(s.content);
      if (range == null) return;
      marks.paint(canvas, s.content, range.start, range.end, below: below);
    } on Object catch (e) {
      _report(s, e, 'marks');
    } finally {
      canvas.restoreToCount(depth);
    }
  }

  void _fill(Canvas canvas, int argb) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Color(argb));
  }

  void _report(PageSnapshot s, Object error, String where) {
    try {
      _pictures.reportPaintFailure(
        s.key,
        s.colorGeneration,
        error,
        where: where,
      );
    } on Object {
      // Reportar não derruba a pintura.
    }
  }

  /// A semântica do snapshot atual (guardada por conteúdo), ou `null`.
  PageSemanticsData? _semanticsData() {
    final content = _snapshot?.content;
    if (content == null) return null;
    if (!identical(content, _semanticsOf)) {
      _semanticsOf = content;
      _semantics = pageSemanticsDataOf(content, notice: _ownerContext);
    }
    return _semantics;
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    try {
      final data = _semanticsData();
      if (data == null) return;
      describePageSemantics(config, data, localeOfLanguageTag(_language));
    } on Object {
      // Nada lança na semântica: a página fica sem rótulo.
    }
  }

  @override
  void assembleSemanticsNode(
    SemanticsNode node,
    SemanticsConfiguration config,
    Iterable<SemanticsNode> children,
  ) {
    final data = _semantics;
    final key = _snapshot?.key;
    final links = data == null || key == null
        ? const <PageLinkNode>[]
        : _linksOf(key);
    final activation = _activation;
    final tables = data == null || key == null || activation == null
        ? const <PageTableNode>[]
        : activation.tablesOf(key);
    if (data == null ||
        (data.images.isEmpty && links.isEmpty && tables.isEmpty)) {
      _tableNodes = const [];
      _imageNodes = const [];
      _linkNodes = const [];
      super.assembleSemanticsNode(node, config, children);
      return;
    }
    final locale = localeOfLanguageTag(_language);
    _tableNodes = pageTableNodes(
      tables,
      locale,
      data.textDirection,
      _tableNodes,
    );
    try {
      _imageNodes = pageImageNodes(
        data,
        locale,
        _imageNodes,
        actionOf: activation == null || key == null
            ? null
            : (n) => activation.imageActionOf(key, n),
      );
    } on Object {
      _imageNodes = const [];
    }
    try {
      _linkNodes = pageLinkNodes(
        links,
        locale,
        data.textDirection,
        _linkNodes,
        longPressOf: activation == null || key == null
            ? null
            : (n) => activation.linkLongPressOf(key, n),
      );
    } on Object {
      _linkNodes = const [];
    }
    node.updateWith(
      config: config,
      childrenInInversePaintOrder: [
        ...children,
        ..._tableNodes,
        ..._imageNodes,
        ..._linkNodes,
      ],
    );
  }

  /// Os links de [key] (vazia se a consulta falha: nada lança na
  /// semântica).
  List<PageLinkNode> _linksOf(PageKey key) {
    try {
      return _links?.linksOf(key) ?? const [];
    } on Object {
      return const [];
    }
  }

  @override
  void clearSemantics() {
    super.clearSemantics();
    _tableNodes = const [];
    _imageNodes = const [];
    _linkNodes = const [];
  }

  @override
  void dispose() {
    _unlistenImages();
    super.dispose();
  }
}
