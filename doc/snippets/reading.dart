import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:galley/galley.dart';

GalleyController createController() {
  // #docregion layout
  final controller = GalleyController(
    layout: const GalleyLayout(
      mode: ReadingMode.spread,
      margins: PageInsets.all(24),
      spreadGap: 32,
    ),
  );
  // #enddocregion layout
  return controller;
}

void switchToScroll(GalleyController controller) {
  // #docregion switch-mode
  controller.layout = controller.layout.copyWith(mode: ReadingMode.scroll);
  // #enddocregion switch-mode
}

Future<void> navigate(
  GalleyController controller,
  EpubBook book,
  DocumentPosition position,
) async {
  // #docregion navigation
  await controller.next();
  await controller.previous();
  await controller.goTo(position);
  await controller.goToSpine(2);
  await controller.goToTocEntry(book.navigation.toc.first);
  // #enddocregion navigation
}

Widget tocTile(GalleyController controller, NavPoint entry) {
  // #docregion toc-current
  return ValueListenableBuilder<ReaderState>(
    valueListenable: controller,
    builder: (context, state, _) {
      final current = identical(entry, state.chapter?.tocEntry);
      return Semantics(
        selected: current,
        child: Text(
          entry.label,
          style: current ? const TextStyle(fontWeight: FontWeight.bold) : null,
        ),
      );
    },
  );
  // #enddocregion toc-current
}

Future<void> goToHighlight(
  GalleyController controller,
  DocumentPosition highlight,
) async {
  // #docregion alignment
  // A third of the way down the screen, with the text before it in view.
  await controller.goTo(highlight, alignment: 1 / 3);
  // #enddocregion alignment
}

// #docregion page-number
Widget pageNumber(GalleyController controller) {
  return ValueListenableBuilder<ReaderState>(
    valueListenable: controller,
    builder: (context, state, _) {
      final page = state.page;
      if (page == null) return const SizedBox.shrink();
      final total = state.pageIsEstimate
          ? '~${state.estimatedTotalPages}'
          : '${state.estimatedTotalPages}';
      return Text('$page / $total');
    },
  );
}
// #enddocregion page-number

// #docregion reader-widget
Widget readerWidget(GalleyController controller, VoidCallback toggleBars) {
  return GalleyReader(
    controller: controller,
    transition: PageTransitions.fade,
    edgeTaps: const EdgeTapZones(fraction: 0.2),
    turnDuration: const Duration(milliseconds: 200),
    onTap: (localPosition) => toggleBars(),
  );
}
// #enddocregion reader-widget

// #docregion custom-transition
class ZoomTransition extends PageTransition {
  const ZoomTransition();

  @override
  Widget build(
    BuildContext context, {
    required Widget outgoing,
    required Widget incoming,
    required PageTurnDirection direction,
    required double progress,
  }) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Opacity(opacity: 1 - progress, child: outgoing),
        Opacity(
          opacity: progress,
          child: Transform.scale(scale: 0.9 + 0.1 * progress, child: incoming),
        ),
      ],
    );
  }
}
// #enddocregion custom-transition

// #docregion status
Widget statusView(
  GalleyController controller,
  Widget reader,
  Widget spinner,
  Widget Function(GalleyException error) errorView,
) {
  return ValueListenableBuilder<ReaderState>(
    valueListenable: controller,
    builder: (context, state, _) {
      if (state.status case ReaderFailed(:final error)) {
        return errorView(error);
      }
      return Stack(
        fit: StackFit.expand,
        children: [reader, if (state.status is ReaderOpening) spinner],
      );
    },
  );
}
// #enddocregion status

StreamSubscription<ReaderEvent> listenToPages(
  GalleyController controller,
  void Function(int page) onUserTurn,
) {
  // #docregion page-events
  final subscription = controller.events.listen((event) {
    switch (event) {
      case PageChanged(:final origin, :final page)
          when origin == PageChangeOrigin.gesture:
        onUserTurn(page);
      case _:
    }
  });
  // #enddocregion page-events
  return subscription;
}

StreamSubscription<ReaderEvent> listenToProgress(
  GalleyController controller,
  void Function(int spine) onChapter,
  VoidCallback onBookEnd,
) {
  // #docregion book-end
  var chapter = -1;
  final subscription = controller.events.listen((event) {
    switch (event) {
      case PageChanged(:final position) when position.spineIndex != chapter:
        chapter = position.spineIndex;
        onChapter(chapter);
      case BookEndReached(:final origin)
          when origin != PageChangeOrigin.restore:
        onBookEnd();
      case _:
    }
  });
  // #enddocregion book-end
  return subscription;
}

Future<void> onNextKey(GalleyController controller) async {
  // #docregion key-turn
  controller.reportInteraction(InteractionKind.key);
  await controller.next();
  // #enddocregion key-turn
}

// #docregion image-activated
Widget readerWithImages(GalleyController controller) {
  return GalleyReader(
    controller: controller,
    doubleTapTargets: const {ActivationTarget.image},
  );
}

StreamSubscription<ReaderEvent> openImages(
  GalleyController controller,
  void Function(Future<Uint8List> bytes, String? label) showImage,
) {
  return controller.events.listen((event) {
    switch (event) {
      case ImageActivated(:final image):
        showImage(image.load(), image.alt);
      case _:
    }
  });
}
// #enddocregion image-activated

// #docregion table-activated
Widget readerWithTables(GalleyController controller) {
  return GalleyReader(
    controller: controller,
    doubleTapTargets: const {ActivationTarget.image, ActivationTarget.table},
    tableSemanticLabel: 'Table',
  );
}

StreamSubscription<ReaderEvent> openTables(
  GalleyController controller, {
  required void Function(ReaderTable table) showTable,
  required VoidCallback closeTable,
}) {
  return controller.events.listen((event) {
    switch (event) {
      case TableActivated(:final table):
        showTable(table);
      case InternalLinkTapped(:final target, :final fromTable):
        if (fromTable) closeTable();
        unawaited(controller.goTo(target));
      case _:
    }
  });
}
// #enddocregion table-activated

// #docregion table-view
Widget enlargedTable(GalleyController controller, ReaderTable table) {
  return LayoutBuilder(
    builder: (context, viewport) {
      final content = ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: viewport.maxWidth,
          minHeight: viewport.maxHeight,
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: GalleyTableView(
              controller: controller,
              table: table,
              errorBuilder: (_) => const Text('This table cannot be shown.'),
            ),
          ),
        ),
      );
      if (MediaQuery.accessibleNavigationOf(context)) {
        return SingleChildScrollView(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: content,
          ),
        );
      }
      return InteractiveViewer(constrained: false, maxScale: 8, child: content);
    },
  );
}
// #enddocregion table-view
