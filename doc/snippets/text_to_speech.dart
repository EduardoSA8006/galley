import 'dart:async';

import 'package:galley/galley.dart';

Future<void> readAloud(
  GalleyController controller,
  Future<void> Function(String text, String? language) speak,
) async {
  // #docregion read-aloud
  final position = controller.value.position;
  if (position == null) return;
  final sentences = await controller.sentencesFrom(position);
  try {
    for (
      var sentence = await sentences.next();
      sentence != null;
      sentence = await sentences.next()
    ) {
      await controller.showSpoken(sentence.start, sentence.end);
      await speak(sentence.text, sentence.language);
    }
  } finally {
    controller.clearSpoken();
    await sentences.dispose();
  }
  // #enddocregion read-aloud
}

Future<SentenceReader> withOptions(
  GalleyController controller,
  DocumentPosition position,
) {
  // #docregion options
  return controller.sentencesFrom(
    position,
    options: const SpeechOptions(skipNotes: false, readImageAlt: true),
  );
  // #enddocregion options
}

void onWord(
  GalleyController controller,
  Sentence sentence,
  int wordStart,
  int wordEnd,
) {
  // #docregion word
  unawaited(
    controller.showSpoken(
      sentence.positionAt(wordStart),
      sentence.positionAt(wordEnd),
      follow: false,
    ),
  );
  // #enddocregion word
}

void onSpeechProgress(GalleyController controller) {
  // #docregion own-speech
  controller.reportInteraction(InteractionKind.speech);
  // #enddocregion own-speech
}
