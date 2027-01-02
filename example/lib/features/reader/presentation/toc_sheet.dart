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
    // Linhas de altura fixa: dá para abrir a lista no meio sem montar o que
    // vem antes.
    final extent = 32 + MediaQuery.textScalerOf(context).scale(24);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.7;
    final last = math.max(0.0, entries.length * extent - maxHeight);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: ListView.builder(
        key: const Key('toc-list'),
        // Com duas linhas antes da atual, à vista.
        controller: _scroll ??= ScrollController(
          initialScrollOffset: ((current - 2) * extent).clamp(0, last),
        ),
        shrinkWrap: true,
        itemExtent: extent,
        itemCount: entries.length,
        itemBuilder: (context, i) {
          final (:entry, :depth) = entries[i];
          return ListTile(
            selected: i == current,
            contentPadding: EdgeInsets.only(left: 16.0 + depth * 20, right: 16),
            title: Text(
              entry.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () {
              controller.goToTocEntry(entry);
              Navigator.of(context).pop();
            },
          );
        },
      ),
    );
  }
}
