import 'package:args/command_runner.dart';

/// Compacta vídeos e traces como assets da release.
///
/// Esqueleto: a implementação chega na Task 20.
final class PackCommand extends Command<int> {
  PackCommand() {
    argParser.addOption(
      'campaign',
      help: 'Campanha (pasta em results/).',
      mandatory: true,
    );
  }

  @override
  String get name => 'pack';

  @override
  String get description => 'Compacta vídeos e traces como assets da release.';

  @override
  Future<int> run() => throw UnimplementedError('Task 20');
}
