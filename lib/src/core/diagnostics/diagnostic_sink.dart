import 'dart:async';
import 'dart:collection';

import 'diagnostic.dart';

/// Destination for the diagnostics emitted while processing a book.
abstract interface class DiagnosticSink {
  /// Records a [diagnostic].
  void report(Diagnostic diagnostic);
}

/// A [DiagnosticSink] that collects diagnostics and also emits them on a
/// stream.
final class CollectingDiagnosticSink implements DiagnosticSink {
  final List<Diagnostic> _diagnostics = [];
  late final List<Diagnostic> _view = UnmodifiableListView(_diagnostics);
  final StreamController<Diagnostic> _controller =
      StreamController<Diagnostic>.broadcast(sync: true);

  /// The collected diagnostics, as a live unmodifiable view.
  ///
  /// It is always the same instance and reflects diagnostics reported after
  /// it was read.
  List<Diagnostic> get diagnostics => _view;

  /// Broadcast stream of the diagnostics reported after listening starts.
  Stream<Diagnostic> get stream => _controller.stream;

  @override
  void report(Diagnostic diagnostic) {
    _diagnostics.add(diagnostic);
    _controller.add(diagnostic);
  }
}

/// A [DiagnosticSink] that discards everything.
final class NullDiagnosticSink implements DiagnosticSink {
  /// Creates a sink that discards every diagnostic.
  const NullDiagnosticSink();

  @override
  void report(Diagnostic diagnostic) {}
}
