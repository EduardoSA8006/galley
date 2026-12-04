/// Contrato do motor de síntese de voz do app. O Galley não depende de
/// nenhum motor: quem fala é o app (aqui, o `flutter_tts` na camada `data/`).
abstract interface class SpeechEngine {
  /// Se o motor existe nesta plataforma (no Linux, por exemplo, o
  /// `flutter_tts` não tem implementação e o botão de ler some).
  Future<bool> get available;

  /// Fala [text] no idioma [language] (BCP 47, ou `null` para o padrão do
  /// motor). Completa quando a fala foi entregue ao motor, não quando
  /// termina: o fim vem em [completed].
  Future<void> speak(String text, {String? language});

  /// Interrompe a fala em curso.
  Future<void> stop();

  /// Palavra que está sendo falada: deslocamentos `[start, end)` no texto
  /// passado a [speak].
  Stream<({int start, int end})> get progress;

  /// A fala em curso terminou.
  Stream<void> get completed;
}
