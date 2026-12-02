import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:galley/galley.dart';

/// App mínimo do modo `size`: idêntico ao de `without_galley`, exceto pela
/// dependência no `galley` e pelas linhas marcadas com `GALLEY`. Monta o
/// leitor inteiro (`GalleyController` + `GalleyReader`): o tree-shaking deixa
/// de tirar o layout, a pintura, o agendador e o worker, e o tamanho medido
/// é o de um app que de fato usa o Galley.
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
          : GalleyReader(controller: controller), // GALLEY
    ),
  );
}
