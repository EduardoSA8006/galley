import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../domain/speech_engine.dart';

/// [SpeechEngine] sobre o `flutter_tts`.
class FlutterTtsEngine implements SpeechEngine {
  /// Cria o motor; o [FlutterTts] só nasce no primeiro uso.
  FlutterTtsEngine();

  FlutterTts? _tts;
  final StreamController<({int start, int end})> _progress =
      StreamController.broadcast();
  final StreamController<void> _completed = StreamController.broadcast();

  FlutterTts get _engine {
    final existing = _tts;
    if (existing != null) return existing;
    final tts = _tts = FlutterTts();
    tts
      ..setProgressHandler((text, start, end, word) {
        _progress.add((start: start, end: end));
      })
      ..setCompletionHandler(() => _completed.add(null))
      // Um erro de síntese não pode travar a leitura: segue como se a
      // frase tivesse terminado.
      ..setErrorHandler((_) => _completed.add(null));
    return tts;
  }

  @override
  Future<bool> get available async {
    try {
      await _engine.getLanguages;
      return true;
    } on MissingPluginException {
      // Plataforma sem implementação (Linux).
      return false;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> speak(String text, {String? language}) async {
    final engine = _engine;
    if (language != null) {
      try {
        await engine.setLanguage(language);
      } on Object {
        // Idioma que o motor não conhece: fala no padrão dele.
      }
    }
    await engine.speak(text);
  }

  @override
  Future<void> stop() async {
    await _engine.stop();
  }

  @override
  Stream<({int start, int end})> get progress => _progress.stream;

  @override
  Stream<void> get completed => _completed.stream;
}
