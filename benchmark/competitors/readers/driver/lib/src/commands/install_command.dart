import 'package:args/command_runner.dart';

/// Instala os APKs e empurra os livros para o aparelho.
///
/// Esqueleto: a implementação chega na Task 16.
final class InstallCommand extends Command<int> {
  InstallCommand() {
    argParser.addOption(
      'campaign',
      help: 'Campanha (pasta em results/).',
      mandatory: true,
    );
  }

  @override
  String get name => 'install';

  @override
  String get description =>
      'Instala os APKs e empurra os livros para o aparelho.';

  @override
  Future<int> run() => throw UnimplementedError('Task 16');
}
