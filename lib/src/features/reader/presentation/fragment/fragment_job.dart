/// O trabalho de mostrar um fragmento do livro (nota, tabela) fora do
/// leitor: pagina, lê a paleta e monta a pintura nas fatias do agendador do
/// livro. Quem o usa é a `FragmentView`.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show TextDirection;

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

  final List<String> _texts = [];
  TextDirection? _direction;

  /// O texto de leitura das faixas, na ordem, e a direção dominante.
  late final (String, TextDirection) semantics = (
    _texts.join('\n'),
    _direction ?? TextDirection.ltr,
  );

  /// Onde cada faixa começa, a partir da primeira.
  late final List<double> tops = () {
    final tops = <double>[];
    var top = 0.0;
    for (final h in heights) {
      tops.add(top);
      top += h;
    }
    return tops;
  }();

  /// A primeira e a última faixa entre [from] e [to] px do topo da primeira;
  /// fora do conteúdo, a mais próxima. Só depois de [complete].
  (int, int) stripsBetween(double from, double to) {
    var first = 0;
    while (first < pages.length - 1 && tops[first + 1] <= from) {
      first++;
    }
    var last = first;
    while (last < pages.length - 1 && tops[last + 1] < to) {
      last++;
    }
    return (first, last);
  }

  /// O passo do paginador disse `complete`.
  bool stepped = false;

  /// As faixas estão todas presas.
  bool complete = false;
  bool _disposed = false;

  /// A soma das alturas das faixas.
  late final double extent = heights.fold(0, (a, b) => a + b);

  /// O que o conteúdo ocupa na faixa contínua (coordenadas do fragmento): do
  /// topo da primeira linha, imagem ou caixa ao fim da última — as margens
  /// de fora do fragmento (a do `<p>`, a do `aside`) ficam de fora: o espaço
  /// em volta é do contêiner do app. Calculado quando as faixas estão presas.
  double top = 0;

  /// Ver [top].
  double bottom = 0;

  /// Altura do conteúdo.
  double get height => math.max(0, bottom - top);

  int _measured = 0;
  double _offset = 0;
  bool _hasContent = false;

  /// Lê a próxima faixa de [pages] para [top], [bottom] e [semantics];
  /// `false` quando não há mais nenhuma. Uma por vez: num fragmento de
  /// milhares de linhas, todas juntas não cabem numa fatia.
  bool measureNext() {
    if (_measured >= pages.length) return false;
    final page = pages[_measured];
    final h = heights[_measured];
    _measured++;
    void add(double a, double b) {
      final from = a.clamp(0.0, h);
      final to = b.clamp(0.0, h);
      if (to <= from) return;
      top = _hasContent ? math.min(top, _offset + from) : _offset + from;
      bottom = _hasContent ? math.max(bottom, _offset + to) : _offset + to;
      _hasContent = true;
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
    _offset += h;
    final data = pageSemanticsDataOf(page);
    if (data != null && data.text.isNotEmpty) {
      _texts.add(data.text);
      _direction ??= data.textDirection;
    }
    return true;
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

/// O que está na tela: as faixas montadas de um layout, num tema. As faixas
/// que faltam são montadas depois ([FragmentJob.strip]).
@internal
final class FragmentShown {
  /// O conteúdo pronto de um trabalho.
  FragmentShown(
    this.layout,
    this.snapshots,
    this.context,
    this.colors,
    this.colorGeneration,
    this.serial,
  );

  /// O layout das faixas.
  final FragmentLayout layout;

  /// As faixas montadas, pela posição no layout.
  final Map<int, PageSnapshot> snapshots;

  /// As faixas que não montaram: não são tentadas de novo neste conteúdo.
  final Set<int> failed = {};

  /// O tema da pintura.
  final PagePaintContext context;

  /// A paleta das faixas.
  final ChapterColors colors;

  /// A geração de cor da loja do livro com que as cores foram lidas.
  final int colorGeneration;

  /// Ver [FragmentJob.serial].
  final int serial;

  /// Solta os parágrafos de pintura (o layout tem o próprio `dispose`).
  void disposeParagraphs() {
    for (final s in snapshots.values) {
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
    required this.range,
    required this.onDone,
    required this.onFailed,
    this.bookBackground = false,
  });

  /// Trabalho parado que monta só a faixa [strip] do que já está na tela.
  FragmentJob.strip({
    required this.kit,
    required FragmentShown shown,
    required int strip,
    required this.what,
    required this.onDone,
    required this.onFailed,
  }) : bookBackground = false,
       layout = shown.layout,
       context = shown.context,
       serial = shown.serial,
       range = ((_) => (strip, strip)),
       _colors = shown.colors,
       _colorGeneration = shown.colorGeneration;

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

  /// O fundo é o que há atrás do fragmento no livro, com os dos ancestrais
  /// dele, e não só o da página.
  final bool bookBackground;

  /// A primeira e a última faixa a montar do layout completo; lida a cada
  /// passo, porque a parte à vista anda durante o trabalho.
  final (int, int) Function(FragmentLayout layout) range;

  /// Recebe o conteúdo pronto, que passa a ser de quem recebe. Num trabalho
  /// de uma faixa ([FragmentJob.strip]), só com ela.
  final void Function(FragmentJob job, FragmentShown shown) onDone;

  /// O trabalho falhou e parou; não é chamado se ele foi cancelado antes.
  final void Function(FragmentJob job) onFailed;

  /// Parou porque falhou: o mesmo pedido falharia de novo.
  bool failed = false;

  /// O trabalho parou: nada mais é feito nem entregue.
  bool cancelled = false;
  ChapterColors? _colors;
  int _colorGeneration = 0;
  final Map<int, PageSnapshot> _snapshots = {};
  PagePaintParagraphsBuilder? _builder;

  /// A faixa de [_builder].
  int _building = 0;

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
          onDone(
            this,
            FragmentShown(
              layout,
              Map.of(_snapshots),
              context,
              _colors!,
              _colorGeneration,
              serial,
            ),
          );
          _snapshots.clear();
          return false;
        }
        if (clock.elapsedMicros - start >= budget) return true;
      }
    } on Object catch (e) {
      // Cancelado no meio, a falha é do cancelamento.
      if (cancelled) return false;
      // A vista fica no que estava (ou no `placeholder`); nada lança.
      cancel();
      failed = true;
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
      onFailed(this);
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
      if (layout.measureNext()) return true;
      layout.complete = true;
    }
    if (_colors == null) {
      final colors = await _palette();
      final input = layout.input;
      final root = input.boxes?.root;
      _colors = bookBackground && root != null
          ? colors.behind(
              root.node,
              layoutStyles: input.styled,
              tree: input.document.tree,
              fallback: context.fallbackBackground,
            )
          : colors;
      return true;
    }
    if (_builder == null) {
      if (layout.pages.isEmpty) return false;
      final (first, last) = range(layout);
      var next = first;
      while (next <= last && _snapshots.containsKey(next)) {
        next++;
      }
      if (next > last) return false;
      _building = next;
    }
    final i = _building;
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
    _snapshots[i] = PageSnapshot(
      key: PageKey(layout.spine, i, serial),
      colorGeneration: serial,
      content: page,
      colors: _colors!,
      paragraphs: builder.result,
      pageSize: ui.Size(layout.width, layout.heights[i]),
      paintContext: context,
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
    for (final s in _snapshots.values) {
      s.paragraphs.dispose();
    }
    _snapshots.clear();
  }
}
