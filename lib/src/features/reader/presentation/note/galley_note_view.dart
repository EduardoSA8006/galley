/// O conteúdo de uma nota de rodapé fora do leitor (SP7 7a, §8.5): o
/// fragmento da nota (sem o marcador e sem os links de volta), com a
/// formatação do livro, na largura que o app dá. O app escolhe o contêiner
/// (balão, folha que sobe de baixo), como no Kindle, no Apple Books e no
/// Kobo.
///
/// Mora em `reader/presentation/` (não em `reading/`, como diz o §8.1)
/// porque recebe o `GalleyController`: a regra `reading ↛ reader` impede.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/reader/presentation/reader_engine.dart';
import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/notes.dart'
    show textContentOf;
import 'package:galley/src/features/reading/presentation/marks_painter.dart'
    show drawnRangeOf;
import 'package:galley/src/features/reading/presentation/reader_note.dart';

/// The content of [note] from the book open in [controller].
///
/// The widget shows the note fragment (without its marker and back links) with
/// the book's formatting, at the width the app gives it. The app chooses the
/// container (a bubble, a bottom sheet).
///
/// - **Width:** that of the incoming constraints (if unbounded, the book page
///   width). The height is that of the content, so the widget sizes itself to
///   it; put it in a scrollable container if needed.
/// - **Layout:** the fragment is paginated in scroll mode (zero margins, the
///   given width, the book page height for `vh`) by a single-chapter paginator
///   that runs on the book's scheduler, in slices per frame like the pages. It
///   paints with the same page widget as the book pages, in the current theme.
/// - **[placeholder]** (default `SizedBox.shrink`) shows until the fragment is
///   ready, when no book is open, or when [controller] is disposed. A change of
///   theme, style or width keeps the old content until the new one is ready.
/// - **Links** inside the note (a note citing another, an external link) emit
///   the same events as the reader, with `fromNote: true`. Galley does not
///   navigate: the app decides. A tap outside a link is **consumed** by this
///   view and does not reach the app, so a `GestureDetector(onTap: ...)` around
///   the bubble does not fire. To dismiss the bubble, use a barrier behind it
///   (the usual popup pattern) or a raw pointer `Listener`.
/// - **Semantics:** one node labelled with the note text, in the book's
///   language, and one child per link (its tap action emits the same event).
/// - Leaving the tree, or changing [note] or [controller], releases the
///   previous note fragment in the worker.
/// - A [controller] that is already disposed is accepted without error: the
///   view does not listen to it and shows only the [placeholder].
class GalleyNoteView extends StatefulWidget {
  /// Shows [note] (from a `NoteTapped` event) from the book in [controller].
  const GalleyNoteView({
    super.key,
    required this.controller,
    required this.note,
    this.placeholder,
  });

  /// The controller of the book in which the note was tapped.
  final GalleyController controller;

  /// The note to show.
  final ReaderNote note;

  /// What to show while the content is not ready.
  final Widget? placeholder;

  @override
  State<GalleyNoteView> createState() => _GalleyNoteViewState();
}

/// O layout do fragmento numa largura: o paginador de um capítulo e as
/// faixas presas nele.
final class _NoteLayout {
  _NoteLayout(this.fragment, this.width, this.paginator);

  final NoteFragment fragment;
  final double width;
  final BookPaginator paginator;

  /// As faixas, na ordem, e o dono da retenção de cada uma.
  final List<PageContent> pages = [];
  final List<Object> owners = [];
  final List<double> heights = [];

  /// O passo do paginador disse `complete`.
  bool stepped = false;

  /// As faixas estão todas presas.
  bool complete = false;
  bool _disposed = false;

  double get extent => heights.fold(0, (a, b) => a + b);

  /// O que o conteúdo ocupa na faixa contínua (coordenadas da nota): do
  /// topo da primeira linha, imagem ou caixa ao fim da última — as margens
  /// de fora da nota (a do `<p>`, a do `aside`) ficam de fora: o espaço em
  /// volta é do contêiner do app. Calculado quando as faixas estão presas.
  double top = 0;
  double bottom = 0;

  /// Altura do conteúdo.
  double get height => math.max(0, bottom - top);

