import 'package:args/command_runner.dart';

/// Reanalisa os brutos de uma campanha.
///
/// Esqueleto: a implementação chega na Task 17.
final class AnalyzeCommand extends Command<int> {
  AnalyzeCommand() {
    argParser.addOption(
      'campaign',
      help: 'Campanha (pasta em results/).',
      mandatory: true,
    );
  }

  @override
  String get name => 'analyze';

  @override
  String get description => 'Reanalisa os brutos de uma campanha.';

  @override
  Future<int> run() => throw UnimplementedError('Task 17');
}
