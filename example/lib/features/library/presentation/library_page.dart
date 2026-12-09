import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:galley/galley.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/router.dart';
import '../../reader/presentation/reader_providers.dart';

/// Biblioteca mínima: lista o EPUB embutido com capa, título e autores
/// (vindos de `EpubBook.readInfo`); tocar nele abre os detalhes.
class LibraryPage extends ConsumerWidget {
  /// Cria a tela.
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(bookInfoProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Galley')),
      body: info.when(
        data: (i) => ListView(
          children: [
            ListTile(
              key: const Key('library-book'),
              leading: _Cover(cover: i.coverImage),
              title: Text(i.metadata.title ?? 'Sem título'),
              subtitle: Text(i.metadata.authors.map((a) => a.name).join(', ')),
              trailing: i.drmProtected
                  ? const Icon(Icons.lock, key: Key('library-drm'))
                  : null,
              onTap: () => context.push(bookPath),
            ),
          ],
        ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Erro: $error')),
      ),
    );
  }
}

/// Miniatura da capa; um ícone quando não há capa, ela é vetorial ou os
/// bytes não decodificam.
class _Cover extends StatelessWidget {
  const _Cover({required this.cover});

  final EpubCoverImage? cover;

  @override
  Widget build(BuildContext context) {
    final image = cover;
    return SizedBox(
      width: 40,
      child: image != null && image.isRaster
          ? Image.memory(
              image.bytes,
              cacheWidth: 120,
              fit: BoxFit.cover,
              // Bytes que não decodificam: o mesmo ícone de livro.
              errorBuilder: (_, _, _) =>
                  const Icon(Icons.menu_book, key: Key('cover-error')),
            )
          : const Icon(Icons.menu_book),
    );
  }
}
