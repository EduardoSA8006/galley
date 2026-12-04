/// Recusa ou falha de um comando (o `main` imprime a mensagem e sai com 1).
final class CommandFailure implements Exception {
  const CommandFailure(this.message);

  final String message;

  @override
  String toString() => message;
}
