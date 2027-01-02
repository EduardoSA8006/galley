/// Fonte dos capítulos do leitor (spec §8.1, §8.14.1): quem lê o EPUB, o
/// XML, a cascata e monta a árvore de caixas **fora** do isolate raiz e
/// entrega cada item do spine pronto para paginar. A interface mora no
/// domain (Dart puro); as implementações (`IsolateChapterSource`, a de
/// produção, e `InProcessChapterSource`, a dos testes) ficam em `data`.
library;

import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/estimate.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/reader/domain/toc_places.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/notes.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';

/// Prioridade de um pedido de capítulo. Dentro de cada prioridade, a fila é
/// FIFO.
enum ChapterPriority {
  /// O capítulo da página-alvo (e os da janela visível).
  target,

  /// O capítulo seguinte, pré-buscado.
  prefetch,

  /// O resto do livro (estatísticas, layout ocioso).
  background,
}

/// O que um `restyle` mudou.
enum RestyleKind {
  /// Só cores: o layout continua valendo; basta pedir as paletas novas
  /// ([ChapterSource.colors]).
  colorsOnly,

  /// Alguma métrica mudou: o paginador refaz o layout (`reconfigure`).
  metrics,
}

/// Tempo de um capítulo entregue (campo de depuração, para o benchmark da
/// Task 24): a espera na fila, o cálculo no worker e o tempo do envio do
/// pedido ao worker até a resposta chegar no raiz (cálculo + cópia +
/// desserialização).
final class ChapterTiming {
  /// Cria o registro.
  const ChapterTiming({
    required this.spine,
    required this.styleEpoch,
    required this.workerMicros,
    required this.replyMicros,
    this.queueMicros = 0,
    this.priority = ChapterPriority.target,
  });

  /// Item do spine.
  final int spine;

  /// Época do estilo entregue.
  final int styleEpoch;

  /// Tempo de cálculo no worker (µs).
  final int workerMicros;

  /// Do envio do pedido ao worker até a resposta no raiz (µs), sem a
  /// espera na fila.
  final int replyMicros;

  /// Espera na fila do raiz, do pedido ao envio ao worker (µs): o quanto
  /// o pedido esperou pelos que estavam à frente (e pelo em execução).
  final int queueMicros;

  /// A prioridade com que o pedido foi enviado ao worker (depois de
  /// qualquer `focus`).
  final ChapterPriority priority;

  @override
  String toString() =>
      'ChapterTiming(spine $spine, época $styleEpoch, ${priority.name}, '
      'fila $queueMicros µs, worker $workerMicros µs, resposta '
      '$replyMicros µs)';
}

/// O fragmento de uma nota: a árvore de caixas só da subárvore da nota
/// (sem o marcador e os links de volta), no estilo do capítulo dela.
final class NoteFragment {
  /// Cria o fragmento.
  const NoteFragment({
    required this.input,
    required this.target,
    required this.detection,
  });

  /// Documento e estilo do capítulo do alvo, com `boxes` do fragmento, a
  /// paleta e uma `styleEpoch` própria (aceita por `colors`).
  final ChapterInput input;

  /// O alvo da chamada: `(spine do alvo, elemento do alvo, 0)`.
  final DocumentPosition target;

  /// Como a nota foi reconhecida.
  final NoteDetection detection;
}

/// Entrega os capítulos de um livro aberto.
///
/// Os pedidos vão para uma fila por [ChapterPriority] (FIFO dentro dela) e
/// são atendidos um de cada vez. Só `GalleyException` sai dos `Future`:
/// `ResourceNotFoundException` (arquivo do capítulo ausente, com o mesmo
/// `path`), `InvalidPositionException` (índice fora do spine),
/// `WorkerFailedException` (o worker caiu: `fatal: false` só para o pedido
/// em execução na primeira queda; `fatal: true` depois da segunda) e
/// `BookClosedException` (depois de [dispose]). A exceção é
/// [colors] de uma época descartada, que lança `StateError` (erro de
/// programação: o layout daquela época já foi refeito).
abstract interface class ChapterSource {
  /// O capítulo [spine] pronto para paginar: documento, estilo, árvore de
  /// caixas, resumo, paleta e uma `styleEpoch` nova a cada chamada. Os
  /// diagnósticos do capítulo (leitura, folhas, casamento, caixas) saem em
  /// [diagnostics] antes do `Future` completar.
  Future<ChapterInput> chapter(
    int spine, {
    ChapterPriority priority = ChapterPriority.target,
  });

