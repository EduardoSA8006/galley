// `calibration.json` (F18): o que a Task 18 mede no aparelho e o `run` e o
// `analyze` consomem. Definido aqui; a Task 18 só o preenche.
//
// Formato (chaves; coordenadas `px` do aparelho, 1080 × 2408, salvo a
// geometria da análise, que está na escala do vídeo, `videoScale`):
//
// ```
// videoScale: 0.5                 # px do vídeo ÷ px do aparelho (540 / 1080)
// syncPoint: {x, y}               # ponto vazio da tela inicial (sincronia)
// touchSignature: {lumMin, lumMax, minPixels}   # obrigatória
// touchOverText: bool             # a assinatura separa o círculo do texto
// diffThreshold, bars             # informativos (o limiar vale do campaign.yaml)
// baseline:
//   stableRoi: Rect               # tela fora das barras, igual em todos os livros
//   buttonPoint: {x, y}           # "Abrir" da casca (igual em todos os hosts)
//   geometry: AnalysisGeometry    # ROI, barras, touchBoxes.sync/button
//   luminanceThreshold: int
// readers.<id>:
//   jankSource: frameTimeline | bufferTx
//   fontScale
//   books.<livro>:
//     geometry: AnalysisGeometry  # roi, bars, band, touchBoxes (escala do vídeo)
//     luminanceThreshold: int     # Otsu no quadro de referência
//     stableRoi?: Rect            # px do aparelho; padrão = roi ÷ videoScale
//     buttonPoint?: {x, y}        # padrão = o do baseline
//     advanceSwipe: rtl | ltr     # sentido do dedo que avança (rtl = para a esquerda)
//     turnSwipe?/scrollSwipe?: {x1, y1, x2, y2}   # padrão: pelo meio da ROI
//     turnsToFirstChapter, charsPerScreen, animationMs, textStableMedianMs,
//     referenceFrames: {p1, p31}  # caminhos relativos à campanha
//     manualCheck
// ```

import 'dart:convert';
import 'dart:io';

import '../analysis/ink.dart';
import '../analysis/presentations.dart';
import '../analysis/video_frames.dart' show AnalysisGeometry;
import '../config/campaign_config.dart' show baselineHostId;

/// Ponto da tela (px do aparelho).
typedef Point = ({int x, int y});

/// Linha de um swipe (px do aparelho).
typedef Swipe = ({int x1, int y1, int x2, int y2});

/// O `calibration.json` lido.
final class CalibrationFile {
  CalibrationFile(this.json);

  /// O documento inteiro (o `save` grava como está).
  final Map<String, Object?> json;

  static CalibrationFile load(String path) => CalibrationFile(
    (jsonDecode(File(path).readAsStringSync()) as Map).cast<String, Object?>(),
  );

