import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:galley/galley.dart';

import '../domain/speech_engine.dart';
import 'reader_providers.dart';

/// Situação da leitura em voz alta.
enum ReadAloudStatus {
  /// Nada sendo lido.
  idle,

  /// Lendo.
  reading,

  /// Pausada (a frase atual recomeça ao continuar).
  paused,
}

/// Estado da leitura em voz alta.
@immutable
class ReadAloudState {
  /// Cria o estado.
  const ReadAloudState([this.status = ReadAloudStatus.idle]);

  /// Situação atual.
  final ReadAloudStatus status;

  /// Se há leitura em curso (lendo ou pausada).
  bool get active => status != ReadAloudStatus.idle;
}

/// Provedor da leitura em voz alta; morre com o leitor (para a fala).
final readAloudProvider =
    NotifierProvider.autoDispose<ReadAloudController, ReadAloudState>(
      ReadAloudController.new,
    );

/// Lê o livro em voz alta: frase a frase, com a página acompanhando e o
/// destaque por palavra. Começa na palavra do início da seleção ou, sem
/// ela, do início da página.
class ReadAloudController extends Notifier<ReadAloudState> {
  /// Contador de execuções: invalida o laço antigo ao parar ou recomeçar.
  int _run = 0;
  Sentence? _current;
  Completer<bool>? _sentenceDone;
  Completer<void>? _resume;
  bool _interrupted = false;
  StreamSubscription<({int start, int end})>? _progress;
  StreamSubscription<void>? _completed;

  SpeechEngine get _engine => ref.read(speechEngineProvider);

  @override
  ReadAloudState build() {
    final engine = ref.read(speechEngineProvider);
    ref.onDispose(() {
      _run++;
      _teardown();
      unawaited(engine.stop().then<void>((_) {}, onError: (Object _) {}));
    });
    return const ReadAloudState();
  }

  /// Começa a ler (recomeça, se já havia leitura).
  Future<void> start() async {
    final controller = ref.read(readerControllerProvider).value;
    if (controller == null) return;
    await stop();
    final run = ++_run;
    state = const ReadAloudState(ReadAloudStatus.reading);
    final from = controller.selection.value?.start ?? controller.value.position;
    if (from == null) {
      // Livro ainda sem posição (não abriu): nada a ler.
      state = const ReadAloudState();
      return;
    }
    _progress = _engine.progress.listen(_onProgress(controller));
    _completed = _engine.completed.listen((_) {
      if (!_interrupted) _finishSentence(true);
    });
    try {
      final reader = await controller.sentencesFrom(from);
      try {
        await _loop(controller, reader, run);
      } finally {
        await reader.dispose();
      }
    } on Object catch (e, s) {
      debugPrint('Falha na leitura em voz alta: $e\n$s');
    }
    if (run != _run) return;
    // Fim do livro (ou falha): apaga a faixa falada e volta ao repouso.
    controller.clearSpoken();
    _teardown();
    state = const ReadAloudState();
  }

  Future<void> _loop(
    GalleyController controller,
    SentenceReader reader,
    int run,
  ) async {
    while (run == _run) {
      final sentence = await reader.next();
      if (sentence == null || run != _run) return;
      _current = sentence;
      while (run == _run) {
        final finished = await _speak(controller, sentence);
        if (run != _run) return;
        if (finished) break;
        // Pausada: espera o "continuar" e repete a frase.
        final resume = _resume = Completer<void>();
        await resume.future;
      }
    }
  }

  /// Fala [sentence]; `true` se terminou, `false` se foi interrompida.
  Future<bool> _speak(GalleyController controller, Sentence sentence) async {
    final done = _sentenceDone = Completer<bool>();
    _interrupted = false;
    await controller.showSpoken(sentence.start, sentence.end);
    if (done.isCompleted) return done.future;
    await _engine.speak(sentence.text, language: sentence.language);
    return done.future;
  }

  void Function(({int start, int end})) _onProgress(
    GalleyController controller,
  ) => (word) {
    final s = _current;
    if (s == null || _interrupted) return;
    final length = s.text.length;
    final start = word.start.clamp(0, length);
    final end = word.end.clamp(start, length);
    // `follow: false`: o destaque por palavra não desfaz uma virada manual.
    unawaited(
      controller.showSpoken(
        s.positionAt(start),
        s.positionAt(end),
        follow: false,
      ),
    );
  };

  /// Pausa a fala; [resume] recomeça pela frase atual.
  Future<void> pause() async {
    if (state.status != ReadAloudStatus.reading) return;
    state = const ReadAloudState(ReadAloudStatus.paused);
    _interrupted = true;
    try {
      await _engine.stop();
    } finally {
      _finishSentence(false);
    }
  }

  /// Continua uma leitura pausada.
  void resume() {
    if (state.status != ReadAloudStatus.paused) return;
    state = const ReadAloudState(ReadAloudStatus.reading);
    _wake();
    _resume = null;
  }

  /// Para a leitura e apaga a faixa falada.
  Future<void> stop() async {
    if (!state.active) return;
    _run++;
    _interrupted = true;
    state = const ReadAloudState();
    _finishSentence(false);
    _wake();
    _teardown();
    try {
      await _engine.stop();
    } finally {
      // Mesmo que o motor falhe ao parar, a faixa falada some.
      ref.read(readerControllerProvider).value?.clearSpoken();
    }
  }

  /// Encerra a frase em curso, uma vez só: um `completed` repetido do motor
  /// ou um `pause` seguido de `stop` não podem completar duas vezes.
  void _finishSentence(bool finished) {
    final done = _sentenceDone;
    if (done != null && !done.isCompleted) done.complete(finished);
  }

  /// Acorda o laço pausado, uma vez só.
  void _wake() {
    final resume = _resume;
    if (resume != null && !resume.isCompleted) resume.complete();
  }

  void _teardown() {
    unawaited(_progress?.cancel());
    unawaited(_completed?.cancel());
    _progress = _completed = null;
    _current = null;
    _sentenceDone = null;
    _resume = null;
  }
}