  /// Calcula [top] e [bottom] pelas faixas.
  void measure() {
    var first = double.infinity;
    var last = double.negativeInfinity;
    var offset = 0.0;
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      final h = heights[i];
      void add(double a, double b) {
        final from = a.clamp(0.0, h);
        final to = b.clamp(0.0, h);
        if (to <= from) return;
        first = math.min(first, offset + from);
        last = math.max(last, offset + to);
      }

      for (final item in page.items) {
        switch (item) {
          case TextLinesItem(:final paragraph, :final firstLine, :final dy):
            if (paragraph < 0 || paragraph >= page.paragraphs.length) break;
            final p = page.paragraphs[paragraph];
            for (var l = 0; l < item.lineCount; l++) {
              final line = p.lineAt(firstLine + l);
              add(dy + line.top, dy + line.top + line.height);
            }
          case ImageItem(:final rect) || BoxDecorationItem(:final rect):
            add(rect.top, rect.bottom);
          case ListMarkerItem() || TableRegionItem():
            break;
        }
      }
      offset += h;
    }
    if (first > last) {
      top = bottom = 0;
    } else {
      top = first;
      bottom = last;
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final o in owners) {
      paginator.retain(o, null);
    }
    paginator.dispose();
  }
}

/// O que está na tela: as faixas montadas de um layout, num tema.
final class _NoteShown {
  _NoteShown(this.layout, this.snapshots, this.context, this.colorGeneration);

  final _NoteLayout layout;
  final List<PageSnapshot> snapshots;
  final PagePaintContext context;

  /// A geração de cor da loja do livro com que as cores foram lidas.
  final int colorGeneration;

  void disposeParagraphs() {
    for (final s in snapshots) {
      s.paragraphs.dispose();
    }
  }
}

/// Um trabalho de montagem nas fatias do agendador: pagina o fragmento
/// (se o layout não serve), lê a paleta e monta os parágrafos de pintura.
final class _NoteJob {
  _NoteJob({
    required this.kit,
    required this.layout,
    required this.context,
    required this.serial,
    required this.onDone,
  });

  final NoteLayoutKit kit;
  final _NoteLayout layout;
  final PagePaintContext context;
  final int serial;
  final void Function(_NoteJob job, List<PageSnapshot> snapshots) onDone;

  bool cancelled = false;
  ChapterColors? _colors;
  int _colorGeneration = 0;
  final List<PageSnapshot> _snapshots = [];
  PagePaintParagraphsBuilder? _builder;

  int get colorGeneration => _colorGeneration;

  /// Uma fatia de até [budget] µs; `true` enquanto falta trabalho.
  Future<bool> slice(int budget) async {
    if (cancelled) return false;
    final clock = kit.clock;
    final start = clock.elapsedMicros;
    int left() => math.max(1, budget - (clock.elapsedMicros - start));
    try {
      while (!cancelled) {
        final more = await _advance(left());
        if (cancelled) return false;
        if (!more) {
          onDone(this, List.of(_snapshots));
          _snapshots.clear();
          return false;
        }
        if (clock.elapsedMicros - start >= budget) return true;
      }
    } on Object catch (e) {
      // A nota fica no que estava (ou no `placeholder`); nada lança.
      cancel();
      try {
        kit.sink.report(
          Diagnostic(
            severity: DiagnosticSeverity.error,
            code: DiagnosticCodes.readerLayoutFailed,
            message: 'Failed to lay out the note: $e',
          ),
        );
      } on Object {
        // Reportar não derruba a nota.
      }
    }
    return false;
  }

