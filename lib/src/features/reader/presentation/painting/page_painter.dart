/// Pintura de uma página (SP6 §8.3): os parágrafos de pintura — montados
/// a partir dos medidos, justificados e com as cores da [ChapterColors] —
/// e o pintor [paintPage], que só grava no `Canvas`.
///
/// Divisão do trabalho (N3): montar um `ui.Paragraph` custa shaping, então
/// os parágrafos de pintura saem do [PagePaintParagraphsBuilder], **um por
/// vez e dentro de um orçamento**, chamado pelo agendador em fatias; o
/// [paintPage] nunca monta parágrafo, só desenha os prontos.
///
/// C1: o `ui.Paragraph` de medição (`FlutterMeasuredParagraph.paragraph`)
/// não tem cor e mede `justify` como `start`; ele **não** é pintado. O de
/// pintura é montado do mesmo `ParagraphSpec` pela mesma montagem do
/// medidor ([buildParagraph], regra A12(a)), na largura medida, com o
/// alinhamento efetivo do medido ([effectiveAlign]) ou `justify`, e a cor de
/// cada trecho pelo `styleRef` dele na paleta.
///
/// Bordas da página: com a entrelinha menor que a altura da fonte, a tinta
/// das letras passa da caixa da linha, e um recorte reto não separa a cauda
/// de uma linha do acento da seguinte. No modo de páginas, as linhas do
/// parágrafo que a página não mostra são montadas transparentes
/// ([_onlyShownLines]), e as que ela mostra podem passar para a margem. Na
/// rolagem (`continuous`) nada disso vale: a tinta que passa da emenda de
/// duas faixas sai metade em cada uma.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:galley/src/features/layout/data/flutter_text_measurer.dart'
    show buildParagraph, effectiveAlign, sameBreaks;
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/presentation/painting/unavailable_block.dart';
import 'package:galley/src/features/style/domain/css_value.dart'
    show CssKeywords;

/// `styleRef` dos trechos que ocupam lugar mas não são pintados: as linhas
/// de um parágrafo que estão em outra página.
const int kHiddenStyleRef = -2;

/// Monta o `ui.Paragraph` de pintura de um parágrafo medido.
abstract interface class PaintParagraphFactory {
  /// O parágrafo de [spec] já com `layout` em [width] (a largura em que foi
  /// medido), com as cores de [colors]; [justify] → `TextAlign.justify`.
  /// Um trecho com `styleRef` [kHiddenStyleRef] é transparente. Outro com
  /// `styleRef` fora da paleta (−1: o layout simples, sem estilo) usa
  /// [fallbackText], a cor do tema.
  ui.Paragraph build(
    ParagraphSpec spec,
    double width,
    ChapterColors colors, {
    required bool justify,
    required int fallbackText,
  });
}

/// [PaintParagraphFactory] sobre a montagem do medidor real.
final class FlutterPaintParagraphFactory implements PaintParagraphFactory {
  /// Fábrica sem estado.
  const FlutterPaintParagraphFactory();

  /// Com [justify], `TextAlign.justify` (o motor não justifica a última
  /// linha nem as terminadas em `\n`, como o CSS); sem, o alinhamento
  /// efetivo com que o medidor montou [spec] em [width], para as linhas
  /// baterem com as medidas. A cor do texto e da decoração de cada trecho
  /// é a do `styleRef` dele em [colors] ou, fora da paleta, [fallbackText].
  @override
  ui.Paragraph build(
    ParagraphSpec spec,
    double width,
    ChapterColors colors, {
    required bool justify,
    required int fallbackText,
  }) {
    final w = width.isNaN || width < 0 ? 0.0 : width;
    final align = justify && w.isFinite
        ? ui.TextAlign.justify
        : effectiveAlign(spec, w);
    int colorOf(int ref, int Function(int ref) of) => switch (ref) {
      kHiddenStyleRef => 0,
      _ when ref >= 0 && ref < colors.length => of(ref),
      _ => fallbackText,
    };
    final paragraph = buildParagraph(
      spec,
      align,
      textColor: (ref) => colorOf(ref, colors.textColor),
      decorationColor: (ref) => colorOf(ref, colors.decorationColor),
    );
    try {
      paragraph.layout(ui.ParagraphConstraints(width: w));
    } catch (_) {
      paragraph.dispose();
      rethrow;
    }
    return paragraph;
  }
}

/// Parágrafos de pintura de uma página, prontos para o [paintPage]. Dono
/// dos `ui.Paragraph`: [dispose] libera todos.
final class PagePaintParagraphs {
  PagePaintParagraphs._(
    this._paragraphs,
    this._markers,
    this._errors, {
    required this._continuous,
  });

  /// Por índice de `PageContent.paragraphs` (`null` = não referido por
  /// nenhum item, ou a montagem falhou).
  final List<ui.Paragraph?> _paragraphs;

  /// Por índice de item (`ListMarkerItem`).
  final Map<int, ui.Paragraph> _markers;

