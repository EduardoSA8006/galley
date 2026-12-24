import 'dart:typed_data';

import 'package:galley/galley.dart';
import 'package:material_ui/material_ui.dart';

/// Abre [image] em tela cheia, por cima do livro.
Future<void> showImageViewer(BuildContext context, ReaderImage image) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ImageViewerPage(image: image),
      ),
    );

/// Uma imagem do livro em tela cheia: pinça ou toque duplo para ampliar,
/// arraste para mover.
class ImageViewerPage extends StatefulWidget {
  /// Cria a página.
  const ImageViewerPage({super.key, required this.image});

  /// A imagem ativada no leitor.
  final ReaderImage image;

  @override
  State<ImageViewerPage> createState() => _ImageViewerPageState();
}

class _ImageViewerPageState extends State<ImageViewerPage> {
  /// Ampliação do toque duplo.
  static const double _zoom = 2.5;

  /// Lado máximo da imagem decodificada: os bytes vêm no tamanho original,
  /// e uma digitalização grande ocuparia memória demais.
  static const int _maxSide = 4096;

  final TransformationController _transform = TransformationController();

  // Os bytes só são lidos aqui, com a página aberta.
  late final Future<Uint8List> _bytes = widget.image.load();
  Offset _tap = Offset.zero;

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _toggleZoom() {
    // Amplia em volta do ponto tocado.
    _transform.value = _transform.value.isIdentity()
        ? (Matrix4.identity()
            ..translateByDouble(
              _tap.dx * (1 - _zoom),
              _tap.dy * (1 - _zoom),
              0,
              1,
            )
            ..scaleByDouble(_zoom, _zoom, 1, 1))
        : Matrix4.identity();
  }

  @override
  Widget build(BuildContext context) {
    const failed = Center(
      child: Text(
        'Não foi possível mostrar a imagem',
        style: TextStyle(color: Colors.white),
      ),
    );
    return Scaffold(
      key: const Key('image-viewer'),
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: FutureBuilder<Uint8List>(
              future: _bytes,
              builder: (context, snapshot) {
                if (snapshot.hasError) return failed;
                final bytes = snapshot.data;
                if (bytes == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                return GestureDetector(
                  onDoubleTapDown: (d) => _tap = d.localPosition,
                  onDoubleTap: _toggleZoom,
                  child: InteractiveViewer(
                    transformationController: _transform,
                    maxScale: 8,
                    child: SizedBox.expand(
                      child: Image(
                        image: ResizeImage(
                          MemoryImage(bytes),
                          width: _maxSide,
                          height: _maxSide,
                          policy: ResizeImagePolicy.fit,
                        ),
                        fit: BoxFit.contain,
                        semanticLabel: widget.image.alt,
                        errorBuilder: (_, _, _) => failed,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          SafeArea(
            child: Align(
              alignment: AlignmentDirectional.topEnd,
              child: IconButton.filledTonal(
                key: const Key('image-viewer-close'),
                tooltip: 'Fechar',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
