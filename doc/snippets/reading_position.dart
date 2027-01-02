import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:galley/galley.dart';

StreamSubscription<ReaderEvent> savePosition(
  GalleyController controller,
  EpubBook book,
  void Function(String fingerprint, String positionJson, double alignment)
  store,
) {
  // #docregion save
  final subscription = controller.events.listen((event) {
    if (event case PositionSettled(:final position)) {
      store(
        book.contentFingerprint,
        jsonEncode(position.toJson()),
        controller.value.resumeAlignment,
      );
    }
  });
  // #enddocregion save
  return subscription;
}

StreamSubscription<ReaderEvent> saveProgress(
  GalleyController controller,
  void Function(double progress) store,
) {
  // #docregion progress
  void save() {
    // `null` until the estimate of the whole book arrives: store nothing.
    final position = controller.value.position;
    final progress = position == null ? null : controller.progressOf(position);
    if (progress != null) store(progress);
  }

  final subscription = controller.events.listen((event) {
    if (event is PositionSettled) save();
  });
  // #enddocregion progress
  return subscription;
}

String? currentPosition(GalleyController controller) {
  // #docregion current
  final position = controller.value.resumePosition;
  return position == null ? null : jsonEncode(position.toJson());
  // #enddocregion current
}

AppLifecycleListener savePositionOnPause(
  GalleyController controller,
  EpubBook book,
  void Function(String fingerprint, String positionJson, double alignment)
  store,
) {
  // #docregion flush
  void save() {
    final position = controller.value.resumePosition;
    if (position != null) {
      store(
        book.contentFingerprint,
        jsonEncode(position.toJson()),
        controller.value.resumeAlignment,
      );
    }
  }

  return AppLifecycleListener(onPause: save, onHide: save);
  // #enddocregion flush
}

Future<void> restorePosition(
  GalleyController controller,
  EpubBook book,
  String? saved,
  String? savedFingerprint,
  double savedAlignment,
) async {
  // #docregion restore
  DocumentPosition? position;
  if (saved != null && savedFingerprint == book.contentFingerprint) {
    try {
      position = DocumentPosition.fromJson(jsonDecode(saved));
    } on FormatException {
      position = null;
    } on InvalidPositionException {
      position = null;
    }
  }
  await controller.open(book, at: position, alignment: savedAlignment);
  // #enddocregion restore
}

// #docregion places
Widget bookmarkList(
  GalleyController controller,
  List<DocumentPosition> bookmarks,
) {
  // Rebuilds when the page estimate arrives and when the layout completes.
  return ValueListenableBuilder<ReaderState>(
    valueListenable: controller,
    builder: (context, state, _) => ListView(
      children: [
        for (final bookmark in bookmarks)
          Text(
            [
              controller.chapterOf(bookmark)?.tocEntry?.label ?? '',
              if (controller.progressOf(bookmark) case final progress?)
                '${(progress * 100).floor()}%',
            ].join(' · '),
          ),
      ],
    ),
  );
}
// #enddocregion places
