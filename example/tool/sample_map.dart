// O mapa do livro de exemplo: uma ilha inventada, com curvas de nível e nomes
// miúdos, que só se leem bem com a imagem ampliada. Tudo é calculado aqui
// (relevo, traço e letras), sem arquivo de terceiros.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

const _width = 1200;
const _height = 900;

/// Morros da ilha: centro, raio e altura.
const _hills = <(double, double, double, double)>[
  (520, 420, 210, 640),
  (760, 520, 180, 430),
  (640, 610, 230, 300),
  (380, 560, 150, 260),
  (880, 360, 110, 240),
  (470, 300, 90, 180),
];

const _palette = <int>[
  0x8FB8CE, 0xA9CADB, 0xC3DCE8, // mar, do fundo à praia
  0xEFE6C4, 0xD5DDB0, 0xB9CF9C, 0xA3C08A, // terras baixas
  0xC9BE8C, 0xBFA574, 0xA98A62, 0xF2EEE6, // encosta e cume
  0x6E5C46, 0x2F3B44, 0xB5443A, 0x7FA6BC, // curva, texto, marco, grade
];
const _contour = 11;
const _ink = 12;
const _mark = 13;
const _grid = 14;

const _labels = <(int, int, String, int)>[
  (60, 60, 'ILHA GALLEY', 6),
  (64, 116, 'CURVAS DE NIVEL A CADA 25 M', 2),
  (532, 414, 'MONTE SERIFA 812 M', 2),
  (772, 514, 'MORRO DO KERNING', 2),
  (392, 554, 'PICO ITALICO', 2),
  (892, 354, 'MIRANTE DA MARGEM', 2),
  (600, 640, 'VALE DA ENTRELINHA', 2),
  (482, 294, 'PEDRA CAPITULAR', 2),
  (880, 850, 'MAR DAS NOTAS DE RODAPE', 2),
  (56, 420, 'BAIA DO RECUO', 2),
];

/// Letras de 5 × 7 pontos: uma linha por número, o bit 4 é a esquerda.
const _font = <String, List<int>>{
  'A': [14, 17, 17, 31, 17, 17, 17],
  'B': [30, 17, 17, 30, 17, 17, 30],
  'C': [14, 17, 16, 16, 16, 17, 14],
  'D': [30, 17, 17, 17, 17, 17, 30],
  'E': [31, 16, 16, 30, 16, 16, 31],
  'F': [31, 16, 16, 30, 16, 16, 16],
  'G': [14, 17, 16, 23, 17, 17, 15],
  'H': [17, 17, 17, 31, 17, 17, 17],
  'I': [14, 4, 4, 4, 4, 4, 14],
  'K': [17, 18, 20, 24, 20, 18, 17],
  'L': [16, 16, 16, 16, 16, 16, 31],
  'M': [17, 27, 21, 21, 17, 17, 17],
  'N': [17, 25, 21, 19, 17, 17, 17],
  'O': [14, 17, 17, 17, 17, 17, 14],
  'P': [30, 17, 17, 30, 16, 16, 16],
  'R': [30, 17, 17, 30, 20, 18, 17],
  'S': [15, 16, 16, 14, 1, 1, 30],
  'T': [31, 4, 4, 4, 4, 4, 4],
  'U': [17, 17, 17, 17, 17, 17, 14],
  'V': [17, 17, 17, 17, 17, 10, 4],
  'Y': [17, 17, 10, 4, 4, 4, 4],
  '1': [4, 12, 4, 4, 4, 4, 14],
  '2': [14, 17, 1, 6, 8, 16, 31],
  '5': [31, 16, 30, 1, 1, 17, 14],
  '8': [14, 17, 17, 14, 17, 17, 14],
};

