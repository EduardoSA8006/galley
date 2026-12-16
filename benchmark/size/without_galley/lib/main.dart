import 'dart:async';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';

/// App mínimo do modo `size`: idêntico ao de `with_galley`, exceto pela
/// dependência no `galley`, pelas linhas marcadas com `GALLEY` (aqui, a que
/// sobra no lugar delas) e pelo bloco entre `GALLEY begin` e `GALLEY end`.
/// Lá o bloco monta o leitor; aqui monta os mesmos widgets de framework que
/// o `with_galley` põe em volta dele (`StreamBuilder`, `Stack`,
/// `ValueListenableBuilder`), para que o delta medido seja só o do Galley.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final bytes = (await rootBundle.load('assets/empty.epub')).buffer
      .asUint8List();
  var result = '';
  try {
    result = '${bytes.length}'; // GALLEY
  } on Object catch (e) {
    result = '$e';
  }
  runApp(
    Directionality(textDirection: TextDirection.ltr, child: _shell(result)),
  );
}

// GALLEY begin
/// Os wrappers do leitor do `with_galley`, em volta de um `Text`.
Widget _shell(String result) {
  final events = StreamController<Object>.broadcast();
  final selection = ValueNotifier<String?>(null);
  return StreamBuilder<Object>(
    stream: events.stream,
    builder: (context, event) => Stack(
      children: [
        Text(result),
        ValueListenableBuilder<String?>(
          valueListenable: selection,
          builder: (context, text, _) => Text(text ?? ''),
        ),
        if (event.data case final String text) Text(text),
      ],
    ),
  );
}
// GALLEY end
