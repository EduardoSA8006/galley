[English](../en/text-to-speech.md)

# Leitura em voz alta

O Galley entrega as frases do livro em ordem de leitura, cada uma com o seu lugar no livro. Quem fala é o app, com o motor de voz que preferir (por exemplo, o `flutter_tts`); o Galley não tem motor de voz nem dependência de áudio.

## Ler em voz alta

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

- `sentencesFrom(position)` devolve um `SentenceReader` que começa no início da palavra em `position` (em texto chinês, japonês e coreano, no próprio caractere). Aqui ele começa no topo da página na tela.
- `next()` devolve a próxima `Sentence`, passando de um capítulo para o outro, e `null` no fim do livro.
- `text` é o que falar. `language` é o idioma da frase (o `lang` do elemento, senão o idioma do livro), útil para escolher a voz.
- `showSpoken` destaca a frase no leitor. Se ela não está na tela, o leitor vira a página (ou rola) até ela e emite um `PageChanged` com origem `speech`. `clearSpoken` tira o destaque. Cada chamada de `showSpoken` também emite um `ReaderInteraction` do tipo `speech`, mesmo sem virar a página (e também no modo palavra por palavra).

`speak` deve completar quando o motor terminar de falar a frase, não quando começar.

## Pausar e parar

O Galley não guarda estado de reprodução: pausar e retomar ficam com o app. Para parar, chame `dispose` no `SentenceReader`: um `next` pendente devolve `null` e o laço acima termina. Para retomar, crie um leitor novo a partir da frase em que a fala parou (o `start` dela).

Se o usuário virar a página durante a fala, o leitor não o puxa de volta; o próximo `showSpoken` de uma frase fora da tela puxa.

## Fala e ociosidade

A fala conta como atividade de leitura: cada chamada de `showSpoken` emite `ReaderInteraction(speech)` (veja [Eventos de página](reading.md#eventos-de-página)), então um app que mede ociosidade não trata quem está ouvindo como ausente (veja [Tempo de leitura ativa](reading.md#tempo-de-leitura-ativa)). Um app com fala própria que não chama `showSpoken` a relata por conta própria:

<!-- snippet: text_to_speech.dart#own-speech -->
```dart
controller.reportInteraction(InteractionKind.speech);
```

Um toque numa nota durante a fala continua abrindo a nota.

## Erros

- `sentencesFrom` lança `BookClosedException` sem livro aberto (ou depois do `dispose` do controller) e `InvalidPositionException` para uma posição fora do spine.
- `next` lança `BookClosedException` se o livro fechar durante a leitura.
- Um capítulo que ficou indisponível nesta sessão (derrubou o worker de layout repetidas vezes, ou passa dos tetos do `ZipLimits`, veja [Diagnósticos e erros](diagnostics-and-errors.md)) é pulado: o `next` segue para o capítulo seguinte, e o `sentencesFrom` com uma posição nele começa no capítulo seguinte.
- Se qualquer outro capítulo não carregar, o erro é lançado pelo `sentencesFrom` (no capítulo de partida) ou pelo `next`. O `next` fica no capítulo, e chamar de novo tenta outra vez; para pular o capítulo, crie um leitor novo a partir de uma posição depois dele.

## O que é lido

`SpeechOptions` escolhe o que pular. Por padrão, as chamadas e os corpos de nota (`skipNotes`) e as anotações de ruby (`skipRubyAnnotations`) são pulados, e o texto alternativo das imagens (`readImageAlt`) não é lido. Os links que voltam de uma nota nunca são lidos, e os espaços em branco são colapsados.

<!-- snippet: text_to_speech.dart#options -->
```dart
return controller.sentencesFrom(
  position,
  options: const SpeechOptions(skipNotes: false, readImageAlt: true),
);
```

## Palavra por palavra

Se o motor informa a palavra que está falando como deslocamentos no texto que recebeu, `Sentence.positionAt` os converte em posições no livro:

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

Com `follow: false` o leitor não vira a página, e uma página que o usuário virou fica onde está.

A cor do trecho falado vem do tema; `ReaderTheme.speechHighlight` a substitui (veja [Temas e preferências](themes-and-preferences.md)). Trocá-la não repagina.
