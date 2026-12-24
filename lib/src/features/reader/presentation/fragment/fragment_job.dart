/// O trabalho de mostrar um fragmento do livro (nota, tabela) fora do
/// leitor: pagina, lê a paleta e monta a pintura nas fatias do agendador do
/// livro. Quem o usa é a `FragmentView`.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';

/// O layout do fragmento numa largura: o paginador de um capítulo e as
/// faixas presas nele.
@internal
final class FragmentLayout {
  /// Layout de [input] (do capítulo [spine]) em [width] px por [paginator].
  FragmentLayout(this.input, this.spine, this.width, this.paginator);

  /// O fragmento, como veio do worker.
  final ChapterInput input;

  /// O capítulo de que o fragmento saiu.
  final int spine;

  /// A largura do layout, em px.
  final double width;

  /// O paginador do fragmento; é deste layout, que o descarta.
  final BookPaginator paginator;

  /// As faixas, na ordem, e o dono da retenção de cada uma.
  final List<PageContent> pages = [];
  final List<Object> _owners = [];

  /// A altura de cada faixa de [pages].
  final List<double> heights = [];

  /// O passo do paginador disse `complete`.
  bool stepped = false;

  /// As faixas estão todas presas.
  bool complete = false;
  bool _disposed = false;

  /// A soma das alturas das faixas.
  double get extent => heights.fold(0, (a, b) => a + b);

  /// O que o conteúdo ocupa na faixa contínua (coordenadas do fragmento): do
  /// topo da primeira linha, imagem ou caixa ao fim da última — as margens
  /// de fora do fragmento (a do `<p>`, a do `aside`) ficam de fora: o espaço
  /// em volta é do contêiner do app. Calculado quando as faixas estão presas.
  double top = 0;

  /// Ver [top].
  double bottom = 0;

  /// Altura do conteúdo.
  double get height => math.max(0, bottom - top);

  /// Calcula [top] e [bottom] pelas faixas.
  void measure() {
    var first = double.infinity;
    var last = double.negativeInfinity;
    var offset = 0.0;
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      final h = heights[i];
      void add(double a, double b) {
        final from = a.clamp(0.0, h);
        final to = b.clamp(0.0, h);
        if (to <= from) return;
        first = math.min(first, offset + from);
        last = math.max(last, offset + to);
      }

      for (final item in page.items) {
        switch (item) {
          case TextLinesItem(:final paragraph, :final firstLine, :final dy):
            if (paragraph < 0 || paragraph >= page.paragraphs.length) break;
            final p = page.paragraphs[paragraph];
            for (var l = 0; l < item.lineCount; l++) {
              final line = p.lineAt(firstLine + l);
              add(dy + line.top, dy + line.top + line.height);
            }
          case ImageItem(:final rect) || BoxDecorationItem(:final rect):
            add(rect.top, rect.bottom);
          case ListMarkerItem() || TableRegionItem():
            break;
        }
      }
      offset += h;
    }
    if (first > last) {
      top = bottom = 0;
    } else {
      top = first;
      bottom = last;
    }
  }

  /// Solta as faixas e o paginador.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final o in _owners) {
      paginator.retain(o, null);
    }
    paginator.dispose();
  }
}

/// O que está na tela: as faixas montadas de um layout, num tema.
@internal
final class FragmentShown {
  /// O conteúdo pronto de um trabalho.
  FragmentShown(
    this.layout,
    this.snapshots,
    this.context,
    this.colorGeneration,
  );

  /// O layout das faixas.
  final FragmentLayout layout;

  /// As faixas montadas, na ordem.
  final List<PageSnapshot> snapshots;

  /// O tema da pintura.
  final PagePaintContext context;

  /// A geração de cor da loja do livro com que as cores foram lidas.
  final int colorGeneration;

  /// Solta os parágrafos de pintura (o layout tem o próprio `dispose`).
  void disposeParagraphs() {
    for (final s in snapshots) {
      s.paragraphs.dispose();
    }
  }
}

/// Um trabalho de montagem nas fatias do agendador: pagina o fragmento
/// (se o layout não serve), lê a paleta e monta os parágrafos de pintura.
@internal
final class FragmentJob {
  /// Trabalho parado: roda quando [slice] vai ao agendador.
  FragmentJob({
    required this.kit,
    required this.layout,
    required this.context,
    required this.serial,
    required this.what,
    required this.onDone,
  });

  /// O que o trabalho usa do livro.
  final NoteLayoutKit kit;

