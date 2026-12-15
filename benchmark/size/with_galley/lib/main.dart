import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:galley/galley.dart';

/// App mínimo do modo `size`: idêntico ao de `without_galley`, exceto pela
/// dependência no `galley` e pelas linhas marcadas com `GALLEY`. Monta o
/// leitor inteiro (`GalleyController` + `GalleyReader`, a seleção e o
/// `GalleyNoteView`): o tree-shaking deixa de tirar o layout, a pintura, o
/// agendador, o worker, a seleção e as notas, e o tamanho medido é o de um
/// app que de fato usa o Galley. O bloco entre `GALLEY begin` e
/// `GALLEY end` monta o leitor; o `without_galley` tem no lugar dele um
/// bloco com os mesmos widgets de framework, sem o Galley.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final bytes = (await rootBundle.load('assets/empty.epub')).buffer
      .asUint8List();
  var result = '';
  GalleyController? controller; // GALLEY
  try {
    final book = await EpubBook.fromBytes(bytes); // GALLEY
    controller = GalleyController(); // GALLEY
    await controller.open(book); // GALLEY
    result = '${book.metadata.title}'; // GALLEY
    // A busca e as frases (TTS) entram no tamanho medido. // GALLEY
    final search = controller.search('a'); // GALLEY
    final sentences = await controller.sentencesFrom(
      // GALLEY
      const DocumentPosition(0, 0, 0), // GALLEY
    ); // GALLEY
    final first = await sentences.next(); // GALLEY
    result =
        '$result ${first?.text.length} ${(await search.done).total}'; // GALLEY
  } on Object catch (e) {
    result = '$e';
  }
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child:
          controller ==
              null // GALLEY
          ? Text(result)
          : _reader(controller), // GALLEY
    ),
  );
}

// GALLEY begin
/// O leitor, a seleção corrente e a nota tocada (o app de verdade põe a nota
/// num balão; aqui basta ela estar na árvore).
Widget _reader(GalleyController controller) => StreamBuilder<ReaderEvent>(
  stream: controller.events,
  builder: (context, event) => Stack(
    children: [
      GalleyReader(controller: controller),
      ValueListenableBuilder<ReaderSelection?>(
        valueListenable: controller.selection,
        builder: (context, selection, _) => Text(selection?.text ?? ''),
      ),
      if (event.data case final NoteTapped tapped)
        GalleyNoteView(controller: controller, note: tapped.note),
    ],
  ),
);
// GALLEY end
