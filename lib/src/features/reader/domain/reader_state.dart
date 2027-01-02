/// The observable state of the reader: status, position, chapter, display
/// page number, progress, and the page and interaction event types.
library;

import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/container/domain/models/spine.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:meta/meta.dart';

/// How long a navigation request (or a repagination) may take before the
/// state reports `isRepaginating`.
const Duration kRepaginatingDelay = Duration(milliseconds: 300);

/// The reader's status.
///
/// This type is `sealed`, and subtypes may be added in a minor release. A
/// `switch` that lists every subtype stops compiling when one is added:
/// handle the subtypes you need and end with `case _`.
@immutable
sealed class ReaderStatus {
  const ReaderStatus();
}

/// No book is open.
final class ReaderIdle extends ReaderStatus {
  /// Creates the status.
  const ReaderIdle();

  @override
  bool operator ==(Object other) => other is ReaderIdle;

  @override
  int get hashCode => (ReaderIdle).hashCode;

  @override
  String toString() => 'ReaderIdle()';
}

/// A book is opening and the first page is not ready yet.
final class ReaderOpening extends ReaderStatus {
  /// Creates the status.
  const ReaderOpening();

  @override
  bool operator ==(Object other) => other is ReaderOpening;

  @override
  int get hashCode => (ReaderOpening).hashCode;

  @override
  String toString() => 'ReaderOpening()';
}

/// The current page is on screen.
final class ReaderReady extends ReaderStatus {
  /// Creates the status.
  const ReaderReady();

  @override
  bool operator ==(Object other) => other is ReaderReady;

  @override
  int get hashCode => (ReaderReady).hashCode;

  @override
  String toString() => 'ReaderReady()';
}

/// The book could not be opened, or the reader cannot continue.
final class ReaderFailed extends ReaderStatus {
  /// Creates the status with the [error] that caused it.
  const ReaderFailed(this.error);

  /// The cause.
  final GalleyException error;

  @override
  bool operator ==(Object other) =>
      other is ReaderFailed && identical(other.error, error);

  @override
  int get hashCode => identityHashCode(error);

  @override
  String toString() => 'ReaderFailed($error)';
}

/// Where a page change came from.
///
/// New values can be added in a minor version: end a `switch` with `case _`.
enum PageChangeOrigin {
  /// The user's drag, edge tap or scroll.
  gesture,

  /// A call from the app (`next`, `goTo`, ...) or an open without a saved
  /// position.
  program,

  /// An accessibility action (screen reader).
  accessibility,

  /// An open that restores a saved position.
  restore,

  /// Following the spoken text (`showSpoken`).
  speech,
}

/// The kind of reading activity in a [ReaderInteraction].
///
/// New values can be added in a minor version: end a `switch` with `case _`.
enum InteractionKind {
  /// A tap. A button on the app's own screen counts as a tap.
  tap,

  /// A drag.
  drag,

  /// A scroll.
  scroll,

  /// An accessibility action.
  accessibility,

  /// A text selection (long press, handle adjustment).
  select,

  /// Speech: a `showSpoken` call, or speech the app reports.
  speech,

  /// A key: keyboard, volume buttons, remote control or page-turn pedal,
  /// reported by the app.
  key,
}

/// The chapter of the current position.
@immutable
final class ReaderChapter {
  /// Creates the chapter.
  const ReaderChapter({
    required this.spineIndex,
    required this.item,
    this.tocEntry,
  });

  /// Index in the spine.
  final int spineIndex;

  /// The spine item.
  final SpineItem item;

  /// The table-of-contents entry the place belongs to: one of the instances in
  /// `book.navigation.toc`. Or `null`: before the first entry of the book, in a
  /// book without a table of contents, and while the place of the entries of
  /// that file is not known yet: from `GalleyController.chapterOf`, and in
  /// [ReaderState.chapter] while the book opens, before the first page.
  ///
  /// It changes inside a file with several entries, and a file with none keeps
  /// the last entry of an earlier file, so its `path` can differ from that of
  /// [item]. Compare [spineIndex] to know whether the file changed.
  final NavPoint? tocEntry;

  @override
  bool operator ==(Object other) =>
      other is ReaderChapter &&
      other.spineIndex == spineIndex &&
      identical(other.item, item) &&
      identical(other.tocEntry, tocEntry);

  @override
  int get hashCode => Object.hash(
    spineIndex,
    identityHashCode(item),
    identityHashCode(tocEntry),
  );

  @override
  String toString() => 'ReaderChapter($spineIndex)';
}

