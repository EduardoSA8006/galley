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

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/fragment/fragment_job.dart';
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

  FragmentJob? _job;
  FragmentShown? _shown;

  /// O que saiu da tela no último quadro (liberado na próxima troca).
  FragmentShown? _retired;
  final List<FragmentLayout> _retiredLayouts = [];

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

  void _retire(FragmentShown shown) {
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

  static bool _serves(FragmentLayout l, NoteFragment f, double width) =>
      identical(l.input, f.input) && l.width == width;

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
    FragmentLayout? layout;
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
    layout ??= FragmentLayout(
      fragment.input,
      fragment.target.spineIndex,
      width,
      kit.paginatorFor(
        fragment.input,
        fragment.target.spineIndex,
        _configFor(kit, width),
      ),
    );
    final job = _job = FragmentJob(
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

  void _onJobDone(FragmentJob job, List<PageSnapshot> snapshots) {
    if (!mounted || !identical(job, _job)) {
      for (final s in snapshots) {
        s.paragraphs.dispose();
      }
      return;
    }
    _job = null;
    final old = _shown;
    _shown = FragmentShown(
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
    final spine = shown.layout.spine;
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
  (String, TextDirection) _semanticsOf(FragmentShown shown) {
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
  List<Widget> _linkNodes(FragmentShown shown, Locale? locale) {
    final kit = _kit;
    if (kit == null) return const [];
    final spine = shown.layout.spine;
    final links = kit.readings.peek(spine)?.links;
    if (links == null || links.entries.isEmpty) return const [];
    final tree = shown.layout.input.document.tree;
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