  void save(String path) {
    File(path).parent.createSync(recursive: true);
    File(path).writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(json)}\n',
    );
  }

  Map<String, Object?> _map(Map<String, Object?> m, String k, String path) {
    final v = m[k];
    if (v is! Map) throw StateError('calibration.json: $path.$k ausente');
    return v.cast<String, Object?>();
  }

  Map<String, Object?> get _baseline => _map(json, 'baseline', r'$');

  Map<String, Object?> _reader(String reader) =>
      _map(_map(json, 'readers', r'$'), reader, 'readers');

  Map<String, Object?> _book(String host, String book) {
    if (host == baselineHostId) return _baseline;
    return _map(
      _map(_reader(host), 'books', 'readers.$host'),
      book,
      'readers.$host.books',
    );
  }

  /// px do vídeo ÷ px do aparelho (0,5 com o `screenrecord` em 540 px).
  double get videoScale => (json['videoScale'] as num?)?.toDouble() ?? 0.5;

  Point get syncPoint => _point(json, 'syncPoint', r'$');

  TouchSignature get touchSignature =>
      TouchSignature.fromJson(_map(json, 'touchSignature', r'$'));

  /// `false` → a resposta ao gesto sai do Perfetto (Task 10).
  bool get touchOverText => (json['touchOverText'] as bool?) ?? false;

  /// Geometria da análise (escala do vídeo) de [host] no [book]; no
  /// `baseline`, a mesma em todos os livros.
  AnalysisGeometry geometryFor(String host, String book) =>
      AnalysisGeometry.fromJson(
        _map(_book(host, book), 'geometry', '$host.$book'),
      );

  /// Limiar de luminância da tinta (Task 18, Otsu).
  int inkLuminance(String host, String book) {
    final v = _book(host, book)['luminanceThreshold'];
    if (v is! int) {
      throw StateError('calibration.json: $host.$book.luminanceThreshold');
    }
    return v;
  }

  /// Fonte dos quadros perdidos do leitor (I6).
  JankSource jankSource(String reader) {
    final v = _reader(reader)['jankSource'];
    if (v is! String) {
      throw StateError('calibration.json: readers.$reader.jankSource ausente');
    }
    return JankSource.parse(v);
  }

  /// ROI (px do aparelho) da `roiHash`/`waitStable`; no `baseline`, a tela
  /// fora das barras, a mesma em todos os livros. Sem `stableRoi` gravada,
  /// a ROI da análise convertida para px do aparelho.
  Rect stableRoi(String host, String book) {
    final b = _book(host, book);
    final v = b['stableRoi'];
    if (v is Map) return Rect.fromJson(v.cast<String, Object?>());
    final r = geometryFor(host, book).roi;
    final k = 1 / videoScale;
    return Rect(
      (r.left * k).round(),
      (r.top * k).round(),
      (r.width * k).round(),
      (r.height * k).round(),
    );
  }

  /// Botão "Abrir" da casca (px do aparelho).
  Point buttonPoint(String host, String book) {
    final b = _book(host, book);
    return b['buttonPoint'] is Map
        ? _point(b, 'buttonPoint', '$host.$book')
        : _point(_baseline, 'buttonPoint', 'baseline');
  }

  /// Swipe de virada: gravado, ou horizontal de [distancePx] pelo meio da
  /// [stableRoi], no sentido que avança (`advanceSwipe`).
  Swipe turnSwipe(String reader, String book, {required int distancePx}) {
    final b = _book(reader, book);
    if (b['turnSwipe'] is Map) return _swipe(b['turnSwipe']! as Map);
    final r = stableRoi(reader, book);
    final cx = r.left + r.width ~/ 2;
    final cy = r.top + r.height ~/ 2;
    final half = distancePx ~/ 2;
    final rtl = (b['advanceSwipe'] as String? ?? 'rtl') == 'rtl';
    return rtl
        ? (x1: cx + half, y1: cy, x2: cx - half, y2: cy)
        : (x1: cx - half, y1: cy, x2: cx + half, y2: cy);
  }

  /// Swipe de rolagem: gravado, ou vertical de [distancePx] para cima pelo
  /// meio da [stableRoi].
  Swipe scrollSwipe(String reader, String book, {required int distancePx}) {
    final b = _book(reader, book);
    if (b['scrollSwipe'] is Map) return _swipe(b['scrollSwipe']! as Map);
    final r = stableRoi(reader, book);
    final cx = r.left + r.width ~/ 2;
    final cy = r.top + r.height ~/ 2;
    final half = distancePx ~/ 2;
    return (x1: cx, y1: cy + half, x2: cx, y2: cy - half);
  }

  /// Viradas da abertura até o começo do primeiro capítulo de texto.
  int turnsToFirstChapter(String reader, String book) =>
      (_book(reader, book)['turnsToFirstChapter'] as int?) ?? 0;

  /// Mediana do `text-stable` da calibração (para o `firstPollMs`).
  double? textStableMedianMs(String host, String book) =>
      (_book(host, book)['textStableMedianMs'] as num?)?.toDouble();

  /// Duração da animação de virada/rolagem medida no vídeo (Task 18).
  double? animationMs(String reader, String book) =>
      (_book(reader, book)['animationMs'] as num?)?.toDouble();

  /// Quadro de referência ([page] = `p1` ou `p31`), relativo à campanha.
  String? referenceFrame(String host, String book, String page) {
    final r = _book(host, book)['referenceFrames'];
    return r is Map ? r[page] as String? : null;
  }

  static Point _point(Map<String, Object?> m, String k, String path) {
    final v = m[k];
    if (v is! Map || v['x'] is! int || v['y'] is! int) {
      throw StateError('calibration.json: $path.$k ausente');
    }
    return (x: v['x']! as int, y: v['y']! as int);
  }

  static Swipe _swipe(Map<Object?, Object?> m) => (
    x1: m['x1']! as int,
    y1: m['y1']! as int,
    x2: m['x2']! as int,
    y2: m['y2']! as int,
  );
}
