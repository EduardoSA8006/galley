/// O que, na página, responde a um gesto do leitor (toque duplo, toque longo
/// ou ação do leitor de tela), e o alvo achado sob um ponto.
library;

import 'dart:ui' as ui;

import 'package:galley/src/features/reader/presentation/page/galley_page.dart'
    show PageKey;
import 'package:galley/src/features/reading/domain/chapter_links.dart'
    show LinkEntry;
import 'package:meta/meta.dart' show internal;

/// Content that can answer a gesture of the reader.
///
/// Values may be added in a minor release: end a `switch` with `case _`.
enum ActivationTarget {
  /// An image that is large enough to be worth enlarging.
  image,

  /// A table that reads better at its natural width: it has at least two rows
  /// and two columns, and it is squeezed on the page or its lines wrap a lot.
  /// A table with a link in half of its rows or more, such as a table of
  /// contents, is not a target.
  table,
}

/// Content that can answer a long press of the reader.
///
/// Values may be added in a minor release: end a `switch` with `case _`.
enum LongPressTarget {
  /// A link: a note call, a link to another place in the book or an address.
  link,
}

/// O maior lado desenhado de uma imagem-alvo tem ao menos estes px: menor que
/// isso é vinheta ou ícone.
@internal
const double kMinImageTarget = 48;

/// O alvo sob um ponto. Dois toques são no mesmo alvo pelo elemento
/// ([isSameAs]), não pelo item pintado: uma imagem que atravessa faixas da
/// rolagem é um item em cada uma.
@internal
final class ActivationHit {
  /// Cria o alvo.
  const ActivationHit({
    required this.owner,
    required this.target,
    required this.page,
    required this.node,
    required this.anchorRect,
  });

  /// A sessão que o achou: o alvo não vale para outro livro.
  final Object owner;

  /// O tipo do alvo.
  final ActivationTarget target;

  /// A página (ou faixa) do ponto.
  final PageKey page;

  /// O elemento do alvo no capítulo.
  final int node;

  /// O capítulo.
  int get spine => page.spine;

  /// A parte visível do alvo, na área do leitor.
  final ui.Rect anchorRect;

  /// [other] é o mesmo alvo do mesmo livro aberto.
  bool isSameAs(ActivationHit? other) =>
      other != null &&
      identical(other.owner, owner) &&
      other.target == target &&
      other.spine == spine &&
      other.node == node;
}

/// O link sob um ponto, quando ele toma o toque longo.
@internal
final class LinkHit {
  /// Cria o achado.
  const LinkHit({
    required this.owner,
    required this.spine,
    required this.entry,
  });

  /// A sessão que o achou: o link não vale para outro livro.
  final Object owner;

  /// O capítulo.
  final int spine;

  /// O link.
  final LinkEntry entry;

  /// [other] é o mesmo link do mesmo livro aberto.
  bool isSameAs(LinkHit? other) =>
      other != null &&
      identical(other.owner, owner) &&
      other.spine == spine &&
      other.entry.element == entry.element;
}
