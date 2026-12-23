[Português](../pt-BR/text-to-speech.md)

# Text to speech

Galley gives you the book's sentences in reading order, each with its place in the book. Your app speaks them with the speech engine of its choice (for example, `flutter_tts`); Galley has no speech engine and no audio dependency.

## Read aloud

<!-- snippet: text_to_speech.dart#read-aloud -->
```dart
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
```

- `sentencesFrom(position)` returns a `SentenceReader` that starts at the beginning of the word at `position` (in Chinese, Japanese and Korean text, at the character itself). Here it starts at the top of the page on screen.
- `next()` returns the next `Sentence`, crossing chapters, and `null` at the end of the book.
- `text` is what to speak. `language` is the sentence's language (the `lang` of its element, otherwise the book's language), useful to pick a voice.
- `showSpoken` draws the sentence in the reader. If it is not on screen, the reader turns the page (or scrolls) to it and emits a `PageChanged` with origin `speech`. `clearSpoken` removes it. Every call to `showSpoken` also emits a `ReaderInteraction` with kind `speech`, even when the page does not turn (and also in word-by-word mode).

`speak` must complete when the engine has finished the sentence, not when it starts it.

## Pause and stop

Galley keeps no playback state: pausing and resuming are up to your app. To stop, call `dispose` on the `SentenceReader`: a pending `next` returns `null` and the loop above ends. To resume, create a new reader from the sentence where speech stopped (its `start`).

If the user turns the page during speech, the reader does not pull them back; the next `showSpoken` of a sentence outside the view does.

## Speech and idle time

Speech counts as reading activity: each `showSpoken` call emits `ReaderInteraction(speech)` (see [Page events](reading.md#page-events)), so an app that measures idle time does not treat a listener as absent (see [Active reading time](reading.md#active-reading-time)). An app with its own speech that does not call `showSpoken` reports it itself:

<!-- snippet: text_to_speech.dart#own-speech -->
```dart
controller.reportInteraction(InteractionKind.speech);
```

Tapping a note while speech is playing still opens the note.

## Errors

- `sentencesFrom` throws `BookClosedException` without an open book (or after `dispose` of the controller) and `InvalidPositionException` for a position outside the spine.
- `next` throws `BookClosedException` if the book closes during reading.
- A chapter that became unavailable in this session (it brought the layout worker down repeatedly, or exceeds the `ZipLimits` caps, see [Diagnostics and errors](diagnostics-and-errors.md)) is skipped: `next` goes on to the next chapter, and `sentencesFrom` with a position in it starts at the next chapter.
- If any other chapter fails to load, the error is thrown by `sentencesFrom` (for the starting chapter) or by `next`. `next` stays on the chapter, and calling it again retries; to skip the chapter, create a new reader from a position after it.

## What is read

`SpeechOptions` chooses what to skip. By default, note calls and note bodies (`skipNotes`) and ruby annotations (`skipRubyAnnotations`) are skipped, and image alternative text (`readImageAlt`) is not read. The links that return from a note are never read, and whitespace is collapsed.

<!-- snippet: text_to_speech.dart#options -->
```dart
return controller.sentencesFrom(
  position,
  options: const SpeechOptions(skipNotes: false, readImageAlt: true),
);
```

## Word by word

If the engine reports the word being spoken as offsets in the text it received, `Sentence.positionAt` turns them into positions in the book:

<!-- snippet: text_to_speech.dart#word -->
```dart
unawaited(
  controller.showSpoken(
    sentence.positionAt(wordStart),
    sentence.positionAt(wordEnd),
    follow: false,
  ),
);
```

With `follow: false` the reader does not turn the page, so a page the user turned stays put.

The spoken range's color derives from the theme; `ReaderTheme.speechHighlight` overrides it (see [Themes and preferences](themes-and-preferences.md)). Changing it does not repaginate.
