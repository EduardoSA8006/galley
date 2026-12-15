// ignore_for_file: implementation_imports

import 'package:galley/src/engine.dart';

import 'bench.dart';
import 'peak_rss.dart';

/// Código de saída quando o benchmark lança uma exceção.
const int exitBenchFailure = 70;

/// Executa [bench] por [iterations] ciclos e devolve o código de saída.
///
/// Escreve `checksum=<int>` em [stdoutSink] em caso de sucesso. Qualquer
/// exceção de `setUp` ou `run` vira uma mensagem em [stderrSink] e o código
/// [exitBenchFailure]. O `tearDown` roda sempre (também após um `setUp`
/// parcial), e uma falha nele não esconde o erro original.
///
/// Com [timing], mede o tempo de relógio das iterações 2 a [iterations]
/// (a primeira esquenta caches e inicializações preguiçosas, e `setUp` fica
/// fora) e escreve `ns=<nanossegundos>` antes do checksum. Exige
/// [iterations] ≥ 2; senão lança [ArgumentError].
///
/// Entre o `setUp` e a primeira iteração, [settleHeap] esvazia a geração
/// nova (ver o motivo lá); [settle] falso pula esse passo. [ballast] > 0
/// deixa vivas, depois do `setUp`, essa quantidade de listas pequenas: é o
/// experimento de controle do modo `instructions` (um `setUp` que deixa o
/// heap noutro formato não pode mudar a contagem das iterações).
Future<int> runBench(
  Bench bench,
  int iterations, {
  required StringSink stdoutSink,
  required StringSink stderrSink,
  bool timing = false,
  bool settle = true,
  int ballast = 0,
}) async {
  if (timing && iterations < 2) {
    throw ArgumentError.value(iterations, 'iterations', 'timing exige ≥ 2');
  }
  final clock = Stopwatch();
  var checksum = 0;
  var code = 0;
  try {
    await bench.setUp();
    for (var i = 0; i < ballast; i++) {
      _ballast.add(<int>[i, i + 1]);
    }
    if (settle && !settleHeap()) {
      stderrSink.writeln('Aviso: settleHeap não viu a coleta da geração nova');
    }
    for (var i = 0; i < iterations; i++) {
      if (timing && i == 1) clock.start();
      checksum = await bench.run();
    }
    clock.stop();
  } on Object catch (e, st) {
    stderrSink.writeln('Falha no benchmark ${bench.id}: $e\n$st');
    code = exitBenchFailure;
  } finally {
    try {
      await bench.tearDown();
    } on Object catch (e) {
      if (code == 0) {
        stderrSink.writeln('Falha no tearDown de ${bench.id}: $e');
        code = exitBenchFailure;
      }
    }
  }
  _ballast.clear();
  if (code == 0) {
    if (timing) {
      final ns = (clock.elapsedTicks * 1e9 / clock.frequency).round();
      stdoutSink.writeln('ns=$ns');
    }
    stdoutSink.writeln('checksum=$checksum');
  }
  return code;
}

final List<Object> _ballast = <Object>[];

/// Destino das alocações de [settleHeap] (um campo global, para o AOT não
/// eliminar a alocação).
Object? _settleSink;

/// Rodadas de [settleHeap]: a 1ª coleta da geração nova copia o que é jovem
/// para o espaço de sobreviventes; a 2ª o promove ao heap velho.
const int _settleRounds = 2;

/// Teto de alocações por rodada de [settleHeap] (~8 GB de lixo), para nunca
/// ficar preso se a VM não coletar.
const int _settleMaxChunks = 1 << 22;

/// Deixa a geração nova vazia e o histórico do scavenger só com coletas de
/// lixo puro, para as iterações medidas partirem do mesmo estado do GC
/// qualquer que seja o `setUp`.
///
/// Sem isso, o que o `setUp` deixa vivo e em que ponto ele para de alocar
/// mudam a fase das coletas da geração nova nas iterações (quanto do
/// trabalho de cada iteração está vivo quando o scavenge acontece) e a
/// heurística de promoção antecipada: no `layout/table-large`, só deixar
/// ~20 mil listas pequenas vivas no `setUp` dava +2,4% de instruções por
/// iteração (PR #72 reprovou com +0,9% sem mudança no código medido). As
/// coletas que as próprias iterações provocam continuam na contagem; o
/// tamanho da geração nova é fixado pelas flags do modo `instructions`
/// (`deterministicVmOptions`), senão também dependeria do `setUp`.
///
/// Como o AOT não expõe um "coletar agora", aloca lixo até um objeto só
/// referido por um [WeakReference] sumir (sinal de que houve um scavenge),
/// duas vezes ([_settleRounds]).
///
/// Devolve `false` se alguma rodada bateu no teto sem ver a coleta.
bool settleHeap() {
  var collected = 0;
  for (var round = 0; round < _settleRounds; round++) {
    final probe = WeakReference(List<int>.filled(1, round));
    for (var i = 0; i < _settleMaxChunks && probe.target != null; i++) {
      _settleSink = List<Object?>.filled(256, null);
    }
    if (probe.target == null) collected++;
  }
  // Ler o campo impede o AOT de tratá-lo como só escrito e eliminar as
  // alocações.
  final allocated = _settleSink != null;
  _settleSink = null;
  return allocated && collected == _settleRounds;
}

/// Abre o EPUB em [path] com `EpubBook.open`, lê todos os recursos do spine e
/// escreve em [stdoutSink] `ns=<nanossegundos de abertura + leitura>`,
/// `rss=<pico de RSS no fim, de peakRssBytes>` e `checksum=<int>`.
///
/// Uma falha vira uma mensagem em [stderrSink] e [exitBenchFailure]. A
/// mensagem pode citar o caminho do arquivo; quem chama com livros privados
/// precisa filtrá-la.
Future<int> measureOpen(
  String path, {
  required StringSink stdoutSink,
  required StringSink stderrSink,
}) async {
  final clock = Stopwatch()..start();
  var checksum = 0;
  try {
    final book = await EpubBook.open(path);
    try {
      checksum =
          book.manifest.length +
          book.spine.items.length +
          book.metadata.titles.length;
      for (final item in book.spine.items) {
        checksum += (await book.resource(item.item.path)).length;
      }
    } finally {
      await book.close();
    }
  } on Object catch (e, st) {
    stderrSink.writeln('Falha ao abrir: $e\n$st');
    return exitBenchFailure;
  }
  clock.stop();
  final ns = (clock.elapsedTicks * 1e9 / clock.frequency).round();
  stdoutSink
    ..writeln('ns=$ns')
    ..writeln('rss=${peakRssBytes()}')
    ..writeln('checksum=$checksum');
  return 0;
}