  /// O texto em ordem de leitura e a tabela de links de cada capítulo
  /// entregue por [chapter], emitido antes de o `Future` dele completar
  /// (vai na mesma resposta do worker). O mesmo objeto volta enquanto o
  /// texto não muda (um `restyle` que não mexe em `display`,
  /// `visibility`, `white-space` nem `vertical-align` não o refaz).
  Stream<ChapterReading> get readings;

  /// Os lugares do sumário em cada arquivo com entrada, na primeira vez que o
  /// worker o lê, por qualquer pedido (também um que falhou ou uma busca
  /// cancelada). Síncrono, na resposta que os trouxe, antes de o `Future` do
  /// pedido completar. Um worker recriado os manda de novo, iguais.
  Stream<TocPlaces> get tocPlaces;

  /// O texto de leitura do capítulo [spine] (sem montar caixas). Sai do
  /// cache do raiz quando o capítulo acabou de vir por [chapter] e não
  /// houve `restyle` desde então; senão pede ao worker, que só copia o
  /// texto se ele mudou.
  Future<ChapterReading> reading(
    int spine, {
    ChapterPriority priority = ChapterPriority.background,
  });

  /// O texto de leitura de [spine] que [reading] devolveria agora sem ir ao
  /// worker, ou `null`: fora do cache do raiz, ou ainda não conferido
  /// depois de um `restyle` (o texto pode ter mudado). Síncrono.
  ChapterReading? peekReading(int spine);

  /// O fragmento da nota chamada pelo `<a>` [callElement] do capítulo
  /// [spine], ou `null` se a chamada não leva a uma nota (link comum,
  /// alvo inexistente, extração vazia). [callSuperscript] é o sinal
  /// "sobrescrito" da chamada, calculado no raiz sobre o estilo dela.
  Future<NoteFragment?> noteFragment(
    int spine,
    int callElement, {
    required bool callSuperscript,
    ChapterPriority priority = ChapterPriority.target,
  });

  /// A tabela do elemento [tableElement] do capítulo [spine], sozinha: o
  /// documento, o estilo e a paleta do capítulo, a árvore de caixas só dela
  /// (a raiz é a `TableBox`) e uma `styleEpoch` própria (aceita por
  /// [colors]). `null` se o nó não é uma tabela.
  Future<ChapterInput?> tableFragment(
    int spine,
    int tableElement, {
    ChapterPriority priority = ChapterPriority.target,
  });

  /// O leitor está nos capítulos [spines]: os pedidos de capítulo `target`
  /// ainda na fila para outros capítulos são **rebaixados** a `background`
  /// (não cancelados: o paginador continua esperando por eles).
  void focus(Set<int> spines);

  /// O resumo do capítulo [spine] no estilo atual.
  Future<ChapterSummary> summary(int spine);

  /// A paleta do estilo **atual** do capítulo [spine] no espaço de índices
  /// de estilo da época [styleEpoch] (a com que as páginas foram postas),
  /// com prioridade `target`. Lança `StateError` se a época não é de um
  /// capítulo entregue por [chapter] desde o último [restyle] de métricas.
  Future<ChapterColors> colors(int spine, int styleEpoch);

  /// A estatística de texto de cada item do spine (em `background`), um
  /// por item, em ordem de chegada; fecha depois do último. Um capítulo
  /// ilegível dá uma estatística vazia.
  Stream<(int, ChapterStats)> stats();