  /// Um passo; `false` quando tudo está pronto.
  Future<bool> _advance(int budget) async {
    final layout = this.layout;
    final paginator = layout.paginator;
    if (!layout.complete) {
      if (!layout.stepped) {
        final step = await paginator.step(
          target: const DocumentPosition(0, 0, 0),
          budgetMicros: budget,
        );
        if (step == LayoutStep.complete) layout.stepped = true;
        return true;
      }
      final n = layout.pages.length;
      if (n < paginator.index.length) {
        final page =
            paginator.pageIfReady(n) ??
            await paginator.preparePage(n, budgetMicros: budget);
        if (cancelled || page == null) return true;
        final owner = Object();
        paginator.retain(owner, page);
        layout.owners.add(owner);
        layout.pages.add(page);
        layout.heights.add(paginator.scrollStripHeightOf(n));
        return true;
      }
      layout
        ..measure()
        ..complete = true;
    }
    if (_colors == null) {
      _colors = await _palette();
      return true;
    }
    final i = _snapshots.length;
    if (i >= layout.pages.length) return false;
    final page = layout.pages[i];
    final builder = _builder ??= PagePaintParagraphsBuilder(
      page,
      _colors!,
      fallbackText: context.fallbackText,
      factory: kit.paintFactory,
      clock: kit.clock,
      continuous: true,
    );
    if (!builder.done) builder.step(budget);
    if (!builder.done) return true;
    _builder = null;
    _snapshots.add(
      PageSnapshot(
        key: PageKey(layout.fragment.target.spineIndex, i, serial),
        colorGeneration: serial,
        content: page,
        colors: _colors!,
        paragraphs: builder.result,
        pageSize: ui.Size(layout.width, layout.heights[i]),
        paintContext: context,
      ),
    );
    return true;
  }

  /// A paleta do fragmento no tema atual: a que veio com ele até a
  /// primeira troca de tema do livro; depois, pedida ao worker pela época
  /// do fragmento (falhou: a que veio com ele).
  Future<ChapterColors> _palette() async {
    final input = layout.fragment.input;
    final own = input.colors ?? ChapterColors.empty();
    _colorGeneration = kit.colorGeneration;
    if (_colorGeneration == 0) return own;
    try {
      return await kit.source.colors(
        layout.fragment.target.spineIndex,
        input.styleEpoch,
      );
    } on Object {
      return own;
    }
  }

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    _builder?.dispose();
    _builder = null;
    for (final s in _snapshots) {
      s.paragraphs.dispose();
    }
    _snapshots.clear();
  }
}

class _GalleyNoteViewState extends State<GalleyNoteView> {
  static int _serials = 0;

  ReaderEngine? _engine;
  NoteLayoutKit? _kit;
  ReaderSession? _session;

  /// O pedido do fragmento em andamento.
  int _loadToken = 0;
  bool _loading = false;

  /// O último pedido do fragmento não trouxe nota (a chamada não leva mais
  /// a uma, ou o worker falhou): não pede de novo até a nota, o controller
  /// ou o livro mudar.
  bool _gaveUp = false;

  _NoteJob? _job;
  _NoteShown? _shown;

  /// O que saiu da tela no último quadro (liberado na próxima troca).
  _NoteShown? _retired;
  final List<_NoteLayout> _retiredLayouts = [];

  PagePictureCache? _pictures;
  bool _rebuildQueued = false;

  /// O texto de leitura do capítulo da nota foi pedido (links).
  int? _readingAsked;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(GalleyNoteView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controllerChanged = !identical(
      oldWidget.controller,
      widget.controller,
    );
    if (controllerChanged || oldWidget.note != widget.note) {
      // A nota antiga é do controller antigo: é no cache dele que ela está.
      _release(oldWidget.controller, oldWidget.note);
      _reset();
      if (controllerChanged) {
        _unlisten();
        _listen();
      }
    }
  }

  @override
  void dispose() {
    // Primeiro sai dos avisos: liberar a nota avisa o cache de notas.
    _unlisten();
    _release(widget.controller, widget.note);
    _reset();
    _disposeRetired();
    _pictures?.dispose();
    _pictures = null;
    super.dispose();
  }

  /// Ouve o motor do controller; um controller já descartado não avisa
  /// mais nada (a vista fica no `placeholder`).
  void _listen() {
    if (readerControllerDisposed(widget.controller)) return;
    final engine = _engine = readerEngineOf(widget.controller);
    engine.addListener(_onChange);
  }

  void _unlisten() {
    _engine?.removeListener(_onChange);
    _engine = null;
    _session?.notesChanged.removeListener(_onChange);
    _session = null;
  }

