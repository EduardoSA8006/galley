import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:galley/galley.dart';

import '../data/book_repository.dart';
import '../data/flutter_tts_engine.dart';
import '../domain/reader_settings.dart';
import '../domain/saved_highlight.dart';
import '../domain/speech_engine.dart';

/// Repositório de livros.
final bookRepositoryProvider = Provider<BookRepository>(
  (ref) => const BookRepository(),
);

/// O motor de voz (os testes o trocam por um falso).
final speechEngineProvider = Provider<SpeechEngine>(
  (ref) => FlutterTtsEngine(),
);

/// Se há motor de voz nesta plataforma (esconde o botão de ler).
final speechAvailableProvider = FutureProvider<bool>(
  (ref) => ref.watch(speechEngineProvider).available,
);

/// Sem novas tentativas (o Riverpod 3 tenta de novo por padrão): bytes que
/// não são EPUB falham igual na próxima, e o leitor precisa mostrar o erro
/// logo, não um indicador de progresso por dezenas de segundos.
Duration? _noRetry(int _, Object _) => null;

/// O livro embutido, aberto uma vez e fechado quando o provedor morre.
final bookProvider = FutureProvider<EpubBook>((ref) async {
  final book = await ref.watch(bookRepositoryProvider).openSample();
  ref.onDispose(() => unawaited(book.close()));
  return book;
}, retry: _noRetry);

/// Resumo do livro embutido (metadados e capa), para a biblioteca e a página
/// de detalhes.
final bookInfoProvider = FutureProvider<EpubInfo>(
  (ref) => ref.watch(bookRepositoryProvider).readSampleInfo(),
);

/// Configurações de leitura (tema, fonte, margens, modo).
final readerSettingsProvider =
    NotifierProvider<ReaderSettingsNotifier, ReaderSettings>(
      ReaderSettingsNotifier.new,
    );

/// Dono das [ReaderSettings]: toda mudança é uma cópia nova.
class ReaderSettingsNotifier extends Notifier<ReaderSettings> {
  @override
  ReaderSettings build() => const ReaderSettings();

  /// Troca as configurações por `change(estado atual)`.
  void update(ReaderSettings Function(ReaderSettings current) change) =>
      state = change(state);
}

/// Posições salvas por livro, em JSON (só em memória; um app real gravaria
/// em disco ou num banco).
final savedPositionProvider =
    NotifierProvider<SavedPositionNotifier, Map<String, String>>(
      SavedPositionNotifier.new,
    );

/// Guarda a posição (`DocumentPosition.toJson`) e a altura da linha na tela
/// (`ReaderState.resumeAlignment`) serializadas, por identificador de livro.
class SavedPositionNotifier extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => const {};

  /// Salva a posição de leitura de [bookId], com a linha em [alignment]. Com o
  /// app já encerrado, não faz nada.
  void save(String bookId, DocumentPosition position, double alignment) {
    if (!ref.mounted) return;
    state = {
      ...state,
      bookId: jsonEncode({
        'position': position.toJson(),
        'alignment': alignment,
      }),
    };
  }

  /// A posição e a altura salvas de [bookId], ou `null` se nunca foi lida.
  ({DocumentPosition position, double alignment})? load(String bookId) {
    final json = state[bookId];
    if (json == null) return null;
    try {
      final saved = jsonDecode(json) as Map<String, Object?>;
      return (
        position: DocumentPosition.fromJson(saved['position']),
        alignment: (saved['alignment']! as num).toDouble(),
      );
    } on Object {
      return null;
    }
  }
}

/// Destaques do leitor (só em memória; um app real gravaria em disco ou num
/// banco). Aplicados ao `GalleyController.highlights` pelo
/// [readerControllerProvider].
final highlightsProvider =
    NotifierProvider<HighlightsNotifier, List<SavedHighlight>>(
      HighlightsNotifier.new,
    );

/// Dono da lista de [SavedHighlight].
class HighlightsNotifier extends Notifier<List<SavedHighlight>> {
  int _next = 0;

  @override
  List<SavedHighlight> build() => const [];

  /// Cria um destaque entre [start] e [end].
  void add({
    required DocumentPosition start,
    required DocumentPosition end,
    required HighlightStyle style,
    required String text,
  }) {
    state = [
      ...state,
      SavedHighlight(
        id: 'h${_next++}',
        start: start,
        end: end,
        style: style,
        text: text,
      ),
    ];
  }

  /// Remove o destaque [id].
  void remove(String id) => state = [
    for (final h in state)
      if (h.id != id) h,
  ];
}

