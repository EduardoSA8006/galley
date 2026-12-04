import 'package:args/command_runner.dart';

/// Confere aparelho, condições e ferramentas; grava a sessão.
///
/// Esqueleto: a implementação chega na Task 16.
final class DoctorCommand extends Command<int> {
  DoctorCommand() {
    argParser.addOption(
      'campaign',
      help: 'Campanha (pasta em results/).',
      mandatory: true,
    );
  }

  @override
  String get name => 'doctor';

  @override
  String get description =>
      'Confere aparelho, condições e ferramentas; grava a sessão.';

  @override
  Future<int> run() => throw UnimplementedError('Task 16');
}
