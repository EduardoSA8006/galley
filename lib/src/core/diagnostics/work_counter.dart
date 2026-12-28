/// Conta o trabalho de uma leitura (textos examinados, elementos visitados,
/// comparações), para os testes de tempo linear, que assim não dependem da
/// máquina nem da carga.
///
/// Quem conta chama [add] dentro de um `assert`: em release não custa nada, e
/// o contador fica em zero.
final class WorkCounter {
  /// O total até aqui.
  int steps = 0;

  /// Soma [count]; devolve sempre `true`, para caber num `assert`.
  bool add(int count) {
    steps += count;
    return true;
  }
}
