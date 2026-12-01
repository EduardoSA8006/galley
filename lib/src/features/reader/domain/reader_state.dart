/// O estado observável do leitor (spec §8.2): status, posição, capítulo,
/// número de página para exibir, progresso e os eventos de página e de
/// interação. Dart puro: o `GalleyController` (presentation) só o publica.
library;

import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/container/domain/models/spine.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:meta/meta.dart';

/// Quanto um pedido de navegação (ou uma repaginação) pode demorar antes de
/// o estado dizer `isRepaginating` (spec §8.14.4).
const Duration kRepaginatingDelay = Duration(milliseconds: 300);

/// Situação do leitor.
@immutable
sealed class ReaderStatus {
  const ReaderStatus();
}

/// Nenhum livro aberto.
final class ReaderIdle extends ReaderStatus {
  /// Cria o status.
  const ReaderIdle();

  @override
  bool operator ==(Object other) => other is ReaderIdle;

  @override
  int get hashCode => (ReaderIdle).hashCode;

  @override
  String toString() => 'ReaderIdle()';
}

/// Abrindo: a primeira página ainda não está pronta.
final class ReaderOpening extends ReaderStatus {
  /// Cria o status.
  const ReaderOpening();

  @override
  bool operator ==(Object other) => other is ReaderOpening;

  @override
  int get hashCode => (ReaderOpening).hashCode;

  @override
  String toString() => 'ReaderOpening()';
}

/// A página atual está na tela.
final class ReaderReady extends ReaderStatus {
  /// Cria o status.
  const ReaderReady();

  @override
  bool operator ==(Object other) => other is ReaderReady;

  @override
  int get hashCode => (ReaderReady).hashCode;

  @override
  String toString() => 'ReaderReady()';
}

/// O livro não pôde ser aberto ou o leitor não pode continuar.
final class ReaderFailed extends ReaderStatus {
  /// Cria o status com o [error] que o causou.
  const ReaderFailed(this.error);

  /// A causa.
  final GalleyException error;

  @override
  bool operator ==(Object other) =>
      other is ReaderFailed && identical(other.error, error);

  @override
  int get hashCode => identityHashCode(error);

  @override
  String toString() => 'ReaderFailed($error)';
}

/// De onde veio uma troca de página.
enum PageChangeOrigin {
  /// Arraste, toque nas bordas ou rolagem do usuário.
  gesture,

  /// Chamada do app (`next`, `goTo`, …) ou a abertura sem posição salva.
  program,

  /// Ação de acessibilidade (leitor de tela).
  accessibility,

  /// A abertura com posição salva.
  restore,
}

/// Tipo de interação do usuário com o leitor.
enum InteractionKind {
  /// Toque.
  tap,

  /// Arraste.
  drag,

  /// Rolagem.
  scroll,

  /// Ação de acessibilidade.
  accessibility,
}

/// Evento do leitor (spec §8.2): página trocada ou interação do usuário.
@immutable
sealed class ReaderEvent {
  const ReaderEvent();
}

/// A página (ou vista) na tela mudou.
final class PageChanged extends ReaderEvent {
  /// Cria o evento.
  const PageChanged({
    required this.origin,
    required this.page,
    required this.position,
  });

  /// De onde veio a troca.
  final PageChangeOrigin origin;

  /// Número da página para exibir (base 1; provisório até o layout
  /// completo — ver [ReaderState.pageIsEstimate]).
  final int page;

  /// O início da página (ou vista) nova, com `href`.
  final DocumentPosition position;

  @override
  bool operator ==(Object other) =>
      other is PageChanged &&
      other.origin == origin &&
      other.page == page &&
      other.position == position;

  @override
  int get hashCode => Object.hash(origin, page, position);

  @override
  String toString() => 'PageChanged(${origin.name}, $page, $position)';
}

/// Interação do usuário (toque, arraste, rolagem, acessibilidade): o app a
/// usa para marcar atividade da sessão.
final class ReaderInteraction extends ReaderEvent {
  /// Cria o evento.
  const ReaderInteraction({required this.kind});

  /// O tipo da interação.
  final InteractionKind kind;

  @override
  bool operator ==(Object other) =>
      other is ReaderInteraction && other.kind == kind;

  @override
  int get hashCode => kind.hashCode;

  @override
  String toString() => 'ReaderInteraction(${kind.name})';
}

/// O capítulo da posição atual.
@immutable
final class ReaderChapter {
  /// Cria o capítulo.
  const ReaderChapter({
    required this.spineIndex,
    required this.item,
    this.tocEntry,
  });

  /// Índice no spine.
  final int spineIndex;

  /// O item do spine.
  final SpineItem item;

  /// A entrada mais funda do sumário com o `path` do item, se houver.
  final NavPoint? tocEntry;

  @override
  bool operator ==(Object other) =>
      other is ReaderChapter &&
      other.spineIndex == spineIndex &&
      identical(other.item, item) &&
      identical(other.tocEntry, tocEntry);

  @override
  int get hashCode => Object.hash(
    spineIndex,
    identityHashCode(item),
    identityHashCode(tocEntry),
  );

