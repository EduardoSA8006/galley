import 'package:galley/galley.dart';
import 'package:material_ui/material_ui.dart';

/// Falha ao abrir o livro: o erro e "Voltar".
///
/// Serve tanto à falha do provedor (bytes que não são EPUB, antes de existir
/// controller) quanto ao `ReaderFailed` do controller.
class ReaderErrorView extends StatelessWidget {
  /// Cria a tela de erro para [error]; [onBack] sai do leitor.
  const ReaderErrorView({super.key, required this.error, required this.onBack});

  /// A causa: uma `GalleyException` ou qualquer outro erro.
  final Object error;

  /// Chamado ao tocar em "Voltar".
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final error = this.error;
    return ColoredBox(
      key: const Key('reader-failed'),
      color: Theme.of(context).colorScheme.surface,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48),
              const SizedBox(height: 16),
              Text(
                'Não foi possível abrir o livro',
                style: text.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              if (error is GalleyException) ...[
                Text('${error.runtimeType}', style: text.labelLarge),
                Text(error.message, textAlign: TextAlign.center),
              ] else
                Text('$error', textAlign: TextAlign.center),
              const SizedBox(height: 24),
              FilledButton(
                key: const Key('reader-back'),
                onPressed: onBack,
                child: const Text('Voltar'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// O que o leitor mostra por cima do `GalleyReader` em cada [ReaderStatus]:
/// progresso ao abrir, [ReaderErrorView] na falha, nada nos demais.
class ReaderStatusView extends StatelessWidget {
  /// Cria a vista para [status]; [onBack] sai do leitor.
  const ReaderStatusView({
    super.key,
    required this.status,
    required this.onBack,
  });

  /// Status atual do controller.
  final ReaderStatus status;

  /// Chamado ao tocar em "Voltar" na falha.
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => switch (status) {
    ReaderOpening() => const Center(
      child: CircularProgressIndicator(key: Key('reader-opening')),
    ),
    ReaderFailed(:final error) => ReaderErrorView(error: error, onBack: onBack),
    // Subtipos novos em versão menor do pacote caem aqui.
    _ => const SizedBox.shrink(),
  };
}
