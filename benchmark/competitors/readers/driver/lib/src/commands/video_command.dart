import 'package:args/command_runner.dart';

/// Monta o vídeo da landing a partir dos brutos.
///
/// Esqueleto: a implementação chega na Task 21.
final class VideoCommand extends Command<int> {
  VideoCommand() {
    argParser.addOption(
      'campaign',
      help: 'Campanha (pasta em results/).',
      mandatory: true,
    );
  }

  @override
  String get name => 'video';

  @override
  String get description => 'Monta o vídeo da landing a partir dos brutos.';

  @override
  Future<int> run() => throw UnimplementedError('Task 21');
}