  /// Erro da montagem, pela chave do parágrafo (índice de parágrafo ≥ 0)
  /// ou do marcador (`-1 − índice do item`).
  final Map<int, Object> _errors;

  /// Montados para uma faixa da rolagem: com todas as linhas à vista.
  final bool _continuous;

  bool _disposed = false;

  ui.Paragraph _paragraph(int index) {
    _checkLive();
    final p = index >= 0 && index < _paragraphs.length
        ? _paragraphs[index]
        : null;
    if (p != null) return p;
    throw _errors[index] ??
        StateError('parágrafo de pintura $index ausente na página');
  }

  ui.Paragraph _marker(int item) {
    _checkLive();
    final p = _markers[item];
    if (p != null) return p;
    throw _errors[-1 - item] ??
        StateError('marcador de pintura do item $item ausente na página');
  }

  void _checkLive() {
    if (_disposed) {
      throw StateError('PagePaintParagraphs usado depois de dispose');
    }
  }

  /// Libera os `ui.Paragraph` (idempotente).
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final p in _paragraphs) {
      p?.dispose();
    }
    for (final p in _markers.values) {
      p.dispose();
    }
  }
}

/// Custo inicial previsto da montagem por unidade UTF-16, em µs (antes da
/// primeira montagem observada).
const double _initialMicrosPerChar = 1;

/// Monta os parágrafos de pintura de uma página **um por vez**, parando
/// quando o orçamento de cada [step] acaba (N3: quem chama é o agendador,
/// nunca o `paint`).
///
/// Unidades, na ordem dos itens: cada parágrafo medido referido por um
/// `TextLinesItem` (uma vez só) e cada `ListMarkerItem` (parágrafo de uma
/// linha do `textStyle` dele). Um parágrafo `justify` medido em largura
/// finita é montado `justify`; as quebras são conferidas com as `LineInfo`
/// do medido e, se divergirem, ele é remontado com o alinhamento do medido
/// e [onJustifyFallback] é chamado (com o capítulo da página, uma vez por
/// parágrafo: a deduplicação por capítulo e o diagnóstico
/// `reader.justifyFallback` são de quem guarda as páginas). Os pedaços
/// remontados do layout (hífen, `wordSpacing` próprio) são parágrafos
/// medidos como os outros: montados do `spec` deles, com o alinhamento e o
/// `wordSpacing` deles e a paleta (N4).
final class PagePaintParagraphsBuilder {
  /// Construtor para [page] com as cores [colors]; [fallbackText] é a cor
  /// do tema para o texto sem estilo na paleta (`styleRef` −1 do layout
  /// simples); sem [clock], um cronômetro real. [continuous]: a página é
  /// uma faixa da rolagem, e as linhas de fora dela continuam visíveis no
  /// parágrafo (a tinta delas que entra na faixa é pintada por ela).
  PagePaintParagraphsBuilder(
    this._page,
    this._colors, {
    required this._fallbackText,
    this._factory = const FlutterPaintParagraphFactory(),
    LayoutClock? clock,
    this._onJustifyFallback,
    this._continuous = false,
  }) : _clock = clock ?? StopwatchClock(),
       _paragraphs = List<ui.Paragraph?>.filled(_page.paragraphs.length, null) {
    final seen = <int>{};
    final items = _page.items;
    for (var i = 0; i < items.length; i++) {
      switch (items[i]) {
        case TextLinesItem(:final paragraph):
          if (paragraph >= 0 &&
              paragraph < _page.paragraphs.length &&
              seen.add(paragraph)) {
            _units.add(paragraph);
          }
        case ListMarkerItem():
          _units.add(-1 - i);
        case BoxDecorationItem() || ImageItem() || TableRegionItem():
          break;
      }
    }
  }

  final PageContent _page;
  final ChapterColors _colors;
  final int _fallbackText;
  final PaintParagraphFactory _factory;
  final LayoutClock _clock;
  final void Function(int spine)? _onJustifyFallback;
  final bool _continuous;

  /// Linhas à vista de cada parágrafo, calculadas na primeira montagem.
  late final _ShownLines _shown = _ShownLines(_page);

  /// Unidades: índice de parágrafo (≥ 0) ou `-1 − índice do marcador`.
  final List<int> _units = [];
  final List<ui.Paragraph?> _paragraphs;
  final Map<int, ui.Paragraph> _markers = {};
  final Map<int, Object> _errors = {};
  int _next = 0;
  double _microsPerChar = _initialMicrosPerChar;
  bool _taken = false;
  bool _disposed = false;

  /// Todos os parágrafos montados.
  bool get done => _next >= _units.length;

