import 'dart:async';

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

// #docregion check
Future<bool> stillMatches(
  GalleyController controller,
  Highlight saved,
  String savedText,
) async {
  final text = await controller.textBetween(saved.start, saved.end);
  return text == savedText;
}
// #enddocregion check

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

// #docregion note-view
Widget noteContent(GalleyController controller, ReaderNote note) {
  return SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: GalleyNoteView(controller: controller, note: note),
  );
}
// #enddocregion note-view
