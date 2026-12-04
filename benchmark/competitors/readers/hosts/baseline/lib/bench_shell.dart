import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Casca comum dos hosts do comparativo. Este arquivo é idêntico, byte a
/// byte, em todos os hosts (o teste de consistência da Task 16 confere); só `reader_page.dart` muda.

/// Modo de execução pedido pelo driver (extra `mode` da intent).
enum BenchMode { paginated, scroll, delay, blank }

/// Argumentos de lançamento vindos da activity.
final class BenchLaunch {
  const BenchLaunch({
    required this.book,
    required this.mode,
    required this.autoOpen,
    required this.filesDir,
  });

  /// Id do livro (`small`, `large`, `ja`, `ar`); nulo quando não informado.
  final String? book;
  final BenchMode mode;

  /// Se verdadeiro, o leitor abre sozinho no primeiro quadro.
  final bool autoOpen;

  /// `getExternalFilesDir(null)` da activity.
  final String filesDir;

  /// Caminho do EPUB no aparelho.
  String get bookPath => '$filesDir/books/$book.epub';
}

const _canal = MethodChannel('galleybench/launch');

/// Lê os argumentos de lançamento pelo canal da activity.
Future<BenchLaunch> readLaunch() async {
  final args = await _canal.invokeMapMethod<String, Object?>('launchArgs');
  final modo = args?['mode'] as String?;
  return BenchLaunch(
    book: args?['book'] as String?,
    // Só a ausência do modo cai no padrão; valor inválido falha alto.
    mode: modo == null ? BenchMode.paginated : BenchMode.values.byName(modo),
    autoOpen: (args?['autoOpen'] as bool?) ?? false,
    filesDir: (args?['filesDir'] as String?) ?? '',
  );
}

/// Inicia o app do host: lê o lançamento e mostra a casca.
void runBench({
  required Color background,
  required Widget Function(BenchLaunch) reader,
}) {
  WidgetsFlutterBinding.ensureInitialized();
  readLaunch().then(
    (launch) => runApp(
      BenchApp(background: background, launch: launch, reader: reader),
    ),
  );
}

/// App da casca: tela inicial com o botão "Abrir" e a rota do leitor.
class BenchApp extends StatelessWidget {
  const BenchApp({
    super.key,
    required this.background,
    required this.launch,
    required this.reader,
  });

  final Color background;
  final BenchLaunch launch;
  final Widget Function(BenchLaunch) reader;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(brightness: Brightness.light),
    home: _Inicial(background: background, launch: launch, reader: reader),
  );
}

class _Inicial extends StatefulWidget {
  const _Inicial({
    required this.background,
    required this.launch,
    required this.reader,
  });

  final Color background;
  final BenchLaunch launch;
  final Widget Function(BenchLaunch) reader;

  @override
  State<_Inicial> createState() => _InicialState();
}

class _InicialState extends State<_Inicial> {
  @override
  void initState() {
    super.initState();
    if (widget.launch.autoOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _abrir();
      });
    }
  }

  void _abrir() {
    // Sem transição de rota (o padrão do Android leva 450 ms e poria um piso
    // em `text-stable` em todos os hosts): o leitor aparece no mesmo quadro.
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        // Opaca: a tela inicial deixa de ser construída e pintada sob o leitor.
        opaque: true,
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => Scaffold(
          backgroundColor: widget.background,
          body: widget.reader(widget.launch),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: widget.background,
    body: SafeArea(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 96),
          child: SizedBox(
            width: 240,
            height: 64,
            child: FilledButton(
              key: const Key('abrir'),
              onPressed: _abrir,
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    ),
  );
}
