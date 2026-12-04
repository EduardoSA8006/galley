// Pixels em cinza: retângulos, máscaras de tinta, IoU, diferença entre
// quadros e detecção do círculo do `show_touches` (spec §10.2 e §10.3).
//
// Sem `dart:ui`: o driver roda na VM do Dart, no PC.

import 'dart:math' as math;
import 'dart:typed_data';

/// Um quadro do vídeo em cinza (um byte por pixel, linha a linha).
final class GrayFrame {
  GrayFrame({
    required this.tMs,
    required this.width,
    required this.height,
    required this.pixels,
  }) {
    if (pixels.length != width * height) {
      throw ArgumentError(
        'pixels: ${pixels.length} bytes para $width × $height',
      );
    }
  }

  /// Tempo de apresentação no vídeo, em ms.
  final double tMs;
  final int width;
  final int height;
  final Uint8List pixels;
}

/// Retângulo em pixels do quadro (origem no canto superior esquerdo).
final class Rect {
  const Rect(this.left, this.top, this.width, this.height);

  /// Lê `{left, top, width, height}` (o `calibration.json` da Task 18).
  factory Rect.fromJson(Map<String, Object?> json) => Rect(
    json['left']! as int,
    json['top']! as int,
    json['width']! as int,
    json['height']! as int,
  );

  final int left;
  final int top;
  final int width;
  final int height;

  int get right => left + width;
  int get bottom => top + height;

  /// Caixa quadrada de `±half` px em volta de `(x, y)`.
  factory Rect.around(int x, int y, int half) =>
      Rect(x - half, y - half, 2 * half + 1, 2 * half + 1);

  /// Interseção com o quadro `w × h` (pode ficar vazia).
  Rect clip(int w, int h) {
    final l = math.max(0, left);
    final t = math.max(0, top);
    final r = math.min(w, right);
    final b = math.min(h, bottom);
    return Rect(l, t, math.max(0, r - l), math.max(0, b - t));
  }

  Map<String, Object?> toJson() => {
    'left': left,
    'top': top,
    'width': width,
    'height': height,
  };

  @override
  bool operator ==(Object other) =>
      other is Rect &&
      other.left == left &&
      other.top == top &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(left, top, width, height);

  @override
  String toString() => 'Rect($left, $top, $width, $height)';
}

/// Trechos `[x0, x1)` da linha [y] de [region] que não caem em [exclude].
///
/// As regiões excluídas são poucas (barras, faixa do gesto), então a conta
/// por linha é barata e evita testar retângulo a retângulo em cada pixel.
List<(int, int)> _rowSpans(Rect region, List<Rect> exclude, int y) {
  var spans = [(region.left, region.right)];
  for (final e in exclude) {
    if (y < e.top || y >= e.bottom || e.width <= 0) continue;
    final next = <(int, int)>[];
    for (final (a, b) in spans) {
      if (e.right <= a || e.left >= b) {
        next.add((a, b));
        continue;
      }
      if (e.left > a) next.add((a, e.left));
      if (e.right < b) next.add((e.right, b));
    }
    spans = next;
    if (spans.isEmpty) break;
  }
  return spans;
}

/// Máscara de tinta da ROI: um bit por pixel (1 = luminância abaixo do
/// limiar). Pixels excluídos ficam com 0 e fora de [eligible].
final class InkMask {
  InkMask._(this.roi, this.clipped, this.bits, this.inkCount, this.eligible);

  /// ROI da máscara, em pixels do quadro.
  final Rect roi;

  /// A ROI cortada pelo quadro: os pixels que existem de fato.
  final Rect clipped;

  /// Dimensões da ROI.
  int get width => roi.width;
  int get height => roi.height;

  /// Bitset linha a linha (`índice = y * width + x`, relativos à ROI).
  final Uint32List bits;

  /// Pixels com tinta.
  final int inkCount;

  /// Pixels da ROI fora das regiões excluídas.
  final int eligible;

  bool isInk(int x, int y) {
    final i = y * width + x;
    return (bits[i >> 5] >> (i & 31)) & 1 == 1;
  }
}

/// Máscara de tinta de [f] na [roi]: luminância `< luminanceThreshold`.
InkMask inkMask(
  GrayFrame f,
  Rect roi, {
  required int luminanceThreshold,
  List<Rect> exclude = const [],
}) {
  final w = roi.width;
  final h = roi.height;
  final bits = Uint32List((w * h + 31) >> 5);
  var ink = 0;
  var eligible = 0;
  final clipped = roi.clip(f.width, f.height);
  for (var y = clipped.top; y < clipped.bottom; y++) {
    final row = y * f.width;
    final maskRow = (y - roi.top) * w - roi.left;
    for (final (x0, x1) in _rowSpans(clipped, exclude, y)) {
      eligible += x1 - x0;
      for (var x = x0; x < x1; x++) {
        if (f.pixels[row + x] < luminanceThreshold) {
          final i = maskRow + x;
          bits[i >> 5] |= 1 << (i & 31);
          ink++;
        }
      }
    }
  }
  return InkMask._(roi, clipped, bits, ink, eligible);
}

/// Fração dos pixels elegíveis da ROI com tinta.
double inkFraction(InkMask m) => m.eligible == 0 ? 0 : m.inkCount / m.eligible;

