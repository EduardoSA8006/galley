import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:galley/galley.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/router.dart';
import '../../reader/presentation/reader_providers.dart';

/// Detalhes do livro: capa, título, série, sinopse e assuntos, tudo vindo
/// dos metadados do `EpubInfo`; "Ler" abre o leitor.
class BookDetailsPage extends ConsumerWidget {
  /// Cria a tela.
  const BookDetailsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(bookInfoProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Detalhes')),
      body: info.when(
        data: (i) => _Details(info: i),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Erro: $error')),
      ),
    );
  }
}

class _Details extends StatelessWidget {
  const _Details({required this.info});

  final EpubInfo info;

  @override
  Widget build(BuildContext context) {
    final m = info.metadata;
    final text = Theme.of(context).textTheme;
    final series = m.series;
    final cover = info.coverImage;
    final facts = [m.publisher, m.language, m.isbn].nonNulls.join(' · ');
    // O "Ler" fica numa barra fixa embaixo: sempre visível, mesmo em telas
    // pequenas, e a ficha do livro rola por cima.
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Center(
                child: SizedBox(
                  height: 240,
                  child: cover != null && cover.isRaster
                      ? Image.memory(
                          cover.bytes,
                          cacheWidth: 600,
                          // Bytes que não decodificam: o mesmo ícone de livro.
                          errorBuilder: (_, _, _) => const Icon(
                            Icons.menu_book,
                            key: Key('cover-error'),
                            size: 120,
                          ),
                        )
                      : const Icon(
                          Icons.menu_book,
                          key: Key('cover-placeholder'),
                          size: 120,
                        ),
                ),
              ),
              const SizedBox(height: 16),
              Text(m.title ?? 'Sem título', style: text.headlineSmall),
              if (m.subtitle case final s?) Text(s, style: text.titleMedium),
              if (m.authors.isNotEmpty)
                Text(m.authors.map((a) => a.name).join(', ')),
              if (series != null)
                Text(
                  '${series.name}'
                  '${series.positionLabel == null ? '' : ' #${series.positionLabel}'}',
                ),
              if (facts.isNotEmpty) Text(facts, style: text.bodySmall),
              if (info.drmProtected)
                const Text('Protegido por DRM: a leitura não está disponível.'),
              const SizedBox(height: 16),
              if (m.descriptionText case final d?) Text(d),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                children: [
                  for (final s in m.subjects) Chip(label: Text(s.label)),
                ],
              ),
            ],
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('book-read'),
                onPressed: info.drmProtected
                    ? null
                    : () => context.push(readerPath),
                child: const Text('Ler'),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
