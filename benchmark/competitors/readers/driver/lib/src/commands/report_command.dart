import 'package:args/command_runner.dart';

/// Gera o report.md e o claims.json.
///
/// Esqueleto: a implementação chega na Task 15.
final class ReportCommand extends Command<int> {
  ReportCommand() {
    argParser.addOption(
      'campaign',
      help: 'Campanha (pasta em results/).',
      mandatory: true,
    );
  }

  @override
  String get name => 'report';

  @override
  String get description => 'Gera o report.md e o claims.json.';

  @override
  Future<int> run() => throw UnimplementedError('Task 15');
}