  /// Libera o fragmento de [note] na sessão do livro aberto em
  /// [controller].
  static void _release(GalleyController controller, ReaderNote note) {
    try {
      readerNoteKitOf(controller)?.session.releaseNote(note);
    } on Object {
      // Liberar não derruba a vista.
    }
  }

  /// Larga tudo da nota atual (trabalho, layout, tela).
  void _reset() {
    _loadToken++;
    _loading = false;
    _gaveUp = false;
    _readingAsked = null;
    _job?.cancel();
    final jobLayout = _job?.layout;
    _job = null;
    if (jobLayout != null && !identical(jobLayout, _shown?.layout)) {
      jobLayout.dispose();
    }
    final shown = _shown;
    _shown = null;
    if (shown != null) _retire(shown);
  }

  void _retire(_NoteShown shown) {
    _disposeRetired();
    _retired = shown;
    _retiredLayouts.add(shown.layout);
  }

  void _disposeRetired() {
    _retired?.disposeParagraphs();
    _retired = null;
    for (final l in _retiredLayouts) {
      if (!identical(l, _shown?.layout) && !identical(l, _job?.layout)) {
        l.dispose();
      }
    }
    _retiredLayouts.clear();
  }

  /// O livro, o tema ou o cache de notas mudou (talvez no meio do `build`
  /// de outro widget ou do descarte da árvore: reconstrói depois do
  /// quadro).
  void _onChange() {
    if (!mounted) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      if (_rebuildQueued) return;
      _rebuildQueued = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _rebuildQueued = false;
        _onChange();
      });
      SchedulerBinding.instance.scheduleFrame();
      return;
    }
    setState(() {});
  }

  /// Confere o livro, o fragmento, a largura e o tema e começa o trabalho
  /// que falta. Chamado no `build` (só agenda; nada é medido aqui).
  void _sync(double width) {
    final kit = readerNoteKitOf(widget.controller);
    if (!identical(kit, _kit)) {
      // Livro trocado, fechado ou controller descartado.
      _session?.notesChanged.removeListener(_onChange);
      _session = null;
      _reset();
      _kit = kit;
      _pictures?.dispose();
      _pictures = null;
      if (kit != null) {
        _session = kit.session..notesChanged.addListener(_onChange);
        _pictures = PagePictureCache(sink: kit.sink);
      }
    }
    if (kit == null) return;
    final fragment = kit.session.noteFragmentOf(widget.note);
    if (fragment == null) {
      _load(kit);
      return;
    }
    _askReading(kit, fragment.target.spineIndex);
    final context = _engine?.paintContext;
    if (context == null) return;
    final job = _job;
    if (job != null && !job.cancelled) {
      if (_serves(job.layout, fragment, width) &&
          identical(job.context, context)) {
        return;
      }
    }
    final shown = _shown;
    if (shown != null &&
        _serves(shown.layout, fragment, width) &&
        identical(shown.context, context) &&
        (shown.colorGeneration == kit.colorGeneration ||
            kit.colorGeneration == 0)) {
      _cancelJob();
      return;
    }
    _start(kit, fragment, width, context);
  }

  static bool _serves(_NoteLayout l, NoteFragment f, double width) =>
      identical(l.fragment, f) && l.width == width;

  void _cancelJob() {
    final job = _job;
    if (job == null) return;
    job.cancel();
    _job = null;
    if (!identical(job.layout, _shown?.layout)) job.layout.dispose();
  }

  void _start(
    NoteLayoutKit kit,
    NoteFragment fragment,
    double width,
    PagePaintContext context,
  ) {
    final previous = _job;
    final shown = _shown;
    // O layout na tela serve (só o tema mudou): monta de novo só a pintura.
    _NoteLayout? layout;
    if (shown != null && _serves(shown.layout, fragment, width)) {
      layout = shown.layout;
    } else if (previous != null && _serves(previous.layout, fragment, width)) {
      layout = previous.layout;
    }
    previous?.cancel();
    if (previous != null &&
        !identical(previous.layout, layout) &&
        !identical(previous.layout, shown?.layout)) {
      previous.layout.dispose();
    }
    layout ??= _NoteLayout(
      fragment,
      width,
      kit.paginatorFor(fragment, _configFor(kit, width)),
    );
    final job = _job = _NoteJob(
      kit: kit,
      layout: layout,
      context: context,
      serial: ++_serials,
      onDone: _onJobDone,
    );
    kit.scheduler.addUrgentWork(job.slice);
  }

  /// Rolagem, margens 0, a largura dada; a altura da página do livro.
  static LayoutConfig _configFor(NoteLayoutKit kit, double width) {
    final book = kit.config;
    return LayoutConfig(
      viewportWidth: width,
      viewportHeight: book.pageHeight,
      mode: ReadingMode.scroll,
      margins: const PageInsets.all(0),
      fonts: book.fonts,
    );
  }

  void _onJobDone(_NoteJob job, List<PageSnapshot> snapshots) {
    if (!mounted || !identical(job, _job)) {
      for (final s in snapshots) {
        s.paragraphs.dispose();
      }
      return;
    }
    _job = null;
    final old = _shown;
    _shown = _NoteShown(
      job.layout,
      snapshots,
      job.context,
      job.colorGeneration,
    );
    if (old != null) _retire(old);
    _onChange();
  }

  /// Pede o fragmento de novo (saiu do cache da sessão: troca de estilo,
  /// LRU); o conteúdo antigo fica até o novo ficar pronto.
  void _load(NoteLayoutKit kit) {
    if (_loading || _gaveUp) return;
    _loading = true;
    final token = ++_loadToken;
    final note = widget.note;
    final session = kit.session;
    unawaited(
      session.loadNote(note).then<void>((fragment) {
        if (token != _loadToken) {
          // Pedido superado (outra nota, outro livro, vista fora da árvore):
          // o fragmento que ele guardou não é de ninguém.
          final current =
              mounted &&
              widget.note == note &&
              identical(_kit?.session, session);
          if (fragment != null && !current) session.releaseNote(note);
          return;
        }
        _loading = false;
        if (fragment == null) _gaveUp = true;
        _onChange();
      }, onError: (Object _) {}),
    );
  }

  /// Pede o texto de leitura do capítulo da nota (a tabela de links).
  void _askReading(NoteLayoutKit kit, int spine) {
    if (_readingAsked == spine) return;
    _readingAsked = spine;
    if (kit.readings.peek(spine) != null) return;
    unawaited(
      kit.readings
          .get(spine)
          .then<void>((_) => _onChange(), onError: (Object _) {}),
    );
  }

  // ------------------------------------------------------------- toque

  /// O link sob [local] (coordenadas da nota), ou `null`.
  (int, LinkEntry)? _linkAt(Offset local) {
    final shown = _shown;
    final kit = _kit;
    if (shown == null || kit == null) return null;
    final spine = shown.layout.fragment.target.spineIndex;
    final links = kit.readings.peek(spine)?.links;
    if (links == null) return null;
    local = local.translate(0, shown.layout.top);
    var top = 0.0;
    for (final s in shown.snapshots) {
      final h = s.pageSize.height;
      if (local.dy >= top && local.dy < top + h) {
        final point = local - Offset(0, top);
        final geometry = pageGeometryOf(s.content);
        final p = geometry.positionAt(point);
        if (p == null) return null;
        final entry = links.linkAt(p.node);
        if (entry == null) return null;
        final rects = geometry.rectsFor(
          DocumentPosition(0, entry.element, 0),
          DocumentPosition(0, entry.subtreeEnd, 0),
        );
        if (!rects.any((r) => r.contains(point))) return null;
        return (spine, entry);
      }
      top += h;
    }
    return null;
  }

  void _onTapUp(TapUpDetails details) {
    final hit = _linkAt(details.localPosition);
    final kit = _kit;
    if (hit == null || kit == null) return;
    kit.session
      ..reportInteraction(InteractionKind.tap)
      ..tapNoteLink(hit.$1, hit.$2);
  }

  // --------------------------------------------------------- semântica

  /// O texto da nota (as faixas em ordem) e a direção dominante.
  (String, TextDirection) _semanticsOf(_NoteShown shown) {
    final texts = <String>[];
    var direction = TextDirection.ltr;
    var first = true;
    for (final s in shown.snapshots) {
      final data = pageSemanticsDataOf(s.content);
      if (data == null || data.text.isEmpty) continue;
      texts.add(data.text);
      if (first) direction = data.textDirection;
      first = false;
    }
    return (texts.join('\n'), direction);
  }

  /// Os links de cada faixa: rótulo, caixa (coordenadas da nota) e ação.
  List<Widget> _linkNodes(_NoteShown shown, Locale? locale) {
    final kit = _kit;
    if (kit == null) return const [];
    final spine = shown.layout.fragment.target.spineIndex;
    final links = kit.readings.peek(spine)?.links;
    if (links == null || links.entries.isEmpty) return const [];
    final tree = shown.layout.fragment.input.document.tree;
    final out = <Widget>[];
    var top = 0.0;
    for (final s in shown.snapshots) {
      final range = drawnRangeOf(s.content);
      if (range != null) {
        final geometry = pageGeometryOf(s.content);
        for (final entry in links.entries) {
          if (entry.subtreeEnd <= range.start.node ||
              entry.element > range.end.node) {
            continue;
          }
          final rects = geometry.rectsFor(
            DocumentPosition(0, entry.element, 0),
            DocumentPosition(0, entry.subtreeEnd, 0),
          );
          if (rects.isEmpty) continue;
          final label = _linkLabel(tree, entry);
          if (label.isEmpty) continue;
          final rect = rects
              .reduce((a, b) => a.expandToInclude(b))
              .shift(Offset(0, top - shown.layout.top));
          out.add(
            Positioned.fromRect(
              rect: rect,
              child: Semantics(
                container: true,
                link: true,
                linkUrl: entry.kind == LinkKind.external
                    ? entry.external
                    : null,
                attributedLabel: attributedInLocale(label, locale),
                onTap: () {
                  kit.session
                    ..reportInteraction(InteractionKind.accessibility)
                    ..tapNoteLink(spine, entry);
                },
                child: const SizedBox.expand(),
              ),
            ),
          );
        }
      }
      top += s.pageSize.height;
    }
    return out;
  }

  /// O texto do link; sem texto (só imagem), os `alt` das imagens dele.
  static String _linkLabel(DocumentTree tree, LinkEntry entry) {
    final text = textContentOf(tree, entry.element).trim();
    if (text.isNotEmpty) return text;
    final alts = <String>[];
    for (var n = entry.element + 1; n < entry.subtreeEnd; n++) {
      if (tree.kindOf(n) != NodeKind.element) continue;
      if (tree.localNameOf(n) != 'img') continue;
      final alt = tree.attribute(n, Namespaces.none, 'alt')?.trim();
      if (alt != null && alt.isNotEmpty) alts.add(alt);
    }
    return alts.join(' ');
  }

  // -------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final engine = _engine;
      var width = constraints.maxWidth;
      if (!width.isFinite) {
        width = engine?.shownLayoutConfig?.pageWidth ?? 0;
      }
      _sync(width);
      final shown = _shown;
      final kit = _kit;
      final pictures = _pictures;
      if (shown == null || kit == null || pictures == null || engine == null) {
        return widget.placeholder ?? const SizedBox.shrink();
      }
      final locale = localeOfLanguageTag(kit.bookLanguage);
      final (text, direction) = _semanticsOf(shown);
      final layout = shown.layout;
      return Semantics(
        container: true,
        explicitChildNodes: true,
        textDirection: direction,
        attributedLabel: attributedInLocale(text, locale),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapUp: _onTapUp,
          child: SizedBox(
            width: layout.width,
            height: layout.height,
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                Positioned(
                  left: 0,
                  top: -layout.top,
                  width: layout.width,
                  height: layout.extent,
                  child: ExcludeSemantics(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final s in shown.snapshots)
                          SizedBox(
                            width: layout.width,
                            height: s.pageSize.height,
                            child: GalleyPage(
                              snapshot: s,
                              pictures: pictures,
                              images: kit.images,
                              paint: shown.context,
                              language: kit.bookLanguage,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                ..._linkNodes(shown, locale),
              ],
            ),
          ),
        ),
      );
    },
  );
}