  /// Monta parágrafos até o fim ou até [budgetMicros] µs; devolve [done].
  ///
  /// Ao menos um parágrafo por chamada; outro só começa se a previsão do
  /// custo dele (µs por unidade UTF-16 observados) ainda cabe no orçamento.
  /// Um parágrafo que sozinho passa do orçamento roda numa chamada só dele.
  bool step(int budgetMicros) {
    _checkLive();
    final start = _clock.elapsedMicros;
    var ran = 0;
    while (_next < _units.length) {
      final unit = _units[_next];
      final chars = math.max(1, _charsOf(unit));
      if (ran > 0 &&
          _clock.elapsedMicros - start + _microsPerChar * chars >
              budgetMicros) {
        break;
      }
      final t0 = _clock.elapsedMicros;
      _run(unit);
      _next++;
      ran++;
      _learn((_clock.elapsedMicros - t0) / chars);
      if (_clock.elapsedMicros - start >= budgetMicros) break;
    }
    return done;
  }

  /// Os parágrafos montados (só com [done]); passam a ser de quem os pegou
  /// (o [dispose] do construtor não os libera mais).
  PagePaintParagraphs get result {
    _checkLive();
    if (!done) throw StateError('parágrafos de pintura ainda em montagem');
    if (_taken) throw StateError('resultado já entregue');
    _taken = true;
    return PagePaintParagraphs._(
      _paragraphs,
      _markers,
      _errors,
      continuous: _continuous,
    );
  }

  /// Libera o que foi montado, se o [result] não foi entregue (idempotente).
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_taken) return;
    for (final p in _paragraphs) {
      p?.dispose();
    }
    for (final p in _markers.values) {
      p.dispose();
    }
  }

  void _checkLive() {
    if (_disposed) {
      throw StateError('PagePaintParagraphsBuilder usado depois de dispose');
    }
  }

  int _charsOf(int unit) {
    if (unit >= 0) return _page.paragraphs[unit].spec.text.length;
    final item = _page.items[-1 - unit] as ListMarkerItem;
    return item.text.length;
  }

  /// Sobe na hora (prever a menos estoura o orçamento); desce devagar.
  void _learn(double observed) {
    if (!observed.isFinite || observed < 0) return;
    _microsPerChar = observed > _microsPerChar
        ? observed
        : _microsPerChar * 0.75 + observed * 0.25;
  }

  /// Monta a unidade; um erro fica guardado e é o do item na pintura.
  void _run(int unit) {
    try {
      if (unit >= 0) {
        _paragraphs[unit] = _paragraphOf(unit);
      } else {
        _markers[-1 - unit] = _markerOf(
          _page.items[-1 - unit] as ListMarkerItem,
        );
      }
    } catch (e) {
      _errors[unit] = e;
    }
  }

  /// O `spec` do parágrafo só com as linhas à vista; se a medida dele falha,
  /// inteiro (o pintor reporta a falha do item).
  ParagraphSpec _pageSpec(int index) {
    final m = _page.paragraphs[index];
    try {
      return _onlyShownLines(m, _shown.of(index));
    } on Object {
      return m.spec;
    }
  }

  ui.Paragraph _paragraphOf(int index) {
    final m = _page.paragraphs[index];
    final spec = _continuous ? m.spec : _pageSpec(index);
    final width = m.width;
    final justify = spec.align == TextAlignSpec.justify && width.isFinite;
    final built = _factory.build(
      spec,
      width,
      _colors,
      justify: justify,
      fallbackText: _fallbackText,
    );
    if (!justify) return built;
    bool same;
    try {
      same = sameBreaks(built, m);
    } catch (_) {
      built.dispose();
      rethrow;
    }
    if (same) return built;
    built.dispose();
    final start = _factory.build(
      spec,
      width,
      _colors,
      justify: false,
      fallbackText: _fallbackText,
    );
    try {
      _onJustifyFallback?.call(_page.start.spineIndex);
    } catch (_) {
      // O callback lançou: o parágrafo não é entregue, então não vaza.
      start.dispose();
      rethrow;
    }
    return start;
  }

  ui.Paragraph _markerOf(ListMarkerItem item) {
    final style = item.textStyle;
    final spec = ParagraphSpec(
      text: item.text,
      runs: [TextRunSpec(0, item.text.length, style)],
      direction: TextDirectionSpec.ltr,
      align: TextAlignSpec.left,
      baseStyle: style,
    );
    return _factory.build(
      spec,
      double.infinity,
      _colors,
      justify: false,
      fallbackText: _fallbackText,
    );
  }
}

/// Linhas `[first, last]` de um parágrafo.
typedef _LineRun = ({int first, int last});

/// A caixa da linha [l] (do parágrafo com origem vertical em [dy]) cai
/// dentro da área de conteúdo, de [top] a [bottom].
bool _lineShown(LineInfo l, double dy, double top, double bottom) {
  final t = dy + l.top;
  return t + l.height > top + kLayoutEpsilon && t < bottom - kLayoutEpsilon;
}

