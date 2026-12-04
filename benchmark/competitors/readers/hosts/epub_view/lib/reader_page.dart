import 'dart:io';

import 'package:epub_view/epub_view.dart';
import 'package:material_ui/material_ui.dart';

import 'bench_shell.dart';

/// Escala de fonte relativa ao padrão do leitor; ajustada só na Task 18.
/// O `epub_view` não tem preferência de fonte: a Task 18 decide como aplicá-la
/// (ex.: `DefaultBuilderOptions.textStyle`).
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
