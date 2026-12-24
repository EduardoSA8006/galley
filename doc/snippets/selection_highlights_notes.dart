import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:galley/galley.dart';

// #docregion menu
Widget readerWithMenu(
  GalleyController controller,
  Widget Function(ReaderSelection selection) menu,
) {
  return Stack(
    children: [
      Positioned.fill(child: GalleyReader(controller: controller)),
      ValueListenableBuilder<ReaderSelection?>(
        valueListenable: controller.selection,
        builder: (context, selection, _) {
          if (selection == null ||
              selection.isAdjusting ||
              selection.anchorRect == Rect.zero) {
            return const SizedBox.shrink();
          }
          final rect = selection.anchorRect;
          return Positioned(
            left: rect.left,
            top: rect.bottom + 8,
            child: menu(selection),
          );
        },
      ),
    ],
  );
}
// #enddocregion menu

void selectInCode(
  GalleyController controller,
  DocumentPosition start,
  DocumentPosition end,
) {
  // #docregion select
  controller.select(start, end);
  controller.clearSelection();
  // #enddocregion select
}

// #docregion highlights
void addHighlight(GalleyController controller, ReaderSelection selection) {
  controller.highlights = [
    ...controller.highlights,
    Highlight(
      id: '${DateTime.now().microsecondsSinceEpoch}',
      start: selection.start,
      end: selection.end,
      style: const HighlightStyle.background(0x66FFEB3B),
    ),
  ];
  controller.clearSelection();
}

void removeHighlight(GalleyController controller, String id) {
  controller.highlights = [
    for (final highlight in controller.highlights)
      if (highlight.id != id) highlight,
  ];
}
// #enddocregion highlights

// #docregion reanchor
Future<String> saveAnchor(GalleyController controller, Highlight h) async {
  final anchor = await controller.anchorBetween(h.start, h.end);
  return jsonEncode(anchor.toJson());
}

Future<void> restoreHighlights(
  GalleyController controller,
  Map<String, String> savedJsonById, // highlight id -> saved anchor JSON
  Map<String, HighlightStyle> styleById, // the app's own data
) async {
  // Two highlights can share the same range, so one anchor can have
  // several ids.
  final idsByAnchor = <TextAnchor, List<String>>{};
  for (final entry in savedJsonById.entries) {
    final anchor = TextAnchor.fromJson(jsonDecode(entry.value));
    (idsByAnchor[anchor] ??= []).add(entry.key);
  }
  final restored = <Highlight>[];
  await for (final result in controller.resolveAnchors(idsByAnchor.keys)) {
    final start = result.start;
    final end = result.end;
    // notFound: keep the saved anchor. If `result.skippedChapters` is empty,
    // ask the user what to do; if not, try again the next time the book opens.
    if (start == null || end == null) continue;
    // With a non-empty `result.skippedChapters` this may be another copy of
    // the text: show it, but do not call `saveAnchor` for it.
    for (final id in idsByAnchor[result.anchor]!) {
      restored.add(
        Highlight(id: id, start: start, end: end, style: styleById[id]!),
      );
    }
  }
  controller.highlights = restored;
}
// #enddocregion reanchor

// #docregion migrate
enum Migration {
  /// Save the new anchor in place of the old highlight.
  found,

  /// Not found in any chapter: keep the old highlight and ask the user.
  notFound,

  /// Some chapters could not be read, so there is no answer yet: keep the old
  /// highlight and migrate it the next time the book opens.
  unknown,
}

/// The anchor is null unless the result is [Migration.found].
Future<(Migration, TextAnchor?)> migrateOffsetHighlight(
  GalleyController controller, {
  required String savedText,
  String before = '',
  String after = '',
  int? spineIndex,
}) async {
  final found = await controller.resolveAnchor(
    TextAnchor.fromQuote(
      TextQuote(savedText, prefix: before, suffix: after),
      spineIndex: spineIndex,
    ),
  );
  // First of all: even a place that was found may be the wrong one.
  if (found.skippedChapters.isNotEmpty) return (Migration.unknown, null);
  final start = found.start;
  if (start == null) return (Migration.notFound, null);
  // Check `found.status` before saving: `ambiguous` is only the closest of
  // several places.
  final end = await controller.positionAfter(start, savedText.length);
  return (Migration.found, await controller.anchorBetween(start, end));
}
// #enddocregion migrate

// #docregion interop
Map<String, Object?> exportForOtherReaders(TextAnchor anchor) {
  // Needs an anchor with `href`, as `anchorBetween` makes. For a Web
  // Annotation, use `anchor.toWebAnnotationTarget(source: chapterUri)`.
  return anchor.toReadiumLocator(title: 'Chapter 3', totalProgression: 0.42);
}

Stream<AnchorResolution> importFromOtherReader(
  GalleyController controller,
  String json,
) {
  // Throws `InvalidPositionException` if the JSON is not a usable Locator.
  final anchor = TextAnchor.fromReadiumLocator(jsonDecode(json));
  // The imported anchor has no positions: resolve it before using it.
  return controller.resolveAnchors([anchor]);
}
// #enddocregion interop

StreamSubscription<ReaderEvent> listenToTaps(
  GalleyController controller, {
  required void Function(List<String> ids, Rect anchorRect) showHighlightMenu,
  required void Function(ReaderNote note) showNote,
  required void Function(Uri uri) openExternal,
}) {
  // #docregion events
  final subscription = controller.events.listen((event) {
    switch (event) {
      case HighlightTapped(:final ids, :final anchorRect):
        showHighlightMenu(ids, anchorRect);
      case NoteTapped(:final note):
        showNote(note);
      case InternalLinkTapped(:final target):
        unawaited(controller.goTo(target));
      case ExternalLinkTapped(:final uri):
        openExternal(uri);
      case _:
    }
  });
  // #enddocregion events
  return subscription;
}

// #docregion link-long-press
Widget readerWithLinkMenu(GalleyController controller) {
  return GalleyReader(
    controller: controller,
    longPressTargets: const {LongPressTarget.link},
  );
}

StreamSubscription<ReaderEvent> listenToHeldLinks(
  GalleyController controller, {
  required void Function(ReaderNote note) showNote,
  required void Function(Uri uri, Rect anchorRect) showAddressMenu,
  required void Function(DocumentPosition target, Rect anchorRect) showGoTo,
}) {
  return controller.events.listen((event) {
    if (event case LinkLongPressed(:final link, :final anchorRect)) {
      switch (link) {
        case NoteLink(:final note):
          showNote(note);
        case ExternalLink(:final uri):
          showAddressMenu(uri, anchorRect);
        case InternalLink(:final target):
          showGoTo(target, anchorRect);
      }
    }
  });
}
// #enddocregion link-long-press

// #docregion note-view
Widget noteContent(GalleyController controller, ReaderNote note) {
  return SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: GalleyNoteView(controller: controller, note: note),
  );
}
// #enddocregion note-view