/// As linhas de [item] que a área de conteúdo de [page] mostra, ou `null`:
/// um float cortado traz também as linhas das outras páginas.
_LineRun? _shownRun(PageContent page, TextLinesItem item) {
  final m = page.paragraphs[item.paragraph];
  final (top, bottom) = _verticalClip(page);
  var first = math.max(0, item.firstLine);
  var last = math.min(m.lineCount, item.firstLine + item.lineCount) - 1;
  bool shown(int line) {
    final l = m.lineAt(line);
    if (_lineShown(l, item.dy, top, bottom)) return true;
    // Uma linha sem altura não ocupa lugar: na borda, conta como à vista (o
    // texto do item não pode sumir).
    final t = item.dy + l.top;
    return l.height <= kLayoutEpsilon &&
        t >= top - kLayoutEpsilon &&
        t <= bottom + kLayoutEpsilon;
  }

  while (first <= last && !shown(first)) {
    first++;
  }
  while (last > first && !shown(last)) {
    last--;
  }
  return first <= last ? (first: first, last: last) : null;
}

/// Topo e fundo da área de conteúdo (infinito se a altura não é finita).
(double, double) _verticalClip(PageContent page) {
  final top = _finite(page.clip.top);
  final height = page.clip.height;
  return (top, height.isFinite ? top + math.max(0.0, height) : double.infinity);
}

/// As linhas à vista numa página, calculadas por parágrafo: a falha na
/// medida de um não atinge os outros.
final class _ShownLines {
  _ShownLines(this._page) {
    for (final item in _page.items) {
      if (item is TextLinesItem) (_items[item.paragraph] ??= []).add(item);
    }
  }

  final PageContent _page;
  final Map<int, List<TextLinesItem>> _items = {};
  final Map<int, List<_LineRun>> _runs = {};

  /// As linhas à vista do parágrafo [paragraph]; lança se a medida falha.
  List<_LineRun> of(int paragraph) => _runs[paragraph] ??= [
    for (final item in _items[paragraph] ?? const <TextLinesItem>[])
      ?_shownRun(_page, item),
  ];
}

/// O `spec` de [m] com o texto fora das linhas [shown] transparente e sem
/// decoração. Só a cor muda: o motor junta no shaping os trechos de mesma
/// fonte, então as quebras e os lugares das letras ficam iguais.
ParagraphSpec _onlyShownLines(MeasuredParagraph m, List<_LineRun> shown) {
  final spec = m.spec;
  final length = spec.text.length;
  final lines = [...shown]..sort((a, b) => a.first.compareTo(b.first));
  // Os trechos do texto fora das linhas à vista.
  final hidden = <(int, int)>[];
  var at = 0;
  for (final run in lines) {
    final start = run.first == 0 ? 0 : m.lineAt(run.first).start;
    if (start > at) hidden.add((at, start));
    final end = run.last + 1 >= m.lineCount ? length : m.lineAt(run.last).end;
    at = math.max(at, end);
  }
  if (at < length) hidden.add((at, length));
  if (hidden.isEmpty) return spec;

  final runs = <TextRunSpec>[];
  var h = 0;
  void add(int start, int end, TextStyleSpec style) {
    TextStyleSpec? clear;
    var from = start;
    while (from < end) {
      while (h < hidden.length && hidden[h].$2 <= from) {
        h++;
      }
      final (a, b) = h < hidden.length ? hidden[h] : (end, end);
      final hide = a <= from;
      final to = math.min(end, hide ? b : a);
      runs.add(
        TextRunSpec(from, to, hide ? clear ??= _hiddenStyle(style) : style),
      );
      from = to;
    }
  }

  var pos = 0;
  for (final run in spec.runs) {
    final start = run.start.clamp(pos, length);
    final end = run.end.clamp(start, length);
    add(pos, start, spec.baseStyle);
    add(start, end, run.style);
    pos = end;
  }
  add(pos, length, spec.baseStyle);
  return ParagraphSpec(
    text: spec.text,
    runs: runs,
    placeholders: spec.placeholders,
    direction: spec.direction,
    align: spec.align,
    baseStyle: spec.baseStyle,
  );
}

/// [s] sem pintura: a mesma medida, transparente e sem decoração.
TextStyleSpec _hiddenStyle(TextStyleSpec s) => TextStyleSpec(
  fontFamilies: s.fontFamilies,
  fontSize: s.fontSize,
  fontWeight: s.fontWeight,
  italic: s.italic,
  letterSpacing: s.letterSpacing,
  wordSpacing: s.wordSpacing,
  lineHeight: s.lineHeight,
  styleRef: kHiddenStyleRef,
  fontFeatures: s.fontFeatures,
  locale: s.locale,
);

/// O que o [paintPage] precisa de fora: as cores do tema (quando o
/// capítulo não dá), as imagens decodificadas e para onde vão as falhas.
final class PagePaintContext {
  /// Cria o contexto.
  const PagePaintContext({
    required this.fallbackBackground,
    required this.fallbackText,
    required this.imageOf,
    required this.onItemError,
    this.unavailableTitle = _noTitle,
    this.unavailableMessage = kUnavailableChapterMessage,
  });

  /// Fundo da página quando `ChapterColors.pageBackground` é `null` (ARGB).
  final int fallbackBackground;

