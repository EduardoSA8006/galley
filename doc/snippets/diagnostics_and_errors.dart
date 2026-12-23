import 'package:flutter/foundation.dart';
import 'package:galley/galley.dart';

// #docregion open-errors
Future<EpubBook?> openOrExplain(
  String path,
  void Function(String message) showError,
) async {
  try {
    return await EpubBook.open(path);
  } on GalleyException catch (error) {
    showError(switch (error) {
      BookFileUnavailableException() => 'The file could not be read.',
      NotAnEpubException() => 'This file is not an EPUB.',
      DrmProtectedException() => 'This book is DRM-protected.',
      _ => 'This book could not be opened.',
    });
    return null;
  }
}
// #enddocregion open-errors

void bookDiagnostics(EpubBook book) {
  // #docregion book
  for (final diagnostic in book.diagnostics) {
    debugPrint('${diagnostic.severity.name} ${diagnostic.code}');
  }
  // #enddocregion book
}

GalleyController withSink() {
  // #docregion sink
  final diagnostics = CollectingDiagnosticSink();
  final controller = GalleyController(diagnostics: diagnostics);
  diagnostics.stream
      .where((diagnostic) => diagnostic.severity == DiagnosticSeverity.error)
      .listen((diagnostic) => debugPrint('$diagnostic'));
  // #enddocregion sink
  return controller;
}

// #docregion custom-sink
class PositionMismatchSink implements DiagnosticSink {
  PositionMismatchSink(this.onMismatch);

  final VoidCallback onMismatch;

  @override
  void report(Diagnostic diagnostic) {
    if (diagnostic.code == DiagnosticCodes.readerPositionMismatch) {
      onMismatch();
    }
  }
}
// #enddocregion custom-sink
