import 'package:flutter/services.dart';
import 'package:galley/galley.dart';
import 'package:material_ui/material_ui.dart';

/// Abre a folha de um link segurado: o texto dele e o que dá para fazer, sem
/// sair da página.
///
/// Uma nota (`NoteLink`) tem a folha própria (`showNoteSheet`).
Future<void> showLinkSheet(
  BuildContext context, {
  required ReaderLink link,
  required ValueChanged<DocumentPosition> onGoTo,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (_) => LinkSheet(link: link, onGoTo: onGoTo),
);

/// Conteúdo da folha do link: "Copiar endereço" ou "Ir para".
class LinkSheet extends StatelessWidget {
  /// Cria a folha.
  const LinkSheet({super.key, required this.link, required this.onGoTo});

  /// O link segurado.
  final ReaderLink link;

  /// Vai ao destino no livro; fecha a folha.
  final ValueChanged<DocumentPosition> onGoTo;

  @override
  Widget build(BuildContext context) {
    final address = switch (link) {
      ExternalLink(:final uri) => '$uri',
      InternalLink() || NoteLink() => null,
    };
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (link.text.isNotEmpty || address != null)
            ListTile(
              title: link.text.isEmpty
                  ? null
                  : Text(
                      link.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
              subtitle: address == null ? null : Text(address),
            ),
          switch (link) {
            ExternalLink(:final uri) => ListTile(
              key: const Key('link-copy'),
              leading: const Icon(Icons.copy),
              title: const Text('Copiar endereço'),
              onTap: () {
                Clipboard.setData(ClipboardData(text: '$uri'));
                Navigator.of(context).pop();
              },
            ),
            InternalLink(:final target) => _goTo(target),
            NoteLink(:final note) => _goTo(note.target),
          },
        ],
      ),
    );
  }

  Widget _goTo(DocumentPosition target) => ListTile(
    key: const Key('link-goto'),
    leading: const Icon(Icons.arrow_forward),
    title: const Text('Ir para'),
    onTap: () => onGoTo(target),
  );
}