  /// Cor de borda sem estilo (`styleRef` fora da paleta), ARGB — a mesma
  /// que o [PagePaintParagraphsBuilder] recebe para o texto sem estilo.
  final int fallbackText;

  /// A imagem decodificada de [ImageItem], ou `null` (ainda não pronta ou
  /// com falha: fica o espaço reservado).
  final ui.Image? Function(ImageItem item) imageOf;

  /// Um item que falhou ao pintar (o índice dele em `PageContent.items`):
  /// ele não some em silêncio — quem chama reporta (`reader.paintFailed`).
  /// Se este callback lançar, a exceção é engolida e a página segue.
  ///
  /// Um `ui.Paragraph` de [PagePaintParagraphs] descartado por fora só é
  /// detectado em debug (o `assert` de `drawParagraph`); em release não há
  /// essa conferência — o dono dos parágrafos é o [PagePaintParagraphs].
  final void Function(Object error, int itemIndex) onItemError;

  /// O título do capítulo do item do spine dado, para o bloco de aviso
  /// (`null`: o sumário não o tem).
  final String? Function(int spine) unavailableTitle;

  /// A mensagem do bloco de aviso, já no idioma do app.
  final String unavailableMessage;

  static String? _noTitle(int _) => null;

  /// Este contexto com os campos dados trocados.
  PagePaintContext copyWith({
    ui.Image? Function(ImageItem item)? imageOf,
    void Function(Object error, int itemIndex)? onItemError,
    String? Function(int spine)? unavailableTitle,
    String? unavailableMessage,
  }) => PagePaintContext(
    fallbackBackground: fallbackBackground,
    fallbackText: fallbackText,
    imageOf: imageOf ?? this.imageOf,
    onItemError: onItemError ?? this.onItemError,
    unavailableTitle: unavailableTitle ?? this.unavailableTitle,
    unavailableMessage: unavailableMessage ?? this.unavailableMessage,
  );
}

/// Pinta o fundo da página (`ChapterColors.pageBackground` ou o fallback do
/// tema) em [pageSize]. Fica fora do `Picture` de [paintPage].
void paintPageBackground(
  ui.Canvas canvas,
  ui.Size pageSize,
  ChapterColors colors,
  PagePaintContext ctx,
) {
  canvas.drawRect(
    ui.Offset.zero & pageSize,
    ui.Paint()
      ..color = ui.Color(colors.pageBackground ?? ctx.fallbackBackground),
  );
}

/// Pinta [page] em [canvas] na página de [pageSize]: os itens em ordem,
/// recortados pela área de conteúdo (`page.clip`); no modo de páginas, só a
/// tinta das letras de uma linha inteira nela passa para as margens de cima
/// e de baixo. Só grava (os parágrafos de [paragraphs] já estão prontos). Cada item num `try`: uma exceção vai a
/// [PagePaintContext.onItemError] e a pintura segue. A página de um
/// capítulo indisponível, sem itens, recebe o bloco de aviso
/// ([paintUnavailableBlock]).
///
/// Coordenadas: as páginas do `BookPaginator` já saem deslocadas pelas
/// margens (F-08: o `FlowLayouter` recebe a origem da área de conteúdo e
/// desloca itens, posições e `clip`), então itens e `clip` estão em
/// coordenadas da página e não há deslocamento aqui — o conteúdo em
/// (0, 0) da área de conteúdo já vem em (margem esquerda, margem de cima).
///
/// O fundo da página NÃO é pintado aqui: quem compõe a página chama antes
/// [paintPageBackground], para que camadas por baixo do texto fiquem entre
/// o fundo e este `Picture`.
void paintPage(
  ui.Canvas canvas,
  PageContent page,
  ui.Size pageSize,
  PagePaintParagraphs paragraphs,
  ChapterColors colors,
  PagePaintContext ctx,
) {
  final clip = page.clip;
  final left = _finite(clip.left);
  final top = _finite(clip.top);
  final width = clip.width.isFinite
      ? math.max(0.0, clip.width)
      : math.max(0.0, pageSize.width - left);
  final height = clip.height.isFinite
      ? math.max(0.0, clip.height)
      : math.max(0.0, pageSize.height - top);
  final content = ui.Rect.fromLTWH(left, top, width, height);
  final base = canvas.getSaveCount();
  final unavailable = page.unavailableSpine;
  if (unavailable != null) {
    canvas
      ..save()
      ..clipRect(content);
    try {
      paintUnavailableBlock(
        canvas,
        LayoutRect(left, top, width, height),
        title: ctx.unavailableTitle(unavailable),
        message: ctx.unavailableMessage,
        textColor: ctx.fallbackText,
        background: colors.pageBackground ?? ctx.fallbackBackground,
      );
    } finally {
      canvas.restoreToCount(base);
    }
    return;
  }
  final painter = _ItemPainter(
    canvas,
    page,
    paragraphs,
    colors,
    ctx,
    content,
    // As margens de cima e de baixo, para a tinta das letras.
    ui.Rect.fromLTRB(
      content.left,
      math.min(0, content.top),
      content.right,
      math.max(pageSize.height, content.bottom),
    ),
  );
  final items = page.items;
  for (var i = 0; i < items.length; i++) {
    final depth = canvas.getSaveCount();
    canvas.save();
    try {
      painter.paint(items[i], i);
    } catch (e) {
      try {
        ctx.onItemError(e, i);
      } catch (_) {
        // Quem recebe a falha falhou também: a página segue (o canvas
        // não pode ficar com `save` pendente).
      }
    } finally {
      canvas.restoreToCount(depth);
    }
  }
}

