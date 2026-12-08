import 'package:flutter_readium/flutter_readium.dart';
import 'package:material_ui/material_ui.dart';

import 'bench_shell.dart';

/// Escala de fonte relativa ao padrão do leitor, pela API do leitor
/// (`EPUBPreferences.fontSize`). Task 18 (§7.4): na página do `small` que
/// começa em "Letter 1", 941 caracteres contra 1.015 do Galley (−7%, dentro
/// de ±15%): fica 1,0.
const double kFontScale = 1.0;

/// Leitor do host do `flutter_readium`: abre o EPUB pelo arquivo
/// (`launch.bookPath`) na posição inicial, tema claro e preferências padrão;
/// só o modo (paginado ou rolagem) e, se houver, a escala de fonte mudam.
class ReadiumReaderPage extends StatefulWidget {
  const ReadiumReaderPage({
    super.key,
    required this.launch,
    required this.background,
  });

  final BenchLaunch launch;
  final Color background;

  @override
  State<ReadiumReaderPage> createState() => _ReadiumReaderPageState();
}

class _ReadiumReaderPageState extends State<ReadiumReaderPage> {
  final FlutterReadium _readium = FlutterReadium();
  Publication? _publicacao;
  Object? _erro;

  @override
  void initState() {
    super.initState();
    // O widget nativo lê as preferências padrão ao ser criado: elas vão antes.
    _readium.setDefaultPreferences(
      EPUBPreferences(
        scroll: widget.launch.mode == BenchMode.scroll,
        fontSize: kFontScale == 1.0 ? null : kFontScale,
      ),
    );
    _abrir();
  }

  Future<void> _abrir() async {
    try {
      final pub = await _readium.openPublication(widget.launch.bookPath);
      if (mounted) setState(() => _publicacao = pub);
    } on Object catch (e) {
      debugPrint(
        'flutter_readium: falha ao abrir ${widget.launch.bookPath}: $e',
      );
      if (mounted) setState(() => _erro = e);
    }
  }

  @override
  void dispose() {
    _readium.closePublication();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pub = _publicacao;
    return ColoredBox(
      color: widget.background,
      child: pub != null
          ? ReadiumReaderWidget(publication: pub)
          : Center(
              child: _erro == null
                  ? null
                  : Text(
                      'Falha ao abrir: $_erro',
                      style: const TextStyle(color: Color(0xFF000000)),
                    ),
            ),
    );
  }
}