  /// O layout a completar (ou já completo: só a pintura é montada).
  final FragmentLayout layout;

  /// O tema da pintura.
  final PagePaintContext context;

  /// Distingue as páginas deste trabalho no cache de `Picture`.
  final int serial;

  /// O que o fragmento é, no diagnóstico de falha ('note', 'table').
  final String what;

  /// Recebe as faixas prontas, que passam a ser de quem recebe.
  final void Function(FragmentJob job, List<PageSnapshot> snapshots) onDone;

  /// O trabalho parou: nada mais é feito nem entregue.
  bool cancelled = false;
  ChapterColors? _colors;
  int _colorGeneration = 0;
  final List<PageSnapshot> _snapshots = [];
  PagePaintParagraphsBuilder? _builder;

  /// A geração de cor com que a paleta foi lida.
  int get colorGeneration => _colorGeneration;

  /// Uma fatia de até [budget] µs; `true` enquanto falta trabalho.
  Future<bool> slice(int budget) async {
    if (cancelled) return false;
    final clock = kit.clock;
    final start = clock.elapsedMicros;
    int left() => math.max(1, budget - (clock.elapsedMicros - start));
    try {
      while (!cancelled) {
        final more = await _advance(left());
        if (cancelled) return false;
        if (!more) {
          onDone(this, List.of(_snapshots));
          _snapshots.clear();
          return false;
        }
        if (clock.elapsedMicros - start >= budget) return true;
      }
    } on Object catch (e) {
      // A vista fica no que estava (ou no `placeholder`); nada lança.
      cancel();
      try {
        kit.sink.report(
          Diagnostic(
            severity: DiagnosticSeverity.error,
            code: DiagnosticCodes.readerLayoutFailed,
            message: 'Failed to lay out the $what: $e',
          ),
        );
      } on Object {
        // Reportar não derruba a vista.
      }
    }
    return false;
  }

  /// Um passo; `false` quando tudo está pronto.
  Future<bool> _advance(int budget) async {
    final layout = this.layout;
    final paginator = layout.paginator;
    if (!layout.complete) {
      if (!layout.stepped) {
        final step = await paginator.step(
          target: const DocumentPosition(0, 0, 0),
          budgetMicros: budget,
        );
        if (step == LayoutStep.complete) layout.stepped = true;
        return true;
      }
      final n = layout.pages.length;
      if (n < paginator.index.length) {
        final page =
            paginator.pageIfReady(n) ??
            await paginator.preparePage(n, budgetMicros: budget);
        if (cancelled || page == null) return true;
        final owner = Object();
        paginator.retain(owner, page);
        layout._owners.add(owner);
        layout.pages.add(page);
        layout.heights.add(paginator.scrollStripHeightOf(n));
        return true;
      }
      layout
        ..measure()
        ..complete = true;
    }
    if (_colors == null) {
      _colors = await _palette();
      return true;
    }
    final i = _snapshots.length;
    if (i >= layout.pages.length) return false;
    final page = layout.pages[i];
    final builder = _builder ??= PagePaintParagraphsBuilder(
      page,
      _colors!,
      fallbackText: context.fallbackText,
      factory: kit.paintFactory,
      clock: kit.clock,
      continuous: true,
    );
    if (!builder.done) builder.step(budget);
    if (!builder.done) return true;
    _builder = null;
    _snapshots.add(
      PageSnapshot(
        key: PageKey(layout.spine, i, serial),
        colorGeneration: serial,
        content: page,
        colors: _colors!,
        paragraphs: builder.result,
        pageSize: ui.Size(layout.width, layout.heights[i]),
        paintContext: context,
      ),
    );
    return true;
  }

  /// A paleta do fragmento no tema atual: a que veio com ele até a
  /// primeira troca de tema do livro; depois, pedida ao worker pela época
  /// do fragmento (falhou: a que veio com ele).
  Future<ChapterColors> _palette() async {
    final input = layout.input;
    final own = input.colors ?? ChapterColors.empty();
    _colorGeneration = kit.colorGeneration;
    if (_colorGeneration == 0) return own;
    try {
      return await kit.source.colors(layout.spine, input.styleEpoch);
    } on Object {
      return own;
    }
  }

  /// Para e solta o que já foi montado (o [layout] fica).
  void cancel() {
    if (cancelled) return;
    cancelled = true;
    _builder?.dispose();
    _builder = null;
    for (final s in _snapshots) {
      s.paragraphs.dispose();
    }
    _snapshots.clear();
  }
}
