// ignore_for_file: implementation_imports

import 'dart:typed_data';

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
/// Com [settle] e sem [timing] (modo `instructions`), [settler] (padrão:
/// [settleHeap]) roda entre o `setUp` e a primeira iteração; se ele devolver
/// `false` ou lançar, a execução falha com [exitBenchFailure] e a causa no
/// [stderrSink], em vez de medir com o heap no estado do `setUp`. O
/// `bench_runner` só liga [settle] com as flags do modo `instructions` (ver
/// [settleHeapApplies]). Com [timing] (modo `ab`) ele nunca roda: o tempo
/// mede como antes do `settleHeap` (ver o README do benchmark). Um [ballast]
/// positivo deixa vivas, depois do `setUp`, essa quantidade de listas
/// pequenas: é o experimento de controle do modo `instructions` (um `setUp`
/// que deixa o heap noutro formato não pode mudar a contagem das iterações).
Future<int> runBench(
  Bench bench,
  int iterations, {
  required StringSink stdoutSink,
  required StringSink stderrSink,
  bool timing = false,
  bool settle = false,
  int ballast = 0,
  bool Function() settler = settleHeap,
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
    if (settle && !timing && !settler()) {
      throw StateError(
        'settleHeap não viu a coleta esperada da VM; a medição não '
        'isolaria o estado do heap deixado pelo setUp',
      );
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

/// Se o `bench_runner` com o ambiente [environment] deve chamar
/// [settleHeap]: só quando o GC roda sem marcação concorrente
/// (`--no_concurrent_mark` em `DART_VM_OPTIONS`, como nas flags do modo
/// `instructions`). Com a marcação concorrente (flags padrão: `ab`, testes,
/// execução manual) a sonda do mark-sweep não funciona no AOT (o alvo de um
/// [WeakReference] promovido não é limpo, nem depois de ~300 mark-sweeps
/// seguidos) e o `settleHeap` falharia.
bool settleHeapApplies(Map<String, String> environment) =>
    (environment['DART_VM_OPTIONS'] ?? '')
        .split(',')
        .map((f) => f.trim())
        .contains('--no_concurrent_mark');

/// Destino das alocações de [settleHeap] (um campo global, para o AOT não
/// eliminar a alocação).
Object? _settleSink;

/// Coletas da geração nova de cada passo de [settleHeap]: a 1ª copia o que
/// é jovem para o espaço de sobreviventes, a 2ª o promove ao heap velho.
const int _youngRounds = 2;

/// Teto de alocações por coleta esperada em [settleHeap], para nunca ficar
/// preso se a VM não coletar (~8 GB de lixo na geração nova, ~4 GB no heap
/// velho).
const int _youngMaxChunks = 1 << 22;
const int _oldMaxChunks = 1 << 12;

/// Blocos de 256 posições (~2 KiB) vivos que levam a geração nova ao tamanho
/// máximo (~48 MB; a VM cresce 2 → 8 → 32 MB quando muito sobrevive, e não
/// encolhe).
const int _growChunks = 24 << 10;

/// Tamanho dos blocos de lixo do heap velho: acima do limite de alocação
/// da geração nova (256 KiB), a VM os põe direto no heap velho.
const int _oldChunkBytes = 1 << 20;

/// Põe o GC num estado que não depende do `setUp` antes das iterações
/// medidas: geração nova no tamanho máximo e vazia, histórico do scavenger
/// só com coletas de lixo puro e um mark-sweep logo antes (o limite do heap
/// velho passa a ser "vivo agora + folga", não "o que o `setUp` já gastou da
/// folga").
///
/// Sem isso, o que o `setUp` deixa vivo e em que ponto ele para de alocar
/// mudam a fase das coletas da geração nova nas iterações (quanto do
/// trabalho de cada iteração está vivo quando o scavenge acontece), a
/// heurística de promoção antecipada (que olha as duas últimas coletas) e
/// se um mark-sweep cai ou não dentro das iterações medidas: no
/// `layout/table-large`, só deixar ~20 mil listas pequenas vivas no `setUp`
/// dava +2,4% de instruções por iteração, e em 65 dos 108 benchmarks a
/// mesma mudança passava de 0,5%. As coletas que as próprias iterações provocam
/// continuam na contagem. Só para o modo `instructions` (GC sem marcação
/// concorrente, `deterministicVmOptions`): no `ab` não roda (ver [runBench]).
///
/// Como o AOT não expõe um "coletar agora", cada coleta é provocada
/// alocando lixo até sumir um objeto só referido por um [WeakReference]:
/// um objeto jovem some no scavenge; um já promovido, só no mark-sweep.
///
/// Devolve `false` se alguma etapa bateu no teto sem ver a coleta.
bool settleHeap() {
  var ok = true;
  // Sem isto, o tamanho da geração nova dependeria da sobrevivência das
  // coletas do `setUp`. Cada bloco aponta para o anterior: tudo fica vivo.
  for (var i = 0; i < _growChunks; i++) {
    _settleSink = List<Object?>.filled(256, null)..[0] = _settleSink;
  }
  // Promove o que o `setUp` deixou vivo e o objeto que sinaliza o
  // mark-sweep.
  _settleSink = List<int>.filled(1, 0);
  final oldWeak = WeakReference(_settleSink!);
  ok &= _collectYoung(_youngRounds, keep: _settleSink);
  for (var i = 0; i < _oldMaxChunks && oldWeak.target != null; i++) {
    _settleSink = Uint8List(_oldChunkBytes);
  }
  ok &= oldWeak.target == null;
  // Esvazia de novo a geração nova e deixa no histórico do scavenger só as
  // duas coletas de lixo puro.
  ok &= _collectYoung(_youngRounds * 2);
  // Ler o campo impede o AOT de tratá-lo como só escrito e eliminar as
  // alocações.
  ok &= _settleSink != null;
  _settleSink = null;
  return ok;
}

/// Provoca [rounds] coletas da geração nova; `false` se alguma não veio.
///
/// [keep] fica vivo (referido pelo lixo mais recente) durante as coletas.
bool _collectYoung(int rounds, {Object? keep}) {
  for (var round = 0; round < rounds; round++) {
    final probe = WeakReference(List<int>.filled(1, round));
    for (var i = 0; i < _youngMaxChunks && probe.target != null; i++) {
      _settleSink = List<Object?>.filled(256, keep);
    }
    if (probe.target != null) return false;
  }
  return true;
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