/// The immutable state of the reader.
///
/// This is a `final class`; the `sealed` types are [ReaderStatus] and
/// `ReaderEvent`.
///
/// - [position]: the start of the page (or view) on screen, always with an
///   `href` (in scroll mode, the top of the viewport). It is for display.
/// - [resumePosition]: the place to resume reading: the requested position until
///   the user moves, then the start of the page (scroll: the top of the
///   screen); it stays put across repagination. Save `resumePosition` to
///   resume reading (when `PositionSettled` is emitted, and on pause);
///   `position` is for display.
/// - [resumeAlignment]: in scroll mode, the height on the screen asked for the
///   line of [resumePosition]. Save both together.
/// - [page]: the page number to display, 1-based ("page X of Y");
///   [pageIsEstimate] is `!layoutComplete`.
/// - [pagesLeftInChapter]: pages before the next table-of-contents entry;
///   exact, or `null` while it is not known.
/// - [progress]: from 0 to 1 across the book; an estimate while
///   [pageIsEstimate].
@immutable
final class ReaderState {
  /// Creates the state.
  const ReaderState({
    this.status = const ReaderIdle(),
    this.position,
    this.resumePosition,
    this.resumeAlignment = 0,
    this.chapter,
    this.page,
    this.estimatedTotalPages = 0,
    this.pageIsEstimate = true,
    this.progress = 0,
    this.pagesLeftInChapter,
    this.isFirstPage = false,
    this.isLastPage = false,
    this.layoutComplete = false,
    this.isRepaginating = false,
  });

  /// The state before any book is opened.
  static const ReaderState initial = ReaderState();

  /// The reader's status.
  final ReaderStatus status;

  /// The start of the page (or view) on screen, with an `href`; in scroll
  /// mode, the top of the viewport. After a jump near the end of the book in
  /// scroll mode it comes before [resumePosition]: the book ends, and the
  /// requested position cannot reach the top. `null` without a book.
  final DocumentPosition? position;

  /// The position to save to resume reading here (with an `href`): the
  /// position requested on open or `goTo` until the user moves, then the
  /// start of the page (scroll: the top of the viewport). It is the requested
  /// position even where it cannot reach the top of the viewport, near the
  /// end of the book. Stays put across repaginations. `null` without a book.
  final DocumentPosition? resumePosition;

  /// Where the line of [resumePosition] was asked to be on the screen in
  /// `ReadingMode.scroll`: 0 is the top and 1 the bottom.
  ///
  /// It is the `alignment`, limited to that range, of the `open`, `goTo` or
  /// `showSearchHit` that led there, even where the line could not land at that
  /// height, and goes back to 0 when the reader moves. The paged modes ignore
  /// it, but keep it until then. Save it with [resumePosition], and pass both
  /// to `GalleyController.open` to get the line back at the same height.
  final double resumeAlignment;

  /// The chapter on screen.
  ///
  /// Its [ReaderChapter.tocEntry] is, in paged modes, the first entry that
  /// starts on the page (or on either page of a spread) or, when none does, the
  /// last one passed. In scroll mode it is the last one that reached the top of
  /// the screen. After `GalleyController.goToTocEntry` it is the entry asked
  /// for, until the reader moves.
  ///
  /// `GalleyController.chapterOf(position!)` is the chapter of the exact text at
  /// the top: the previous one when a chapter starts further down the page.
  final ReaderChapter? chapter;

  /// The 1-based number of the page on screen, for display; `null` when
  /// there is no page.
  final int? page;

  /// The total number of pages to display (an estimate until
  /// [layoutComplete]).
  final int estimatedTotalPages;

  /// Whether [page] and [estimatedTotalPages] are still estimates.
  final bool pageIsEstimate;

  /// Reading progress, from 0 to 1, at the start of the page on screen (in
  /// scroll mode, the top of the viewport), so it does not reach 1 at the end
  /// of the book: use `BookEndReached` to know the reader got there.
  ///
  /// Until the page estimate of the whole book arrives, soon after opening, it
  /// only counts the chapters already laid out: it can read 0 at the start of
  /// a chapter in the middle of the book, and be far from the right value
  /// inside it. Do not
  /// store it then. `GalleyController.progressOf(position!)` returns `null`
  /// until the estimate is there, and this same value after it.
  final double progress;

