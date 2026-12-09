import 'dart:async';
import 'dart:convert';

import 'package:galley/galley.dart';

StreamSubscription<ReaderEvent> savePosition(
  GalleyController controller,
  void Function(String json) store,
) {
  // #docregion save
  final subscription = controller.events.listen((event) {
    if (event case PageChanged(:final position)) {
      store(jsonEncode(position.toJson()));
    }
  });
  // #enddocregion save
  return subscription;
}

String? currentPosition(GalleyController controller) {
  // #docregion current
  final position = controller.value.position;
  return position == null ? null : jsonEncode(position.toJson());
  // #enddocregion current
}

Future<void> restorePosition(
  GalleyController controller,
  EpubBook book,
  String? saved,
) async {
  // #docregion restore
  DocumentPosition? position;
  if (saved != null) {
    try {
      position = DocumentPosition.fromJson(jsonDecode(saved));
    } on FormatException {
      position = null;
    } on InvalidPositionException {
      position = null;
    }
  }
  await controller.open(book, at: position);
  // #enddocregion restore
}