/// Altura em metros; negativa é mar.
double _heightAt(double x, double y) {
  var h = -190.0;
  for (final (cx, cy, r, top) in _hills) {
    final d2 = ((x - cx) * (x - cx) + (y - cy) * (y - cy)) / (r * r);
    h += top * 1.25 * math.exp(-d2);
  }
  return h +
      22 * math.sin(x / 47 + 2 * math.sin(y / 83)) +
      18 * math.sin(y / 39 + 2 * math.cos(x / 71));
}

int _band(double h) => (h / 25).floor();

int _tint(double h) {
  if (h < 0) return h < -120 ? 0 : (h < -50 ? 1 : 2);
  return math.min(10, 3 + h ~/ 100);
}

/// O mapa em PNG com paleta.
Uint8List sampleMapPng() {
  final heights = Float64List((_width + 1) * (_height + 1));
  for (var y = 0; y <= _height; y++) {
    for (var x = 0; x <= _width; x++) {
      heights[y * (_width + 1) + x] = _heightAt(x.toDouble(), y.toDouble());
    }
  }
  final pixels = Uint8List(_width * _height);
  for (var y = 0; y < _height; y++) {
    for (var x = 0; x < _width; x++) {
      final i = y * (_width + 1) + x;
      final h = heights[i];
      final right = heights[i + 1];
      final below = heights[i + _width + 1];
      var color = _tint(h);
      if (h < 0 && (x % 150 == 0 || y % 150 == 0)) color = _grid;
      if ((h >= 0 || right >= 0 || below >= 0) &&
          (_band(h) != _band(right) || _band(h) != _band(below))) {
        color = _contour;
      }
      pixels[y * _width + x] = color;
    }
  }
  void dot(int x, int y, int color) {
    if (x < 0 || y < 0 || x >= _width || y >= _height) return;
    pixels[y * _width + x] = color;
  }

  for (final (x, y, text, scale) in _labels) {
    // O marco à esquerda dos nomes de lugar.
    if (scale == 2 && y > 150 && y < 700) {
      for (var dy = -4; dy <= 4; dy++) {
        for (var dx = -4; dx <= 4; dx++) {
          if (dx * dx + dy * dy <= 16) dot(x - 12 + dx, y + 6 + dy, _mark);
        }
      }
    }
    var left = x;
    for (final letter in text.split('')) {
      final rows = _font[letter];
      if (rows != null) {
        for (var i = 0; i < 35 * scale * scale; i++) {
          final px = i % (5 * scale);
          final py = i ~/ (5 * scale);
          if (rows[py ~/ scale] >> (4 - px ~/ scale) & 1 == 1) {
            dot(left + px, y + py, _ink);
          }
        }
      }
      left += 6 * scale;
    }
  }
  return _png(pixels);
}

Uint8List _png(Uint8List pixels) {
  final raw = Uint8List((_width + 1) * _height);
  for (var y = 0; y < _height; y++) {
    raw.setRange(
      y * (_width + 1) + 1,
      (y + 1) * (_width + 1),
      pixels,
      y * _width,
    );
  }
  final header = ByteData(13)
    ..setUint32(0, _width)
    ..setUint32(4, _height)
    ..setUint8(8, 8) // bits por ponto
    ..setUint8(9, 3); // paleta
  final out = BytesBuilder()
    ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  void chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    out
      ..add((ByteData(4)..setUint32(0, data.length)).buffer.asUint8List())
      ..add(body)
      ..add((ByteData(4)..setUint32(0, crc32(body))).buffer.asUint8List());
  }

  chunk('IHDR', header.buffer.asUint8List());
  chunk('PLTE', [
    for (final c in _palette) ...[c >> 16, c >> 8 & 0xFF, c & 0xFF],
  ]);
  chunk('IDAT', ZLibCodec(level: 9).encode(raw));
  chunk('IEND', const []);
  return out.takeBytes();
}

/// CRC-32 do zip e do PNG.
int crc32(List<int> data) {
  var crc = 0xffffffff;
  for (final b in data) {
    crc ^= b;
    for (var k = 0; k < 8; k++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  return (crc ^ 0xffffffff) & 0xffffffff;
}
