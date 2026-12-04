import 'package:args/command_runner.dart';

/// Executa um cenário de medição.
///
/// Esqueleto: a implementação chega na Task 17.
final class RunCommand extends Command<int> {
  RunCommand() {
    argParser.addOption(
      'campaign',
      help: 'Campanha (pasta em results/).',
      mandatory: true,
    );
  }

  @override
  String get name => 'run';

  @override
  String get description => 'Executa um cenário de medição.';

  @override
  Future<int> run() => throw UnimplementedError('Task 17');
}
