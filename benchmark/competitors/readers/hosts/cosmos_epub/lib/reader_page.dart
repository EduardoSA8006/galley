import 'package:cosmos_epub/cosmos_epub.dart';
import 'package:material_ui/material_ui.dart';

import 'bench_shell.dart';

/// Escala de fonte relativa ao padrão do leitor; ajustada só na Task 18.
/// O `cosmos_epub` guarda tamanho de fonte próprio (`get_storage`): a Task 18
/// decide como aplicá-la.
const double kFontScale = 1.0;

/// Leitor do host do `cosmos_epub`: abre o EPUB pelo arquivo (`launch.bookPath`)
/// com `openLocalBook`, tema, fonte e opções padrão. O pacote empurra a própria
/// rota (`ShowEpub`); esta página só dispara a abertura e fica por baixo.
/// `CosmosEpub.initialize()` entra no fluxo de abertura (conta no tempo).
class CosmosEpubReaderPage extends StatefulWidget {
  const CosmosEpubReaderPage({
    super.key,
    required this.launch,
    required this.background,
  });

  final BenchLaunch launch;
  final Color background;

  @override
  State<CosmosEpubReaderPage> createState() => _CosmosEpubReaderPageState();
}

class _CosmosEpubReaderPageState extends State<CosmosEpubReaderPage> {
  @override
  void initState() {
    super.initState();
    _abrir();
  }

  Future<void> _abrir() async {
    try {
      await CosmosEpub.initialize();
      if (!mounted) return;
      await CosmosEpub.openLocalBook(
        localPath: widget.launch.bookPath,
        context: context,
        bookId: 'bench',
      );
    } on Object catch (e) {
      debugPrint('cosmos_epub: falha ao abrir ${widget.launch.bookPath}: $e');
    }
  }

  @override
  Widget build(BuildContext context) => ColoredBox(color: widget.background);
}
