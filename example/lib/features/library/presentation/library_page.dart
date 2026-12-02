import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/router.dart';
import '../../reader/presentation/reader_providers.dart';

/// Biblioteca mínima: lista o EPUB embutido; tocar nele abre o leitor.
class LibraryPage extends ConsumerWidget {
  /// Cria a tela.
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final book = ref.watch(bookProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Galley')),
      body: book.when(
        data: (b) => ListView(
          children: [
            ListTile(
              key: const Key('library-book'),
              leading: const Icon(Icons.menu_book),
              title: Text(b.metadata.title ?? 'Sem título'),
              subtitle: Text('${b.spine.items.length} capítulos'),
              onTap: () => context.push(readerPath),
            ),
          ],
        ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Erro: $error')),
      ),
    );
  }
}