  @override
  String toString() => 'ReaderChapter($spineIndex)';
}

/// Estado imutável do leitor.
///
/// - [position]: o início da página (ou vista) na tela, sempre com `href`
///   (na rolagem, o topo visível). A posição pedida na abertura ou num
///   `goTo` continua sendo a âncora das repaginações até o usuário virar a
///   página, então a página na tela continua a mostrá-la.
/// - [page]: número da página para exibir, base 1 ("página X de Y";
///   `estimatedPageNumberOf + 1`); [pageIsEstimate] = `!layoutComplete`.
/// - [pagesLeftInChapter]: exato com o capítulo completo; senão `null`.
/// - [progress]: de 0 a 1 no livro (`progressOf`).
@immutable
final class ReaderState {
  /// Cria o estado.
  const ReaderState({
    this.status = const ReaderIdle(),
    this.position,
    this.chapter,
    this.page,
    this.estimatedTotalPages = 0,
    this.pageIsEstimate = true,
    this.progress = 0,
    this.pagesLeftInChapter,
    this.isFirstPage = false,
    this.isLastPage = false,
    this.layoutComplete = false,
    this.isRepaginating = false,
  });

  /// O estado antes de abrir um livro.
  static const ReaderState initial = ReaderState();

  /// Situação do leitor.
  final ReaderStatus status;

  /// Posição de leitura (com `href`), ou `null` sem livro.
  final DocumentPosition? position;

  /// Capítulo da [position].
  final ReaderChapter? chapter;

  /// Número (base 1) da página na tela, para exibir; `null` sem página.
  final int? page;

  /// Total de páginas para exibir (estimado até [layoutComplete]).
  final int estimatedTotalPages;

  /// [page] e [estimatedTotalPages] ainda são estimativas.
  final bool pageIsEstimate;

  /// Progresso de leitura, de 0 a 1.
  final double progress;

  /// Páginas do capítulo depois da vista atual (só com o capítulo
  /// completo).
  final int? pagesLeftInChapter;

  /// Não há vista anterior.
  final bool isFirstPage;

  /// Não há vista seguinte.
  final bool isLastPage;

  /// O livro inteiro está paginado.
  final bool layoutComplete;

  /// A página pedida (ou a repaginação) já demora mais que
  /// [kRepaginatingDelay]; a página atual continua na tela.
  final bool isRepaginating;

  /// Cópia com os campos dados trocados; `clearX` zera os anuláveis.
  ReaderState copyWith({
    ReaderStatus? status,
    DocumentPosition? position,
    bool clearPosition = false,
    ReaderChapter? chapter,
    bool clearChapter = false,
    int? page,
    bool clearPage = false,
    int? estimatedTotalPages,
    bool? pageIsEstimate,
    double? progress,
    int? pagesLeftInChapter,
    bool clearPagesLeftInChapter = false,
    bool? isFirstPage,
    bool? isLastPage,
    bool? layoutComplete,
    bool? isRepaginating,
  }) => ReaderState(
    status: status ?? this.status,
    position: clearPosition ? null : (position ?? this.position),
    chapter: clearChapter ? null : (chapter ?? this.chapter),
    page: clearPage ? null : (page ?? this.page),
    estimatedTotalPages: estimatedTotalPages ?? this.estimatedTotalPages,
    pageIsEstimate: pageIsEstimate ?? this.pageIsEstimate,
    progress: progress ?? this.progress,
    pagesLeftInChapter: clearPagesLeftInChapter
        ? null
        : (pagesLeftInChapter ?? this.pagesLeftInChapter),
    isFirstPage: isFirstPage ?? this.isFirstPage,
    isLastPage: isLastPage ?? this.isLastPage,
    layoutComplete: layoutComplete ?? this.layoutComplete,
    isRepaginating: isRepaginating ?? this.isRepaginating,
  );

  @override
  bool operator ==(Object other) =>
      other is ReaderState &&
      other.status == status &&
      other.position == position &&
      other.position?.href == position?.href &&
      other.chapter == chapter &&
      other.page == page &&
      other.estimatedTotalPages == estimatedTotalPages &&
      other.pageIsEstimate == pageIsEstimate &&
      other.progress == progress &&
      other.pagesLeftInChapter == pagesLeftInChapter &&
      other.isFirstPage == isFirstPage &&
      other.isLastPage == isLastPage &&
      other.layoutComplete == layoutComplete &&
      other.isRepaginating == isRepaginating;

  @override
  int get hashCode => Object.hash(
    status,
    position,
    chapter,
    page,
    estimatedTotalPages,
    pageIsEstimate,
    progress,
    pagesLeftInChapter,
    isFirstPage,
    isLastPage,
    layoutComplete,
    isRepaginating,
  );

  @override
  String toString() =>
      'ReaderState($status, posição $position, página $page de '
      '$estimatedTotalPages${pageIsEstimate ? ' (estimado)' : ''}, '
      'progresso ${progress.toStringAsFixed(3)}, '
      'primeira $isFirstPage, última $isLastPage'
      '${isRepaginating ? ', repaginando' : ''})';
}