double _finite(double v) => v.isFinite ? v : 0;

/// Pinta um item (coordenadas da página; [content] é o `clip`, e [bleed],
/// ele com as margens de cima e de baixo).
final class _ItemPainter {
  _ItemPainter(
    this.canvas,
    this.page,
    this.paragraphs,
    this.colors,
    this.ctx,
    this.content,
    this.bleed,
  );

  final ui.Canvas canvas;
  final PageContent page;
  final PagePaintParagraphs paragraphs;
  final ChapterColors colors;
  final PagePaintContext ctx;
  final ui.Rect content;
  final ui.Rect bleed;

  /// As linhas à vista por parágrafo (só no modo de páginas).
  late final _ShownLines _shown = _ShownLines(page);

  /// As caixas cujos fundos já foram gravados nesta página.
  final List<ui.Rect> _backgrounds = [];

  void paint(PaintItem item, int index) {
    switch (item) {
      case TextLinesItem():
        _text(item);
      case BoxDecorationItem():
        canvas.clipRect(content);
        _box(item);
      case ListMarkerItem():
        final p = paragraphs._marker(index);
        final top = item.baseline - p.alphabeticBaseline;
        final whole = !paragraphs._continuous && _inside(top, top + p.height);
        canvas
          ..clipRect(whole ? bleed : content)
          ..drawParagraph(p, ui.Offset(item.x, top));
      case ImageItem():
        canvas.clipRect(content);
        _image(item);
      case TableRegionItem():
        break;
    }
  }

  // ---------------------------------------------------------------- texto

  /// De [top] a [bottom] cabe inteiro na área de conteúdo.
  bool _inside(double top, double bottom) =>
      top >= content.top - kLayoutEpsilon &&
      bottom <= content.bottom + kLayoutEpsilon;

  void _text(TextLinesItem item) {
    final p = paragraphs._paragraph(item.paragraph);
    final band = paragraphs._continuous ? _stripBand(item) : _pageBand(item);
    if (band == null || band.isEmpty) return;
    canvas
      ..clipRect(band)
      ..drawParagraph(p, ui.Offset(item.dx, item.dy));
  }

  /// O recorte das linhas de [item] numa página, em que as outras linhas do
  /// parágrafo são transparentes: a tinta passa da caixa da primeira e da
  /// última até a caixa da linha vizinha escondida, inclusive (sem vizinha,
  /// até a borda da página). Não passa da caixa se a vizinha é de outro item
  /// (que a pinta), nem da área de conteúdo se a linha é cortada por ela.
  ui.Rect? _pageBand(TextLinesItem item) {
    final run = _shownRun(page, item);
    if (run == null) return null;
    final m = page.paragraphs[item.paragraph];
    final all = _shown.of(item.paragraph);
    bool painted(int line) =>
        all.length > 1 && all.any((r) => r.first <= line && line <= r.last);
    double topOf(int line) => item.dy + m.lineAt(line).top;
    double bottomOf(int line) => topOf(line) + m.lineAt(line).height;

    var top = bleed.top;
    final first = run.first;
    if (topOf(first) < content.top - kLayoutEpsilon) {
      top = content.top;
    } else if (first > 0) {
      top = painted(first - 1) ? topOf(first) : topOf(first - 1);
    }
    var bottom = bleed.bottom;
    final last = run.last;
    if (bottomOf(last) > content.bottom + kLayoutEpsilon) {
      bottom = content.bottom;
    } else if (last + 1 < m.lineCount) {
      bottom = painted(last + 1) ? bottomOf(last) : bottomOf(last + 1);
    }
    final band = ui.Rect.fromLTRB(
      bleed.left,
      math.max(top, bleed.top),
      bleed.right,
      math.min(bottom, bleed.bottom),
    );
    // Linhas e vizinhas sem altura: sem recorte, para o texto não sumir.
    return band.isEmpty ? bleed : band;
  }