  /// Busca [query] em cada item do spine, em `background`: um pedido por
  /// capítulo, com até `options.maxResults + 1` resultados cada (o `+ 1`
  /// diz se há mais), emitidos **em ordem de spine** (o que chega fora de
  /// ordem espera). Os pedidos entram na fila à frente das estatísticas
  /// ainda pendentes; um pedido `target` espera no máximo a busca de um
  /// capítulo.
  ///
  /// Cada chamada tem um `token` próprio (o de cada resultado). Um capítulo
  /// ilegível, ou cujo pedido se perdeu numa queda não fatal do worker, dá
  /// um resultado vazio com `failed`; uma falha fatal (ou o [dispose]) sai como erro e
  /// fecha o fluxo. Cancelar a assinatura tira da fila os pedidos ainda
  /// pendentes, e a resposta do pedido em execução é descartada.
  Stream<ChapterSearchResult> search(String query, SearchOptions options);

  /// Casa as citações de [bySpine] (item do spine → consultas), em
  /// `background`: um pedido por capítulo, com todas as consultas dele,
  /// emitidos **em ordem de chegada** (cada resultado traz o `spine`); fecha
  /// depois do último. Os pedidos entram na fila à frente das estatísticas
  /// ainda pendentes, como os da [search]; um pedido `target` espera no
  /// máximo o casamento de um capítulo.
  ///
  /// Cada chamada tem um `token` próprio (o de cada resultado). Um capítulo
  /// ilegível, ou cujo pedido se perdeu numa queda não fatal do worker, dá
  /// um resultado com `matches` todos `null` e `failed`; um capítulo fora de
  /// `[0, spine.length)` sai com os `null`, sem `failed` (não há pedido ao
  /// worker nem capítulo a ler); uma falha fatal (ou
  /// o [dispose]) sai como erro e fecha o fluxo. As consultas são copiadas
  /// na chamada: mudar [bySpine] depois não muda o lote. Cancelar a assinatura tira
  /// da fila os pedidos ainda pendentes, e a resposta do pedido em execução
  /// é descartada.
  Stream<ChapterQuoteResult> matchQuotes(Map<int, List<QuoteQuery>> bySpine);

  /// Os idiomas declarados no capítulo [spine] e o do livro.
  Future<Set<String>> languages(int spine);

  /// O elemento com `id` [id] no capítulo [spine], ou `null`.
  Future<int?> nodeOfId(int spine, String id);

  /// As dimensões das imagens em [paths] (`null` = ilegível).
  Future<Map<String, ImageSize?>> imageSizes(List<String> paths);

  /// Os bytes do recurso [path] (fontes já desofuscadas), ou `null` se
  /// ausente ou ilegível.
  Future<Uint8List?> resource(String path);

  /// O digest do recurso [path] para o cache de fontes, ou `null` se
  /// ausente: `<crc32 em hex minúsculo>-<tamanho descomprimido>` da entrada
  /// no diretório central do zip (o mesmo dado do `contentFingerprint`),
  /// sem ler o recurso. Distingue conteúdos, mas não é prova contra um EPUB
  /// forjado: a família interna traz o livro pelo `contentFingerprint`, que
  /// sai dos mesmos CRCs e tamanhos declarados. Um livro que os copie de
  /// outro tem a mesma família e o mesmo digest e, no mesmo processo, usa a
  /// fonte do primeiro.
  Future<String?> digest(String path);

  /// Troca as preferências e o ambiente de estilo: [RestyleKind.colorsOnly]
  /// se só as cores mudaram, o ambiente não invalida os casamentos guardados
  /// e o hash de layout dos capítulos guardados não muda; senão
  /// [RestyleKind.metrics] (e as épocas anteriores são descartadas).
  Future<RestyleKind> restyle(
    ReaderPreferences preferences,
    StyleEnvironment environment,
  );

  /// Diagnósticos do worker (cada um uma vez por livro) e os da
  /// supervisão (`reader.workerRestarted`, `reader.workerFailed`).
  Stream<Diagnostic> get diagnostics;

  /// Encerra o worker; os pedidos pendentes e os futuros completam com
  /// `BookClosedException`.
  Future<void> dispose();
}
