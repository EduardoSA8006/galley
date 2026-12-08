import 'dart:io';

import 'package:epub_view/epub_view.dart';
import 'package:material_ui/material_ui.dart';

import 'bench_shell.dart';

/// Escala de fonte relativa ao padrão do leitor. O `epub_view` não tem
/// preferência de fonte (o caminho seria `DefaultBuilderOptions.textStyle`).
/// Task 18 (igualdade de texto por tela, §7.4): em rolagem, no mesmo trecho
/// do `small`, a densidade do padrão (1,228 caractere por px de altura) é a
/// do Galley em rolagem (1,219), +1%: fica 1,0.
const double kFontScale = 1.0;

/// Leitor do host do `epub_view`: abre o EPUB pelo arquivo (`launch.bookPath`)
/// na posição inicial, tema claro e opções padrão. O pacote só tem rolagem
/// contínua: `BenchMode.paginated` mostra a mesma vista.
class EpubViewReaderPage extends StatefulWidget {
  const EpubViewReaderPage({
    super.key,
    required this.launch,
    required this.background,
  });

  final BenchLaunch launch;
  final Color background;

  @override
  State<EpubViewReaderPage> createState() => _EpubViewReaderPageState();
}

class _EpubViewReaderPageState extends State<EpubViewReaderPage> {
  late final EpubController _controller = EpubController(
    document: EpubDocument.openFile(File(widget.launch.bookPath)),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: widget.background,
    child: EpubView(
      controller: _controller,
      onDocumentError: (e) =>
          debugPrint('epub_view: falha ao abrir ${widget.launch.bookPath}: $e'),
    ),
  );
}
