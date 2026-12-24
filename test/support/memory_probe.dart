// Sondas de memória do leitor (SP6, Task 25): o medidor que conta os
// parágrafos medidos vivos, a fábrica de pintura que conta os parágrafos de
// pintura vivos, o rastreador de `ui.Picture`/`ui.Image` (pelos ganchos
// `onCreate`/`onDispose` do `dart:ui`), o gancho de decodificação que cria
// imagens de verdade no tamanho pedido e o livro com imagens.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/data/image_cache.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';

import 'reader_fixture.dart';
import 'scheduler_rig.dart' show kRigCss;

/// [TextMeasurer] que delega a [inner] e conta os parágrafos medidos vivos:
/// criados e ainda não descartados (um `relayout` herda os recursos do
/// anterior, que deixa de contar).
final class TrackingMeasurer implements TextMeasurer {
  /// Rastreia [inner].
  TrackingMeasurer(this.inner);

  /// O medidor real (ou falso) por baixo.
  final TextMeasurer inner;

  final Set<_Tracked> _live = Set.identity();

  /// Enquanto ligado, ler o texto de um parágrafo medido falha.
  bool brokenSpec = false;

  /// Quantas vezes [brokenSpec] fez falhar.
  int specErrors = 0;

  /// Parágrafos medidos vivos.
  int get live => _live.length;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) =>
      _track(inner.layout(spec, width));

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) {
    if (previous is! _Tracked) return inner.relayout(previous, width);
    _live.remove(previous);
    return _track(inner.relayout(previous._inner, width));
  }

  MeasuredParagraph _track(MeasuredParagraph p) {
    final t = _Tracked(p, this);
    _live.add(t);
    return t;
  }
}

final class _Tracked implements MeasuredParagraph {
  _Tracked(this._inner, this._owner);

  final MeasuredParagraph _inner;
  final TrackingMeasurer _owner;

  @override
  ParagraphSpec get spec {
    if (!_owner.brokenSpec) return _inner.spec;
    _owner.specErrors++;
    throw StateError('sem texto');
  }

  @override
  double get width => _inner.width;

  @override
  double get height => _inner.height;

  @override
  int get lineCount => _inner.lineCount;

  @override
  LineInfo lineAt(int index) => _inner.lineAt(index);

  @override
  int lineNumberAt(int offset) => _inner.lineNumberAt(offset);

  @override
  List<LayoutRect> get placeholderBoxes => _inner.placeholderBoxes;
  @override
  List<LayoutRect> get paintedPlaceholderBoxes =>
      _inner.paintedPlaceholderBoxes;

  @override
  int offsetAt(double x, double y) => _inner.offsetAt(x, y);

  @override
  List<LayoutRect> boxesFor(int start, int end) => _inner.boxesFor(start, end);

  @override
  ({int start, int end}) wordBoundaryAt(int offset) =>
      _inner.wordBoundaryAt(offset);

  @override
  double get minIntrinsicWidth => _inner.minIntrinsicWidth;

  @override
  double get maxIntrinsicWidth => _inner.maxIntrinsicWidth;

  @override
  void dispose() {
    _owner._live.remove(this);
    _inner.dispose();
  }
}

/// [PaintParagraphFactory] real que guarda os parágrafos montados para
/// contar os vivos (ainda sem `dispose`).
final class CountingPaintFactory implements PaintParagraphFactory {
  final List<ui.Paragraph> _built = [];

  /// Parágrafos montados no total.
  int built = 0;

  /// Parágrafos de pintura vivos (esquece os já descartados).
  int get live {
    _built.removeWhere((p) => p.debugDisposed);
    return _built.length;
  }

  @override
  ui.Paragraph build(
    ParagraphSpec spec,
    double width,
    ChapterColors colors, {
    required bool justify,
    required int fallbackText,
  }) {
    built++;
    final p = const FlutterPaintParagraphFactory().build(
      spec,
      width,
      colors,
      justify: justify,
      fallbackText: fallbackText,
    );
    _built.add(p);
    return p;
  }
}

/// Rastreia os `ui.Picture` e os `ui.Image` (alças) criados e ainda não
/// descartados enquanto instalado (os ganchos anteriores continuam
/// chamados).
final class NativeTracker {
  final Set<ui.Picture> pictures = Set.identity();
  final Set<ui.Image> images = Set.identity();