/// O controller do leitor: criado ao entrar em `/reader`, descartado ao sair;
/// a falha do [bookProvider] chega aqui sem novas tentativas.
///
/// Abre o livro na posição salva, repassa as configurações (preferências e
/// layout novos a cada mudança) e salva a posição em cada `PositionSettled`
/// (nunca no `PageChanged`, que também sai na abertura) e também quando o app
/// vai para segundo plano (pausa ou ocultação) e ao sair do leitor, com o `resumePosition`. Junto
/// vai a altura da linha na tela (`resumeAlignment`).
final readerControllerProvider = FutureProvider.autoDispose<GalleyController>((
  ref,
) async {
  final book = await ref.watch(bookProvider.future);
  // O provedor pode ter sido descartado durante o `await` (o usuário saiu):
  // sem controller, nada a liberar.
  if (!ref.mounted) throw StateError('leitor descartado durante a abertura');
  final settings = ref.read(readerSettingsProvider);
  final controller = GalleyController(
    layout: settings.toLayout(),
    preferences: settings.toPreferences(),
  );
  // Lido já: no `onDispose` o `ref` não pode ser usado.
  final positions = ref.read(savedPositionProvider.notifier);
  final events = controller.events.listen((event) {
    if (event is PositionSettled) {
      positions.save(
        BookRepository.sampleId,
        event.position,
        controller.value.resumeAlignment,
      );
    }
  });
  void saveResume() {
    final position = controller.value.resumePosition;
    if (position == null) return;
    positions.save(
      BookRepository.sampleId,
      position,
      controller.value.resumeAlignment,
    );
  }

  final lifecycle = AppLifecycleListener(
    onPause: saveResume,
    onHide: saveResume,
  );
  ref.onDispose(() {
    // Um salto para a mesma posição noutra altura não emite `PositionSettled`.
    // O Riverpod não deixa mudar outro provedor dentro do `onDispose`: os
    // valores são lidos já e salvos logo depois.
    final ReaderState(:resumePosition, :resumeAlignment) = controller.value;
    if (resumePosition != null) {
      scheduleMicrotask(
        () => positions.save(
          BookRepository.sampleId,
          resumePosition,
          resumeAlignment,
        ),
      );
    }
    lifecycle.dispose();
    unawaited(events.cancel());
    controller.dispose();
  });
  ref.listen(readerSettingsProvider, (_, next) {
    controller
      ..preferences = next.toPreferences()
      ..layout = next.toLayout();
  });
  ref.listen(highlightsProvider, (_, next) {
    controller.highlights = [for (final h in next) h.toHighlight()];
  }, fireImmediately: true);
  final saved = positions.load(BookRepository.sampleId);
  // Sem `await`: o `open` espera o `GalleyReader` informar o tamanho.
  unawaited(
    controller
        .open(book, at: saved?.position, alignment: saved?.alignment ?? 0)
        .catchError(
          (Object e, StackTrace s) =>
              debugPrint('Falha inesperada ao abrir o livro: $e\n$s'),
        ),
  );
  return controller;
}, retry: _noRetry);

/// Cria o relógio que esconde as barras; os testes trocam por um à mão.
final barsTimerProvider = Provider<Timer Function(Duration, void Function())>(
  (ref) => Timer.new,
);

/// Barras do leitor (topo e rodapé): visíveis ao abrir, somem após 3 s.
final barsVisibleProvider = NotifierProvider.autoDispose<BarsNotifier, bool>(
  BarsNotifier.new,
);

/// Dono da visibilidade das barras e do relógio que as esconde.
class BarsNotifier extends Notifier<bool> {
  /// Tempo até as barras sumirem sozinhas.
  static const Duration hideDelay = Duration(seconds: 3);

  Timer? _timer;

  @override
  bool build() {
    ref.onDispose(() => _timer?.cancel());
    _schedule();
    return true;
  }

  void _schedule() {
    _timer?.cancel();
    _timer = ref.read(barsTimerProvider)(hideDelay, hide);
  }

  /// Mostra as barras e reinicia a contagem.
  void show() {
    state = true;
    _schedule();
  }

  /// Mostra as barras e as mantém (um painel está aberto).
  void hold() {
    _timer?.cancel();
    state = true;
  }

  /// Esconde as barras.
  void hide() {
    _timer?.cancel();
    state = false;
  }

  /// Alterna as barras (toque no centro).
  void toggle() => state ? hide() : show();
}
