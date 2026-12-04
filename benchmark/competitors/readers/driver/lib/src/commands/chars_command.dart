import 'package:args/command_runner.dart';

/// Conta os caracteres visíveis por tela de cada leitor (§7.4).
///
/// Esqueleto: a implementação chega na Task 18.
final class CharsCommand extends Command<int> {
  @override
  String get name => 'chars';

  @override
  String get description =>
      'Conta os caracteres visíveis por tela de cada leitor (§7.4).';

  @override
  Future<int> run() => throw UnimplementedError('Task 18');
}