  ui.PictureEventCallback? _pictureCreate;
  ui.PictureEventCallback? _pictureDispose;
  ui.ImageEventCallback? _imageCreate;
  ui.ImageEventCallback? _imageDispose;

  /// Liga os ganchos.
  void install() {
    _pictureCreate = ui.Picture.onCreate;
    _pictureDispose = ui.Picture.onDispose;
    _imageCreate = ui.Image.onCreate;
    _imageDispose = ui.Image.onDispose;
    ui.Picture.onCreate = (p) {
      pictures.add(p);
      _pictureCreate?.call(p);
    };
    ui.Picture.onDispose = (p) {
      pictures.remove(p);
      _pictureDispose?.call(p);
    };
    ui.Image.onCreate = (i) {
      images.add(i);
      _imageCreate?.call(i);
    };
    ui.Image.onDispose = (i) {
      images.remove(i);
      _imageDispose?.call(i);
    };
  }

  /// Desliga os ganchos (volta os anteriores).
  void uninstall() {
    ui.Picture.onCreate = _pictureCreate;
    ui.Picture.onDispose = _pictureDispose;
    ui.Image.onCreate = _imageCreate;
    ui.Image.onDispose = _imageDispose;
  }
}

/// Gancho de decodificação que cria uma imagem nova, de verdade, no tamanho
/// pedido (`toImageSync`), para qualquer tipo.
final class SyntheticImageDecoder implements GalleyImageDecoder {
  /// Decodificações feitas.
  int calls = 0;

  @override
  bool handles(String? mediaType) => true;

  @override
  Future<ui.Image?> decode(
    Uint8List bytes, {
    required String path,
    String? mediaType,
    required int targetWidth,
    required int targetHeight,
  }) async {
    calls++;
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      ui.Rect.fromLTWH(0, 0, targetWidth.toDouble(), targetHeight.toDouble()),
      ui.Paint()..color = const ui.Color(0xFF3366AA),
    );
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(targetWidth, targetHeight);
    } finally {
      picture.dispose();
    }
  }
}

/// Cabeçalho PNG mínimo (assinatura + IHDR) de [width] × [height]: basta ao
/// leitor de tamanho do layout; o [SyntheticImageDecoder] ignora os bytes.
Uint8List pngHeader(int width, int height) {
  final b = BytesBuilder()
    ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    ..add(const [0, 0, 0, 13])
    ..add('IHDR'.codeUnits)
    ..add(_be32(width))
    ..add(_be32(height))
    ..add(const [8, 6, 0, 0, 0])
    ..add(const [0, 0, 0, 0]);
  return b.toBytes();
}

List<int> _be32(int v) => [
  (v >> 24) & 0xFF,
  (v >> 16) & 0xFF,
  (v >> 8) & 0xFF,
  v & 0xFF,
];

/// Livro das medições de memória: [chapters] capítulos de [lines] linhas
/// em parágrafos de 5, com [imagesPerChapter] imagens (cada uma num
/// arquivo próprio, 300 × 200) espalhadas entre eles.
Future<EpubBook> memoryBook({
  int chapters = 40,
  int lines = 120,
  int imagesPerChapter = 3,
}) {
  final extra = <String, Object>{
    for (var c = 0; c < chapters; c++)
      for (var i = 0; i < imagesPerChapter; i++)
        'OEBPS/img$c-$i.png': pngHeader(300, 200),
  };
  String body(int c) {
    final paragraphs = lines ~/ 5;
    final every = imagesPerChapter == 0
        ? 0
        : (paragraphs ~/ (imagesPerChapter + 1)).clamp(1, paragraphs);
    final out = StringBuffer();
    var image = 0;
    for (var p = 0; p < paragraphs; p++) {
      out.write('<p>${wordsForLines(5)}</p>');
      if (every > 0 && (p + 1) % every == 0 && image < imagesPerChapter) {
        out.write('<p><img src="img$c-${image++}.png" alt="i"/></p>');
      }
    }
    return out.toString();
  }

  return readerBook(
    chapters: chapters,
    css: '$kRigCss img{width:300px;height:200px}',
    body: body,
    extra: extra,
  );
}
