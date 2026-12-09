/// Pluggable page transitions for the paged mode: the view hands over the
/// outgoing page, the incoming page, the direction and the progress, and the
/// transition returns the composed widgets. Built in: [PageTransitions.slide]
/// (the default), [PageTransitions.fade] and [PageTransitions.none]; an
/// app-specific effect is a custom [PageTransition].
library;

import 'package:flutter/widgets.dart';

/// The **on-screen** direction of a page turn: [forward] is that of an `ltr`
/// book going to the next page (the content moves left and the new page
/// comes from the right); [backward] is the opposite. In an `rtl` book the
/// direction arrives already swapped: the next page is [backward].
enum PageTurnDirection {
  /// The content moves left (the new page comes from the right).
  forward,

  /// The content moves right (the new page comes from the left).
  backward,
}

/// A page transition: composes the outgoing page ([outgoing]) and the
/// incoming page ([incoming]) at a [progress] from 0 (only the outgoing
/// page) to 1 (only the incoming page).
///
/// Both fill the whole reader area (in a side-by-side spread, the pair).
/// [build] is called on every frame of the drag and of the animation: it
/// must be cheap (the pages are already recorded `Picture`s) and must not
/// throw.
abstract class PageTransition {
  /// Creates a transition (constant constructor for subclasses).
  const PageTransition();

  /// Composes the turn at [progress] (in `[0, 1]`) in the given [direction]
  /// (already swapped for `rtl`).
  Widget build(
    BuildContext context, {
    required Widget outgoing,
    required Widget incoming,
    required PageTurnDirection direction,
    required double progress,
  });
}

/// The built-in page transitions.
abstract final class PageTransitions {
  /// The page follows the finger and the new page slides in from the side
  /// (the default).
  static const PageTransition slide = _SlideTransition();

  /// The new page fades in over the old one; opacity equals progress.
  static const PageTransition fade = _FadeTransition();

  /// A hard cut: the new page appears only once the turn is complete (the
  /// view does not animate and swaps in a single frame).
  static const PageTransition none = _NoTransition();
}

final class _SlideTransition extends PageTransition {
  const _SlideTransition();

  @override
  Widget build(
    BuildContext context, {
    required Widget outgoing,
    required Widget incoming,
    required PageTurnDirection direction,
    required double progress,
  }) {
    final p = _unit(progress);
    final s = direction == PageTurnDirection.forward ? -1.0 : 1.0;
    return Stack(
      alignment: Alignment.topLeft,
      fit: StackFit.expand,
      children: [
        FractionalTranslation(translation: Offset(s * p, 0), child: outgoing),
        FractionalTranslation(
          translation: Offset(-s * (1 - p), 0),
          child: incoming,
        ),
      ],
    );
  }
}

final class _FadeTransition extends PageTransition {
  const _FadeTransition();

  @override
  Widget build(
    BuildContext context, {
    required Widget outgoing,
    required Widget incoming,
    required PageTurnDirection direction,
    required double progress,
  }) => Stack(
    alignment: Alignment.topLeft,
    fit: StackFit.expand,
    children: [
      outgoing,
      Opacity(opacity: _unit(progress), child: incoming),
    ],
  );
}

final class _NoTransition extends PageTransition {
  const _NoTransition();

  @override
  Widget build(
    BuildContext context, {
    required Widget outgoing,
    required Widget incoming,
    required PageTurnDirection direction,
    required double progress,
  }) => _unit(progress) >= 1 ? incoming : outgoing;
}

/// [v] em `[0, 1]` (não finito → 0).
double _unit(double v) => v.isFinite ? v.clamp(0.0, 1.0) : 0.0;

/// The edge tap zones of the paged mode: a strip of [fraction] of the width
/// on each side turns the page (the left one goes back and the right one
/// goes forward; in `rtl`, the opposite); the center and everything outside
/// the strips reaches the app's `onTap`.
@immutable
final class EdgeTapZones {
  /// Creates zones taking [fraction] of the width on each side, in
  /// `[0, 0.5]`.
  const EdgeTapZones({this.fraction = 0.28})
    : assert(fraction >= 0 && fraction <= 0.5, 'fraction fora de [0, 0,5]');

  /// The fraction of the width taken by each strip.
  final double fraction;

  @override
  bool operator ==(Object other) =>
      other is EdgeTapZones && other.fraction == fraction;

  @override
  int get hashCode => fraction.hashCode;
}
