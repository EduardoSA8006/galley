import 'package:args/command_runner.dart';

/// Prepara a edição de benchmark dos livros (sem a capa só-imagem).
///
/// Esqueleto: a implementação chega na Task 3.
final class PrepareBooksCommand extends Command<int> {
  @override
  String get name => 'prepare-books';

  @override
  String get description =>
      'Prepara a edição de benchmark dos livros (sem a capa só-imagem).';

  @override
  Future<int> run() => throw UnimplementedError('Task 3');
}
