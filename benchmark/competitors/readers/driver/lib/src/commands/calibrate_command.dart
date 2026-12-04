import 'package:args/command_runner.dart';

/// Calibra o medidor de tempo e os limiares no aparelho.
///
/// Esqueleto: a implementação chega na Task 18.
final class CalibrateCommand extends Command<int> {
  CalibrateCommand() {
    argParser.addOption(
      'campaign',
      help: 'Campanha (pasta em results/).',
      mandatory: true,
    );
  }

  @override
  String get name => 'calibrate';

  @override
  String get description =>
      'Calibra o medidor de tempo e os limiares no aparelho.';

  @override
  Future<int> run() => throw UnimplementedError('Task 18');
}