  /// O recorte das linhas de [item] numa faixa da rolagem: em cima, a borda
  /// da caixa da primeira linha se a linha anterior existe e cai dentro da
  /// faixa (pintada por outro item — a remontada do hífen, ou o pedaço
  /// seguinte); senão, a faixa (acentos vazam até ela). O mesmo embaixo.
  ui.Rect _stripBand(TextLinesItem item) {
    final m = page.paragraphs[item.paragraph];
    final first = item.firstLine;
    final last = first + item.lineCount - 1;
    final count = m.lineCount;
    bool shown(int line) =>
        _lineShown(m.lineAt(line), item.dy, content.top, content.bottom);
    var top = content.top;
    var bottom = content.bottom;
    if (first > 0 && first < count && shown(first - 1)) {
      top = item.dy + m.lineAt(first).top;
    }
    if (last >= 0 && last + 1 < count && shown(last + 1)) {
      final l = m.lineAt(last);
      bottom = item.dy + l.top + l.height;
    }
    return ui.Rect.fromLTRB(
      content.left,
      math.max(top, content.top),
      content.right,
      math.min(bottom, content.bottom),
    );
  }

  // ------------------------------------------------------------ decoração

  /// O fundo [argb] da caixa [box] é só o fundo da página: opaco, igual a
  /// `colors.pageBackground` e sem fundo de caixa já gravado por baixo
  /// dele (um cartão da cor da página dentro de um quadro colorido
  /// continua pintado).
  bool _onlyPageBackground(int argb, ui.Rect box) =>
      argb >>> 24 == 0xFF &&
      argb == colors.pageBackground &&
      !_backgrounds.any((b) => b.overlaps(box));

  void _box(BoxDecorationItem item) {
    final r = item.rect;
    final outer = ui.Rect.fromLTWH(r.left, r.top, r.width, r.height);
    if (!outer.isFinite || outer.isEmpty) return;
    final radii = item.radii;
    double radius(int k) =>
        k < radii.length && radii[k].isFinite && radii[k] > 0 ? radii[k] : 0;
    final rTl = radius(0), rTr = radius(1), rBr = radius(2), rBl = radius(3);
    final rounded = rTl > 0 || rTr > 0 || rBr > 0 || rBl > 0;
    final outerR = ui.RRect.fromRectAndCorners(
      outer,
      topLeft: ui.Radius.circular(rTl),
      topRight: ui.Radius.circular(rTr),
      bottomRight: ui.Radius.circular(rBr),
      bottomLeft: ui.Radius.circular(rBl),
    );
    if (item.hasBackground) {
      final bg = colors.background(item.styleRef);
      // Fundo opaco da cor da página sobre a própria página: já pintado
      // fora do `Picture` ([paintPageBackground], com a paleta desta
      // geração). Gravá-lo de novo não muda nada à vista e cobriria as
      // camadas de baixo (os fundos das marcações), como o `body` com o
      // fundo do tema.
      if (bg != null && !_onlyPageBackground(bg, outer)) {
        _backgrounds.add(outer);
        final paint = ui.Paint()..color = ui.Color(bg);
        if (rounded) {
          canvas.drawRRect(outerR, paint);
        } else {
          canvas.drawRect(outer, paint);
        }
      }
    }
    final sides = item.sides;
    double w(int k) {
      if (k >= sides.length) return 0;
      final s = sides[k];
      if (s.style == CssKeywords.none || s.style == CssKeywords.hidden) {
        return 0;
      }
      return s.width.isFinite && s.width > 0 ? s.width : 0;
    }

    final widths = [w(0), w(1), w(2), w(3)];
    if (widths.every((v) => v == 0)) return;
    if (rounded) {
      // O anel entre a caixa de borda e a de preenchimento (raios internos
      // reduzidos pelas larguras): os lados são recortados por ele.
      final inner = ui.Rect.fromLTRB(
        outer.left + widths[3],
        outer.top + widths[0],
        outer.right - widths[1],
        outer.bottom - widths[2],
      );
      canvas.clipRRect(outerR);
      if (inner.width > 0 && inner.height > 0) {
        ui.Radius shrink(double r, double wx, double wy) =>
            ui.Radius.elliptical(math.max(0, r - wx), math.max(0, r - wy));
        final innerR = ui.RRect.fromRectAndCorners(
          inner,
          topLeft: shrink(rTl, widths[3], widths[0]),
          topRight: shrink(rTr, widths[1], widths[0]),
          bottomRight: shrink(rBr, widths[1], widths[2]),
          bottomLeft: shrink(rBl, widths[3], widths[2]),
        );
        canvas.clipPath(
          ui.Path()
            ..fillType = ui.PathFillType.evenOdd
            ..addRRect(outerR)
            ..addRRect(innerR),
        );
      }
    }
    for (var k = 0; k < 4; k++) {
      if (widths[k] == 0) continue;
      final side = sides[k];
      final ref = side.styleRef;
      final color = ref >= 0 && ref < colors.length
          ? colors.borderColor(ref, k)
          : ctx.fallbackText;
      final paint = ui.Paint()..color = ui.Color(color);
      switch (side.style) {
        case CssKeywords.dashed || CssKeywords.dotted:
          _dashes(
            outer,
            widths,
            k,
            paint,
            dotted: side.style == CssKeywords.dotted,
          );
        case CssKeywords.doubleKeyword when widths[k] >= 3:
          canvas
            ..drawPath(_band(outer, widths, k, 0, 1 / 3), paint)
            ..drawPath(_band(outer, widths, k, 2 / 3, 1), paint);
        default:
          // `solid`; `groove`/`ridge`/`inset`/`outset` aproximados por
          // `solid`; `double` com menos de 3 px também.
          canvas.drawPath(_band(outer, widths, k, 0, 1), paint);
      }
    }
  }

