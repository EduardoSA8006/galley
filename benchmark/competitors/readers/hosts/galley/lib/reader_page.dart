import 'package:galley/galley.dart';
import 'package:material_ui/material_ui.dart';

import 'bench_shell.dart';

/// Escala da fonte do leitor (1.0 = padrão); ajustada só na Task 18.
const double kFontScale = 1.0;

/// Leitor do host Galley: abre o EPUB pelo arquivo, na posição inicial.
class GalleyReaderPage extends StatefulWidget {
  const GalleyReaderPage({
    super.key,
    required this.launch,
    required this.background,
  });

  final BenchLaunch launch;
  final Color background;

  @override
  State<GalleyReaderPage> createState() => _GalleyReaderPageState();
}

class _GalleyReaderPageState extends State<GalleyReaderPage> {
  late final GalleyController _controller;
  EpubBook? _book;
  bool _descartado = false;

  @override
  void initState() {
    super.initState();
    _controller = GalleyController(
      layout: GalleyLayout(
        mode: widget.launch.mode == BenchMode.scroll
            ? ReadingMode.scroll
            : ReadingMode.singlePage,
      ),
    );
    _abrir();
  }

  Future<void> _abrir() async {
    final book = await EpubBook.open(widget.launch.bookPath);
    if (_descartado) {
      await book.close();
      return;
    }
    _book = book;
    await _controller.open(book);
  }

  @override
  void dispose() {
    _descartado = true;
    _controller.dispose();
    _book?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: widget.background,
    child: GalleyReader(
      controller: _controller,
      transition: PageTransitions.slide,
    ),
  );
}
