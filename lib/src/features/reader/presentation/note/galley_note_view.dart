/// O conteúdo de uma nota de rodapé fora do leitor (SP7 7a, §8.5): o
/// fragmento da nota (sem o marcador e sem os links de volta), com a
/// formatação do livro, na largura que o app dá. O app escolhe o contêiner
/// (balão, folha que sobe de baixo), como no Kindle, no Apple Books e no
/// Kobo.
///
/// Mora em `reader/presentation/` (não em `reading/`, como diz o §8.1)
/// porque recebe o `GalleyController`: a regra `reading ↛ reader` impede.
library;

import 'package:flutter/widgets.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart'
    show InteractionKind;
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart'
    show LongPressTarget;
import 'package:galley/src/features/reader/presentation/fragment/fragment_view.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart'
    show LinkLongPressed;
import 'package:galley/src/features/reading/domain/chapter_links.dart';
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
///   navigate: the app decides. With `LongPressTarget.link` in
///   [longPressTargets], a long press on a link emits [LinkLongPressed]. A tap
///   outside a link is **consumed** by this view and does not reach the app, so
///   a `GestureDetector(onTap: ...)` around the bubble does not fire. To dismiss
///   the bubble, use a barrier behind it (the usual popup pattern) or a raw
///   pointer `Listener`.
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
    this.longPressTargets = const {},
  });

  /// The controller of the book in which the note was tapped.
  final GalleyController controller;

  /// The note to show.
  final ReaderNote note;

  /// What to show while the content is not ready.
  final Widget? placeholder;

  /// Content of the note that answers a long press with a [LinkLongPressed],
  /// with `fromNote: true` and its rectangle in the coordinates of this widget.
  /// Empty by default. A screen reader can also long press these links.
  ///
  /// Nothing is emitted with two fingers on the note, or if the note moves on
  /// the screen under the finger.
  final Set<LongPressTarget> longPressTargets;

  @override
  State<GalleyNoteView> createState() => _GalleyNoteViewState();
}

class _GalleyNoteViewState extends State<GalleyNoteView> {
  late _NoteSource _source = _NoteSource(widget.note);

  @override
  void didUpdateWidget(GalleyNoteView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.note != widget.note) _source = _NoteSource(widget.note);
  }

  @override
  Widget build(BuildContext context) => FragmentView(
    controller: widget.controller,
    source: _source,
    placeholder: (_) => widget.placeholder ?? const SizedBox.shrink(),
    longPressTargets: widget.longPressTargets,
  );
}

/// O fragmento de [note], guardado no cache de notas da sessão do livro, na
/// largura que o app dá.
final class _NoteSource implements FragmentSource {
  _NoteSource(this.note) : spine = note.target.spineIndex;

  final ReaderNote note;

  @override
  Object get identity => note;

  /// O do fragmento, que manda sobre o `target` que o app guardou.
  @override
  int spine;

  @override
  ChapterInput? cached(NoteLayoutKit kit) {
    final fragment = kit.session.noteFragmentOf(note);
    if (fragment == null) return null;
    spine = fragment.target.spineIndex;
    return fragment.input;
  }

  @override
  Future<ChapterInput?> load(NoteLayoutKit kit) async =>
      (await kit.session.loadNote(note))?.input;

  @override
  void release(NoteLayoutKit kit) => kit.session.releaseNote(note);

  /// Rolagem, margens 0, a largura dada (sem limite, a da página do livro) e
  /// a altura da página do livro.
  @override
  LayoutConfig configFor(
    NoteLayoutKit kit,
    BoxConstraints constraints,
    ChapterInput input,
  ) {
    final book = kit.config;
    final width = constraints.maxWidth;
    return LayoutConfig(
      viewportWidth: width.isFinite ? width : book.pageWidth,
      viewportHeight: book.pageHeight,
      mode: ReadingMode.scroll,
      margins: const PageInsets.all(0),
      fonts: book.fonts,
    );
  }

  @override
  void onLink(NoteLayoutKit kit, int spine, LinkEntry entry) =>
      kit.session.tapNoteLink(spine, entry);

  @override
  void onLinkLongPress(
    NoteLayoutKit kit,
    int spine,
    LinkEntry entry, {
    required String text,
    required Rect? Function() anchorRect,
    required InteractionKind via,
  }) => kit.session.longPressLink(
    spine,
    entry,
    text: text,
    anchorRect: anchorRect,
    via: via,
    fromNote: true,
  );
}
