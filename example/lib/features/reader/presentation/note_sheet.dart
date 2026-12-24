import 'package:flutter/foundation.dart';
import 'package:galley/galley.dart';
import 'package:material_ui/material_ui.dart';

/// Abre o popup de uma nota de rodapé numa folha inferior.
///
/// O conteúdo é o `GalleyNoteView`, que consome o toque fora de link; quem
/// fecha a folha é a barreira da própria rota (toque fora) ou os botões. Uma
/// nota que cita outra (`NoteTapped` com `fromNote`) troca o conteúdo pelo
/// [current] sem fechar a folha.
Future<void> showNoteSheet(
  BuildContext context, {
  required GalleyController controller,
  required ValueListenable<ReaderNote> current,
  required ValueChanged<ReaderNote> onGoTo,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) =>
      NoteSheet(controller: controller, current: current, onGoTo: onGoTo),
);

/// Conteúdo da folha da nota: o texto e "Ir para a nota".
class NoteSheet extends StatelessWidget {
  /// Cria a folha.
  const NoteSheet({
    super.key,
    required this.controller,
    required this.current,
    required this.onGoTo,
  });

  /// Controller do leitor.
  final GalleyController controller;

  /// A nota mostrada agora.
  final ValueListenable<ReaderNote> current;

  /// Vai ao lugar da nota no livro; fecha a folha.
  final ValueChanged<ReaderNote> onGoTo;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ValueListenableBuilder<ReaderNote>(
        valueListenable: current,
        builder: (context, note, _) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: GalleyNoteView(
                    key: const Key('note-view'),
                    controller: controller,
                    note: note,
                    longPressTargets: const {LongPressTarget.link},
                    placeholder: const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: const Key('note-goto'),
                    onPressed: () => onGoTo(note),
                    child: const Text('Ir para a nota'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
