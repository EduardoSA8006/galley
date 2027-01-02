import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:galley/galley.dart';
import 'package:material_ui/material_ui.dart';

import 'reader_providers.dart';

/// Abre o sumário numa folha inferior; tocar numa entrada leva o leitor até
/// ela (`goToTocEntry`) e fecha a folha.
Future<void> showTocSheet(
  BuildContext context, {
  required GalleyController controller,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => TocSheet(controller: controller),
);

/// Até quantas linhas um título ocupa; o resto vira reticências.
const int _maxLines = 2;

double _leftOf(int depth) => 16.0 + depth * 20;

/// A altura da linha de cada entrada, com o título em [width].
List<double> _extentsOf(
  BuildContext context,
  List<({NavPoint entry, int depth})> entries,
  double width,
) {
  final painter = TextPainter(
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: _maxLines,
    ellipsis: '\u2026',
  );
  // O estilo do título de um `ListTile`.
  final style = Theme.of(context).textTheme.bodyLarge;
  final extents = <double>[];
  for (final (:entry, :depth) in entries) {
    painter
      ..text = TextSpan(text: entry.label, style: style)
      ..layout(maxWidth: math.max(0, width - _leftOf(depth) - 16));
    extents.add(painter.height + 32);
  }
  painter.dispose();
  return extents;
}

/// Onde a lista abre: duas linhas acima da [current], sem passar do fim.
double _offsetOf(int current, List<double> extents, double viewport) {
  double sum(Iterable<double> heights) => heights.fold(0, (a, b) => a + b);
  final last = math.max(0.0, sum(extents) - viewport);
  return math.min(sum(extents.take(math.max(0, current - 2))), last);
}

/// Conteúdo do sumário, com recuo por nível: a entrada em que a leitura está
/// fica marcada, e a lista abre nela.
class TocSheet extends ConsumerStatefulWidget {
  /// Cria o sumário.
  const TocSheet({super.key, required this.controller});

  /// Controller do leitor.
  final GalleyController controller;

  @override
  ConsumerState<TocSheet> createState() => _TocSheetState();
}

class _TocSheetState extends ConsumerState<TocSheet> {
  ScrollController? _scroll;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final book = ref.watch(bookProvider).value;
    final entries = <({NavPoint entry, int depth})>[];
    void walk(List<NavPoint> points, int depth) {
      for (final p in points) {
        entries.add((entry: p, depth: depth));
        walk(p.children, depth + 1);
      }
    }

    walk(book?.navigation.toc ?? const [], 0);
    if (entries.isEmpty) {
      return const SizedBox(
        height: 160,
        child: Center(child: Text('Este livro não tem sumário.')),
      );
    }
    // A entrada do estado é a própria instância do sumário do livro.
    final reading = controller.value.chapter?.tocEntry;
    final current = entries.indexWhere((e) => identical(e.entry, reading));
    final maxHeight = MediaQuery.sizeOf(context).height * 0.7;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // A altura de cada linha é medida antes: dá para abrir a lista na
          // entrada atual sem montar o que vem acima dela.
          final extents = _extentsOf(context, entries, constraints.maxWidth);
          return ListView.builder(
            key: const Key('toc-list'),
            controller: _scroll ??= ScrollController(
              initialScrollOffset: _offsetOf(current, extents, maxHeight),
            ),
            shrinkWrap: true,
            itemExtentBuilder: (i, _) => i < extents.length ? extents[i] : null,
            itemCount: entries.length,
            itemBuilder: (context, i) {
              final (:entry, :depth) = entries[i];
              return ListTile(
                selected: i == current,
                contentPadding: EdgeInsets.only(
                  left: _leftOf(depth),
                  right: 16,
                ),
                title: Text(
                  entry.label,
                  maxLines: _maxLines,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () {
                  controller.goToTocEntry(entry);
                  Navigator.of(context).pop();
                },
              );
            },
          );
        },
      ),
    );
  }
}