int _popcount(int v) {
  // v em 32 bits.
  v = v - ((v >> 1) & 0x55555555);
  v = (v & 0x33333333) + ((v >> 2) & 0x33333333);
  v = (v + (v >> 4)) & 0x0F0F0F0F;
  return ((v * 0x01010101) & 0xFFFFFFFF) >> 24;
}

/// Interseção sobre união de duas máscaras da mesma ROI.
///
/// As duas vazias → 1,0 (mesma tela sem tinta); só uma vazia → 0,0.
double iou(InkMask a, InkMask b) {
  if (a.roi != b.roi) {
    throw ArgumentError('máscaras de ROIs diferentes: ${a.roi} e ${b.roi}');
  }
  if (a.inkCount == 0 && b.inkCount == 0) return 1.0;
  if (a.inkCount == 0 || b.inkCount == 0) return 0.0;
  var inter = 0;
  var union = 0;
  for (var i = 0; i < a.bits.length; i++) {
    final x = a.bits[i];
    final y = b.bits[i];
    inter += _popcount(x & y);
    union += _popcount(x | y);
  }
  return inter / union;
}

/// Bits 1 em `words[i0, i1)` (índices de bit).
int _countBits(Uint32List words, int i0, int i1) {
  var n = 0;
  var i = i0;
  while (i < i1) {
    final w = i >> 5;
    final lo = i & 31;
    final hi = math.min(32, lo + (i1 - i));
    final width = hi - lo;
    final mask = width == 32 ? 0xFFFFFFFF : ((1 << width) - 1) << lo;
    n += _popcount(words[w] & mask);
    i += width;
  }
  return n;
}

/// Fração dos pixels da ROI (menos [exclude]) cuja tinta difere entre [a] e
/// [b]. É o detector de mudança da ROI que enxerga uma linha de texto nova,
/// pequena demais para mover a média de `|Δ|`, e ignora ruído do codec que
/// não cruza o limiar de luminância.
double inkDiffFraction(InkMask a, InkMask b, {List<Rect> exclude = const []}) {
  if (a.roi != b.roi) {
    throw ArgumentError('máscaras de ROIs diferentes: ${a.roi} e ${b.roi}');
  }
  final roi = a.roi;
  final x = Uint32List(a.bits.length);
  var any = false;
  for (var i = 0; i < x.length; i++) {
    x[i] = a.bits[i] ^ b.bits[i];
    if (x[i] != 0) any = true;
  }
  var diff = 0;
  var n = 0;
  // Só os pixels dentro do quadro entram no denominador.
  final area = a.clipped;
  for (var y = area.top; y < area.bottom; y++) {
    final base = (y - roi.top) * roi.width - roi.left;
    for (final (x0, x1) in _rowSpans(area, exclude, y)) {
      n += x1 - x0;
      if (any) diff += _countBits(x, base + x0, base + x1);
    }
  }
  return n == 0 ? 0 : diff / n;
}

/// Tinta por linha da ROI (perfil vertical, para a rolagem da Task 10).
Uint16List rowProfile(InkMask m) {
  final out = Uint16List(m.height);
  for (var y = 0; y < m.height; y++) {
    var n = 0;
    for (var x = 0; x < m.width; x++) {
      if (m.isInk(x, y)) n++;
    }
    out[y] = n;
  }
  return out;
}

/// Média de `|a − b|` em [region], sem [exclude]; 0 se nada sobrar.
double meanAbsDiff(
  GrayFrame a,
  GrayFrame b,
  Rect region, {
  List<Rect> exclude = const [],
}) {
  if (a.width != b.width || a.height != b.height) {
    throw ArgumentError('quadros de tamanhos diferentes');
  }
  final r = region.clip(a.width, a.height);
  var sum = 0;
  var n = 0;
  for (var y = r.top; y < r.bottom; y++) {
    final row = y * a.width;
    for (final (x0, x1) in _rowSpans(r, exclude, y)) {
      n += x1 - x0;
      for (var i = row + x0; i < row + x1; i++) {
        final d = a.pixels[i] - b.pixels[i];
        sum += d < 0 ? -d : d;
      }
    }
  }
  return n == 0 ? 0 : sum / n;
}

/// Assinatura do círculo do `show_touches` (aprendida na Task 18 sobre fundo
/// liso): faixa de luminância e quantidade mínima de pixels na caixa.
final class TouchSignature {
  const TouchSignature({
    required this.lumMin,
    required this.lumMax,
    required this.minPixels,
  });

  factory TouchSignature.fromJson(Map<String, Object?> json) => TouchSignature(
    lumMin: json['lumMin']! as int,
    lumMax: json['lumMax']! as int,
    minPixels: json['minPixels']! as int,
  );

  final int lumMin;
  final int lumMax;
  final int minPixels;

  Map<String, Object?> toJson() => {
    'lumMin': lumMin,
    'lumMax': lumMax,
    'minPixels': minPixels,
  };
}

/// Há toque em [box]: pixels com luminância em `[lumMin, lumMax]` ≥
/// `minPixels`. A caixa é pequena, em volta de um ponto conhecido do script,
/// nunca a faixa inteira do gesto.
bool touchPresent(GrayFrame f, Rect box, TouchSignature s) {
  final r = box.clip(f.width, f.height);
  var n = 0;
  for (var y = r.top; y < r.bottom; y++) {
    final row = y * f.width;
    for (var i = row + r.left; i < row + r.right; i++) {
      final v = f.pixels[i];
      if (v >= s.lumMin && v <= s.lumMax && ++n >= s.minPixels) return true;
    }
  }
  return false;
}
