/// Uma tabela do livro fora do leitor, na largura de que ela precisa: a
/// inteira, com a formatação do livro e a letra do leitor. O app dá a tela em
/// volta, o zoom e o botão de fechar, como no Kindle e no Apple Books.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart'
    show LongPressTarget;
import 'package:galley/src/features/reader/presentation/fragment/fragment_view.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/page_store.dart'
    show kDefaultPageBackground;
import 'package:galley/src/features/reader/presentation/reader_events.dart'
    show LinkLongPressed;
import 'package:galley/src/features/reader/presentation/table/reader_table.dart';
import 'package:galley/src/features/reader/presentation/table/table_waiting.dart';
import 'package:galley/src/features/reader/presentation/table/table_width.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';

/// The content of [table] from the book open in [controller], at a readable
/// width.
///
/// It does not zoom, pan or close: put it in an `InteractiveViewer`, inside
/// your own route:
///
/// ```dart
/// LayoutBuilder(
///   builder: (context, viewport) => InteractiveViewer(
///     constrained: false,
///     maxScale: 8,
///     child: ConstrainedBox(
///       constraints: BoxConstraints(
///         minWidth: viewport.maxWidth,
///         minHeight: viewport.maxHeight,
///       ),
///       child: Center(
///         child: Padding(
///           padding: const EdgeInsets.all(16),
///           child: GalleyTableView(controller: controller, table: table),
///         ),
///       ),
///     ),
///   ),
/// )
/// ```
///
/// The minimum size matters: an `InteractiveViewer` whose child is smaller
/// than itself jumps to a larger scale at the first pinch.
///
/// A screen reader cannot move an `InteractiveViewer`, so it would only reach
/// the links on screen. When `MediaQuery.accessibleNavigationOf` is true, use
/// two nested `SingleChildScrollView`s, one for each direction, instead.
///
/// The width comes from the table and from the page of the reader, not from the
/// space around this widget; a finite maximum width limits it.
///
/// Only taps on links are handled here, and long presses on them if
/// [longPressTargets] asks for links. They emit the same events as in the
/// reader, with `fromTable: true`. Any other gesture is left to the app. Text
/// selection, highlights and search results are not shown.
class GalleyTableView extends StatefulWidget {
  /// Shows [table] from the book in [controller].
  const GalleyTableView({
    super.key,
    required this.controller,
    required this.table,
    this.placeholder,
    this.errorBuilder,
    this.longPressTargets = const {},
  });

  /// The controller of the book the table is in.
  final GalleyController controller;

  /// The table to show.
  final ReaderTable table;

  /// Shown until the table is ready, at the size of the visible area around
  /// this widget. Without it, a small indicator in the colors of the reader's
  /// theme appears if the wait is long.
  ///
  /// Without an [errorBuilder] it stays if the table cannot be shown; the
  /// indicator goes away.
  final Widget? placeholder;

  /// Builds what to show, at the same size as the [placeholder], when the table
  /// cannot be shown: no book is open, the table is not in the open book, or
  /// preparing it failed.
  ///
  /// The view tries again at the next change of text size, page or theme, with
  /// the [placeholder] in the meantime. A table already on screen stays there
  /// if an update fails.
  final WidgetBuilder? errorBuilder;

  /// Content of the table that answers a long press with a [LinkLongPressed],
  /// with `fromTable: true` and its rectangle in the coordinates of this widget.
  /// Empty by default. A long press outside a link is left to the app.
  /// A screen reader can also long press these links.
  ///
  /// Nothing is emitted with two fingers on the table, which is how the app
  /// zooms, or if the table moves on the screen under the finger.
  final Set<LongPressTarget> longPressTargets;

  @override
  State<GalleyTableView> createState() => _GalleyTableViewState();
}

class _GalleyTableViewState extends State<GalleyTableView> {
  late _TableSource _source = _TableSource(widget.table);

  @override
  void didUpdateWidget(GalleyTableView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.table != widget.table) _source = _TableSource(widget.table);
  }

  Widget _waiting(bool loading) {
    final controller = widget.controller;
    if (readerControllerDisposed(controller)) return _wait(false);
    if (loading) return _wait(true);
    // O livro abrindo ainda não tem de onde a tabela venha, mas vai ter.
    return ListenableBuilder(
      listenable: controller,
      builder: (_, _) => _wait(
        !readerControllerDisposed(controller) &&
            controller.value.status is ReaderOpening,
      ),
    );
  }

  Widget _wait(bool loading) {
    final paint = readerControllerDisposed(widget.controller)
        ? null
        : readerEngineOf(widget.controller).paintContext;
    return TableWaiting(
      loading: loading,
      color: Color(paint?.fallbackText ?? 0xFF000000),
      background: Color(paint?.fallbackBackground ?? kDefaultPageBackground),
      placeholder: loading
          ? widget.placeholder
          : widget.errorBuilder?.call(context) ?? widget.placeholder,
    );
  }

  @override
  Widget build(BuildContext context) => FragmentView(
    controller: widget.controller,
    source: _source,
    placeholder: _waiting,
    what: 'table',
    longPressTargets: widget.longPressTargets,
    consumeTaps: false,
    onlyVisible: true,
    bookBackground: true,
  );
}

/// O fragmento de [table], que é só desta vista, e o que as células dele
/// pedem de largura.
final class _TableSource implements FragmentSource {
  _TableSource(this.table) : spine = table.position.spineIndex;

  final ReaderTable table;

  @override
  Object get identity => table;

  @override
  int spine;

  _Loaded? _loaded;

  /// A medida em andamento.
  _MeasureJob? _measuring;

  /// Conta os pedidos: o que chega de um superado é devolvido.
  int _token = 0;

