import 'package:cosmos_epub/cosmos_epub.dart';
import 'package:material_ui/material_ui.dart';

import 'bench_shell.dart';

/// Escala de fonte relativa ao padrão do leitor (o `cosmos_epub` guarda o
/// tamanho próprio no `get_storage`, padrão 17). Task 18 (§7.4): fica 1,0 e
/// a diferença vai para as diferenças de condição, porque não é de tamanho
/// de fonte: o pacote mantém as quebras de linha do XHTML de origem (metade
/// das linhas sai curta), e na 2ª página de prosa do `small` mostra 890
/// caracteres contra 1.318 do Galley (−32%). Compensar com fonte menor
/// deixaria as letras bem menores que as dos outros leitores.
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

/// Inicialização única por processo: um app real inicializa uma vez. A abertura
/// fria espera por ela (conta no tempo); as aberturas quentes reaproveitam.
Future<bool>? _inicializacao;

class _CosmosEpubReaderPageState extends State<CosmosEpubReaderPage> {
  String? _erro;

  /// Animação secundária da rota desta página: completa quando a rota do
  /// leitor (`ShowEpub`) do pacote a cobre, e volta a `dismissed` quando ela
  /// sai.
  Animation<double>? _cobertura;
  bool _coberta = false;

  @override
  void initState() {
    super.initState();
    _abrir();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final a = ModalRoute.of(context)?.secondaryAnimation;
    if (a != _cobertura) {
      _cobertura?.removeStatusListener(_aoCobrir);
      _cobertura = a?..addStatusListener(_aoCobrir);
    }
  }

  /// Fechar o leitor (BACK) tira só a rota do pacote; esta página, vazia,
  /// ficaria por baixo e o "Abrir" seguinte não seria alcançado. Como nos
  /// outros hosts, um BACK volta à casca: quando a rota do leitor sai, esta
  /// sai junto (Task 18).
  void _aoCobrir(AnimationStatus s) {
    if (s == AnimationStatus.completed) _coberta = true;
    if (s == AnimationStatus.dismissed && _coberta && mounted) {
      _coberta = false;
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _cobertura?.removeStatusListener(_aoCobrir);
    super.dispose();
  }

  Future<void> _abrir() async {
    try {
      await (_inicializacao ??= CosmosEpub.initialize());
      if (!mounted) return;
      await CosmosEpub.openLocalBook(
        localPath: widget.launch.bookPath,
        context: context,
        bookId: 'bench',
      );
      // O pacote empurra a rota do leitor num `addPostFrameCallback`, que só
      // roda no próximo quadro. Na abertura automática de um processo frio
      // nada mais pede quadro depois da leitura do livro (o toque em "Abrir"
      // pede, pela animação do botão), e o leitor nunca aparecia: pedir o
      // quadro aqui é o que a interação faria, sem mudar o uso do pacote.
      WidgetsBinding.instance.scheduleFrame();
    } on Object catch (e) {
      debugPrint('cosmos_epub: falha ao abrir ${widget.launch.bookPath}: $e');
      _inicializacao = null;
      if (mounted) setState(() => _erro = 'cosmos_epub: falha ao abrir: $e');
    }
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: widget.background,
    child: _erro == null
        ? null
        : Center(
            child: Text(
              _erro!,
              style: const TextStyle(color: Color(0xFFB00020), fontSize: 16),
            ),
          ),
  );
}