  /// Trapézio do lado [k] entre as frações [a] e [b] da largura de cada
  /// lado, medidas de fora para dentro (cantos em meia-esquadria).
  static ui.Path _band(ui.Rect o, List<double> w, int k, double a, double b) {
    final (t, r, bo, l) = (w[0], w[1], w[2], w[3]);
    final path = ui.Path();
    switch (k) {
      case 0:
        path
          ..moveTo(o.left + a * l, o.top + a * t)
          ..lineTo(o.right - a * r, o.top + a * t)
          ..lineTo(o.right - b * r, o.top + b * t)
          ..lineTo(o.left + b * l, o.top + b * t);
      case 1:
        path
          ..moveTo(o.right - a * r, o.top + a * t)
          ..lineTo(o.right - a * r, o.bottom - a * bo)
          ..lineTo(o.right - b * r, o.bottom - b * bo)
          ..lineTo(o.right - b * r, o.top + b * t);
      case 2:
        path
          ..moveTo(o.right - a * r, o.bottom - a * bo)
          ..lineTo(o.left + a * l, o.bottom - a * bo)
          ..lineTo(o.left + b * l, o.bottom - b * bo)
          ..lineTo(o.right - b * r, o.bottom - b * bo);
      default:
        path
          ..moveTo(o.left + a * l, o.bottom - a * bo)
          ..lineTo(o.left + a * l, o.top + a * t)
          ..lineTo(o.left + b * l, o.top + b * t)
          ..lineTo(o.left + b * l, o.bottom - b * bo);
    }
    return path..close();
  }

  /// Traços (`dashed`: 2 × largura, intervalo de 1 ×) ou pontos (`dotted`:
  /// diâmetro = largura, a cada 2 ×) ao longo da linha média do lado [k],
  /// de canto a canto; o padrão recomeça em cada lado.
  void _dashes(
    ui.Rect o,
    List<double> w,
    int k,
    ui.Paint paint, {
    required bool dotted,
  }) {
    final width = w[k];
    final half = width / 2;
    final (ui.Offset from, ui.Offset to) = switch (k) {
      0 => (ui.Offset(o.left, o.top + half), ui.Offset(o.right, o.top + half)),
      1 => (
        ui.Offset(o.right - half, o.top),
        ui.Offset(o.right - half, o.bottom),
      ),
      2 => (
        ui.Offset(o.right, o.bottom - half),
        ui.Offset(o.left, o.bottom - half),
      ),
      _ => (
        ui.Offset(o.left + half, o.bottom),
        ui.Offset(o.left + half, o.top),
      ),
    };
    final length = (to - from).distance;
    if (length <= 0) return;
    final dir = (to - from) / length;
    if (dotted) {
      final step = 2 * width;
      for (var s = half; s <= length - half + 0.01; s += step) {
        canvas.drawCircle(from + dir * s, half, paint);
      }
      return;
    }
    final dash = 2 * width;
    final stroke = ui.Paint()
      ..color = paint.color
      ..strokeWidth = width
      ..style = ui.PaintingStyle.stroke;
    for (var s = 0.0; s < length; s += dash + width) {
      final e = math.min(length, s + dash);
      canvas.drawLine(from + dir * s, from + dir * e, stroke);
    }
  }

  // --------------------------------------------------------------- imagem

  /// A imagem na caixa de conteúdo, ajustada pelo `object-fit` e recortada
  /// pela caixa; sem imagem, o espaço reservado fica vazio (o fundo).
  void _image(ImageItem item) {
    final image = ctx.imageOf(item);
    if (image == null) return;
    final r = item.rect;
    final box = ui.Rect.fromLTWH(r.left, r.top, r.width, r.height);
    final iw = image.width.toDouble();
    final ih = image.height.toDouble();
    if (!box.isFinite || box.isEmpty || iw <= 0 || ih <= 0) return;
    final ui.Rect dst;
    if (item.objectFit == CssKeywords.fill) {
      dst = box;
    } else {
      final contain = math.min(box.width / iw, box.height / ih);
      final scale = switch (item.objectFit) {
        CssKeywords.cover => math.max(box.width / iw, box.height / ih),
        CssKeywords.none => 1.0,
        CssKeywords.scaleDown => math.min(1.0, contain),
        _ => contain,
      };
      dst = ui.Rect.fromCenter(
        center: box.center,
        width: iw * scale,
        height: ih * scale,
      );
    }
    canvas
      ..clipRect(box)
      ..drawImageRect(
        image,
        ui.Rect.fromLTWH(0, 0, iw, ih),
        dst,
        ui.Paint()..filterQuality = ui.FilterQuality.medium,
      );
  }
}