  /// Pages between the current view and the page where the next entry of the
  /// table of contents starts, whatever its level: 0 means that an entry starts
  /// on the next page, or that the book ends.
  ///
  /// It can go past the end of the file, when the next one has no entry, and
  /// the last entry counts to the end of the book. In a book without a table
  /// of contents, it counts to the end of the file. In spread mode it counts
  /// pages, not views. In scroll mode it counts screens, from the last one in
  /// view, and is 0 when the next entry is already on screen. Side by side, in
  /// the cells of a table, the next entry there is the next one in the text,
  /// even if one further on shows up first.
  ///
  /// It is never an estimate: it is `null` while any of those pages is not
  /// known, which for the last entry means until the rest of the book is laid
  /// out. While [isRepaginating], or if the reader fails, it stays the one of
  /// the page on screen; in scroll mode it does not follow the reader during
  /// that wait, and is `null` after scrolling into another chapter.
  final int? pagesLeftInChapter;

  /// Whether there is no previous view.
  final bool isFirstPage;

  /// Whether there is no next view. In scroll mode it can be `true` with text
  /// still to scroll (the last screenful only has to show): to mark a book as
  /// finished, use `BookEndReached`.
  final bool isLastPage;

  /// Whether the whole book has been laid out.
  final bool layoutComplete;

  /// Whether the requested page (or the repagination) has taken longer than
  /// about 300 ms; the current page stays on screen.
  final bool isRepaginating;

  /// Returns a copy with the given fields replaced; the `clearX` flags reset
  /// nullable fields to `null`. `clearResumePosition` also resets
  /// [resumeAlignment] to 0.
  ReaderState copyWith({
    ReaderStatus? status,
    DocumentPosition? position,
    bool clearPosition = false,
    DocumentPosition? resumePosition,
    bool clearResumePosition = false,
    double? resumeAlignment,
    ReaderChapter? chapter,
    bool clearChapter = false,
    int? page,
    bool clearPage = false,
    int? estimatedTotalPages,
    bool? pageIsEstimate,
    double? progress,
    int? pagesLeftInChapter,
    bool clearPagesLeftInChapter = false,
    bool? isFirstPage,
    bool? isLastPage,
    bool? layoutComplete,
    bool? isRepaginating,
  }) => ReaderState(
    status: status ?? this.status,
    position: clearPosition ? null : (position ?? this.position),
    resumePosition: clearResumePosition
        ? null
        : (resumePosition ?? this.resumePosition),
    resumeAlignment: clearResumePosition
        ? 0
        : (resumeAlignment ?? this.resumeAlignment),
    chapter: clearChapter ? null : (chapter ?? this.chapter),
    page: clearPage ? null : (page ?? this.page),
    estimatedTotalPages: estimatedTotalPages ?? this.estimatedTotalPages,
    pageIsEstimate: pageIsEstimate ?? this.pageIsEstimate,
    progress: progress ?? this.progress,
    pagesLeftInChapter: clearPagesLeftInChapter
        ? null
        : (pagesLeftInChapter ?? this.pagesLeftInChapter),
    isFirstPage: isFirstPage ?? this.isFirstPage,
    isLastPage: isLastPage ?? this.isLastPage,
    layoutComplete: layoutComplete ?? this.layoutComplete,
    isRepaginating: isRepaginating ?? this.isRepaginating,
  );

  @override
  bool operator ==(Object other) =>
      other is ReaderState &&
      other.status == status &&
      other.position == position &&
      other.position?.href == position?.href &&
      other.resumePosition == resumePosition &&
      other.resumePosition?.href == resumePosition?.href &&
      other.resumeAlignment == resumeAlignment &&
      other.chapter == chapter &&
      other.page == page &&
      other.estimatedTotalPages == estimatedTotalPages &&
      other.pageIsEstimate == pageIsEstimate &&
      other.progress == progress &&
      other.pagesLeftInChapter == pagesLeftInChapter &&
      other.isFirstPage == isFirstPage &&
      other.isLastPage == isLastPage &&
      other.layoutComplete == layoutComplete &&
      other.isRepaginating == isRepaginating;

  @override
  int get hashCode => Object.hash(
    status,
    position,
    resumePosition,
    resumeAlignment,
    chapter,
    page,
    estimatedTotalPages,
    pageIsEstimate,
    progress,
    pagesLeftInChapter,
    isFirstPage,
    isLastPage,
    layoutComplete,
    isRepaginating,
  );

  @override
  String toString() =>
      'ReaderState($status, posição $position, retomar $resumePosition'
      '${resumeAlignment == 0 ? '' : ' na altura $resumeAlignment'}, '
      'página $page de '
      '$estimatedTotalPages${pageIsEstimate ? ' (estimado)' : ''}, '
      'progresso ${progress.toStringAsFixed(3)}, '
      'primeira $isFirstPage, última $isLastPage'
      '${isRepaginating ? ', repaginando' : ''})';
}
