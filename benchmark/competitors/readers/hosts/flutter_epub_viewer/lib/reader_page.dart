import 'dart:io';

import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';
import 'package:material_ui/material_ui.dart';

import 'bench_shell.dart';

/// Escala de fonte relativa ao padrão do leitor, pela API do leitor
/// (`EpubDisplaySettings.fontSize`, padrão 15, só inteiros). Task 18
/// (igualdade de texto por tela, §7.4), na página do `small` que começa em
/// "Letter 1" (Galley: 1.015 caracteres): 15 → 1.466 (+44%), 18 → 915
/// (−10%), 17 → 1.076 (+6%). Fica 17, o mais próximo.
const double kFontScale = 17 / 15;

/// Tamanho de fonte padrão do `EpubDisplaySettings` (px).
const int _fontePadrao = 15;

/// Leitor do host do `flutter_epub_viewer`: abre o EPUB pelo arquivo
/// (`launch.bookPath`) na posição inicial, tema do próprio livro (claro) e
/// configuração padrão; só o fluxo (paginado ou rolado) e, se houver, a
/// escala de fonte mudam.
class EpubViewerReaderPage extends StatefulWidget {
  const EpubViewerReaderPage({
    super.key,
    required this.launch,
    required this.background,
  });

  final BenchLaunch launch;
  final Color background;

  @override
  State<EpubViewerReaderPage> createState() => _EpubViewerReaderPageState();
}

class _EpubViewerReaderPageState extends State<EpubViewerReaderPage> {
  // A versão 2.x exige o controller; ele é criado e não é usado.
  final EpubController _controller = EpubController();
  late final EpubSource _fonte = EpubSource.fromFile(
    File(widget.launch.bookPath),
  );
  late final EpubDisplaySettings _config = EpubDisplaySettings(
    flow: widget.launch.mode == BenchMode.scroll
        ? EpubFlow.scrolled
        : EpubFlow.paginated,
    fontSize: kFontScale == 1.0
        ? _fontePadrao
        : (_fontePadrao * kFontScale).round(),
  );

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: widget.background,
    child: EpubViewer(
      epubController: _controller,
      epubSource: _fonte,
      displaySettings: _config,
    ),
  );
}
