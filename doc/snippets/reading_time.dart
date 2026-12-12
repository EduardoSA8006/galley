import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:galley/galley.dart';

// #docregion reading-time
/// Measures active reading time for one book. The numbers are examples; the
/// app decides what counts as reading. Create one instance per open book and
/// call [dispose] before opening another.
final class ActiveReadingTime {
  ActiveReadingTime(
    this.controller, {
    this.idleAfter = const Duration(minutes: 2),
    this.onPause,
    Duration Function()? monotonic,
  }) : _now = monotonic ?? _stopwatchClock() {
    _subscription = controller.events.listen(_onEvent, onDone: _stop);
  }

  final GalleyController controller;

  /// Without activity for this long the span closes, window included.
  final Duration idleAfter;

  /// Called when the app goes to the background after a span was open, with
  /// the total so far and the position to resume from. It is not called when
  /// no span was open (an idle close already ended it), so it cannot be the
  /// only place the total is saved: also persist [total] wherever the app
  /// saves the position unconditionally (see the reading position guide), and
  /// read it before [dispose].
  final void Function(Duration total, DocumentPosition position)? onPause;

  final Duration Function() _now;
  late final StreamSubscription<ReaderEvent> _subscription;
  Duration _closed = Duration.zero;
  Duration? _runningSince;
  Timer? _idle;

  static Duration Function() _stopwatchClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  /// Closed spans plus the one in progress.
  Duration get total {
    final since = _runningSince;
    return since == null ? _closed : _closed + (_now() - since);
  }

  bool get isRunning => _runningSince != null;

  void _onEvent(ReaderEvent event) {
    final active = switch (event) {
      ReaderInteraction() => true,
      PageChanged(:final origin) =>
        origin != PageChangeOrigin.restore &&
            origin != PageChangeOrigin.program,
      _ => false,
    };
    if (!active) return;
    _runningSince ??= _now();
    _idle?.cancel();
    _idle = Timer(idleAfter, _stop);
  }

  void _stop() {
    _idle?.cancel();
    _idle = null;
    final since = _runningSince;
    if (since == null) return;
    _closed += _now() - since;
    _runningSince = null;
  }

  /// Forward the state from your `AppLifecycleListener(onStateChange: ...)`.
  void onLifecycleChanged(AppLifecycleState state) {
    // `inactive` is transient (a dialog, a call, a mid-gesture app switch):
    // the reader may still be looking at the page, so it keeps counting.
    if (state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive) {
      return;
    }
    if (!isRunning) return;
    _stop();
    final position = controller.value.resumePosition;
    if (controller.value.status is ReaderReady && position != null) {
      onPause?.call(_closed, position);
    }
  }

  void dispose() {
    _subscription.cancel();
    _stop();
  }
}
// #enddocregion reading-time

AppLifecycleListener trackReadingTime(
  GalleyController controller,
  void Function(Duration total, DocumentPosition position) saveTotal,
) {
  // #docregion reading-time-use
  final time = ActiveReadingTime(controller, onPause: saveTotal);
  final lifecycle = AppLifecycleListener(
    onStateChange: time.onLifecycleChanged,
  );
  // When the book changes: lifecycle.dispose(); time.dispose();
  // #enddocregion reading-time-use
  return lifecycle;
}