  @override
  ChapterInput? cached(NoteLayoutKit kit) {
    final loaded = _loaded;
    return loaded != null && loaded.isCurrentIn(kit) ? loaded.input : null;
  }

  @override
  Future<ChapterInput?> load(NoteLayoutKit kit) async {
    _drop();
    final token = _token;
    final fingerprint = table.bookFingerprint;
    if (fingerprint != null && fingerprint != kit.bookFingerprint) return null;
    final spine = kit.spineOf(table.position);
    if (spine == null) return null;
    this.spine = spine;
    // O estilo trocado no meio faz o pedido valer pouco: outra volta. O
    // conteúdo antigo segue na tela.
    while (true) {
      final generation = kit.session.styleGeneration;
      final page = kit.targetConfig;
      final ChapterInput? input;
      try {
        input = await kit.source.tableFragment(spine, table.position.node);
      } on Object {
        return null;
      }
      if (input == null) return null;
      TableMeasures? measures;
      if (token == _token && generation == kit.session.styleGeneration) {
        try {
          final job = _measuring = _MeasureJob(kit, input, spine, page);
          measures = await job.result;
          if (identical(_measuring, job)) _measuring = null;
        } on Object catch (e) {
          _reportFailure(kit, e);
        }
      }
      if (token != _token) {
        kit.releaseEpoch(input.styleEpoch);
        return null;
      }
      if (generation != kit.session.styleGeneration) {
        kit.releaseEpoch(input.styleEpoch);
        continue;
      }
      if (measures == null) {
        kit.releaseEpoch(input.styleEpoch);
        return null;
      }
      _loaded = _Loaded(kit, generation, input, page, measures);
      return input;
    }
  }

  @override
  void release(NoteLayoutKit kit) => _drop();

  void _drop() {
    _token++;
    _measuring?.cancel();
    _measuring = null;
    final loaded = _loaded;
    _loaded = null;
    if (loaded != null) loaded.kit.releaseEpoch(loaded.input.styleEpoch);
  }

  /// Rolagem, margens 0, a altura e as fontes da página do livro no momento
  /// da medida, e a largura de que a tabela precisa.
  @override
  LayoutConfig configFor(
    NoteLayoutKit kit,
    BoxConstraints constraints,
    ChapterInput input,
  ) {
    final _Loaded(:page, :measures) = _loaded!;
    return _tableConfig(
      page,
      tableViewWidth(
        page: page.pageWidth,
        area: page.contentAreaFor(page.margins).width,
        min: measures.min,
        max: measures.max,
        maxConstraint: constraints.maxWidth,
      ),
      measures,
    );
  }

  @override
  void onLink(NoteLayoutKit kit, int spine, LinkEntry entry) =>
      kit.session.tapTableLink(spine, entry);

  @override
  void onLinkLongPress(
    NoteLayoutKit kit,
    int spine,
    LinkEntry entry, {
    required String text,
    required Rect? Function() anchorRect,
    required InteractionKind via,
  }) => kit.session.longPressLink(
    spine,
    entry,
    text: text,
    anchorRect: anchorRect,
    via: via,
    fromTable: true,
  );
}

LayoutConfig _tableConfig(
  LayoutConfig page,
  double width, [
  TableMeasures? measures,
]) => LayoutConfig(
  viewportWidth: width,
  viewportHeight: page.pageHeight,
  mode: ReadingMode.scroll,
  margins: const PageInsets.all(0),
  fonts: page.fonts,
  enlargedTable: EnlargedTable(pageWidth: page.pageWidth, measures: measures),
);

void _reportFailure(NoteLayoutKit kit, Object e) {
  try {
    kit.sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.error,
        code: DiagnosticCodes.readerLayoutFailed,
        message: 'Failed to lay out the table: $e',
      ),
    );
  } on Object {
    // Reportar não derruba a vista.
  }
}

/// O fragmento em mãos: vale no livro ([kit]) e no estilo ([generation]) em
/// que veio.
final class _Loaded {
  _Loaded(this.kit, this.generation, this.input, this.page, this.measures);

  final NoteLayoutKit kit;
  final int generation;
  final ChapterInput input;

  /// A página do livro com que as células foram medidas.
  final LayoutConfig page;
  final TableMeasures measures;

  bool isCurrentIn(NoteLayoutKit kit) =>
      identical(kit, this.kit) && generation == kit.session.styleGeneration;
}

/// Mede as células de [input] nas fatias do agendador do livro.
final class _MeasureJob {
  _MeasureJob(this.kit, ChapterInput input, int spine, LayoutConfig page)
    : _generation = kit.session.styleGeneration,
      _paginator = kit.paginatorFor(
        input,
        spine,
        _tableConfig(page, page.pageWidth),
      ) {
    kit.scheduler.addUrgentWork(_slice);
  }

  final NoteLayoutKit kit;
  final int _generation;
  final BookPaginator _paginator;
  final Completer<TableMeasures?> _result = Completer();

  /// As medidas; `null` se a medida falhou, foi cancelada ou é de um estilo
  /// que já mudou. Não completa se o livro fechar antes.
  Future<TableMeasures?> get result => _result.future;

  void cancel() => _finish(null);

  void _finish(TableMeasures? measures) {
    if (_result.isCompleted) return;
    _result.complete(measures);
    _paginator.dispose();
  }

  Future<bool> _slice(int budget) async {
    if (_result.isCompleted) return false;
    if (_generation != kit.session.styleGeneration) {
      cancel();
      return false;
    }
    try {
      final measures = await _paginator.measureTable(budgetMicros: budget);
      if (measures != null) _finish(measures);
    } on Object catch (e) {
      // Cancelada no meio, a falha é do cancelamento.
      if (_result.isCompleted) return false;
      cancel();
      _reportFailure(kit, e);
    }
    return !_result.isCompleted;
  }
}
