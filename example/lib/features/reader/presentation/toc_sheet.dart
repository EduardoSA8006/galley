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

/// Conteúdo do sumário, com recuo por nível.
class TocSheet extends ConsumerWidget {
  /// Cria o sumário.
  const TocSheet({super.key, required this.controller});

  /// Controller do leitor.
  final GalleyController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      child: ListView.builder(
        key: const Key('toc-list'),
        shrinkWrap: true,
        itemCount: entries.length,
        itemBuilder: (context, i) {
          final (:entry, :depth) = entries[i];
          return ListTile(
            contentPadding: EdgeInsets.only(left: 16.0 + depth * 20, right: 16),
            title: Text(entry.label),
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
