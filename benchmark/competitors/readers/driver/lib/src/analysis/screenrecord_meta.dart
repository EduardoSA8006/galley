// Trilha de metadados do Winscope que o `screenrecord` do Android 14 grava em
// todo MP4 (sonda-toque.md): o relógio do aparelho de cada quadro.
//
// Versão 2 (`#VV1NSC0PET1ME2#`), little-endian, logo depois da assinatura:
// `u32 versão = 2`, `i64 realToElapsedTimeOffsetNanos` (REALTIME − BOOTTIME),
// `u32 n` e `n × u64` com o BOOTTIME (ns) de cada quadro. O PTS do vídeo é
// `boottime[i] − boottime[0]`. A trilha é escrita ao fechar o MP4 (SIGINT ou
// `--time-limit`). O BOOTTIME é o relógio do trace do Perfetto (o offset
// bate com o `clock_snapshot` em < 1 µs).

import 'dart:io';
import 'dart:typed_data';

/// Assinatura da versão 2 da trilha.
const String winscopeMagicV2 = '#VV1NSC0PET1ME2#';

/// Motivo de execução inválida quando o MP4 não tem a trilha.
const String noWinscopeReason = 'sem-trilha-winscope';

/// Relógio do aparelho de cada quadro de um MP4 do `screenrecord`.
final class ScreenrecordMeta {
  const ScreenrecordMeta({
    required this.realToBootOffsetNs,
    required this.frameBootNs,
  });

  /// REALTIME − BOOTTIME (ns) no momento da gravação.
  final int realToBootOffsetNs;

  /// BOOTTIME (ns) de cada quadro, em ordem.
  final List<int> frameBootNs;

  /// BOOTTIME do primeiro quadro (o zero do tempo do vídeo).
  int get startBootNs => frameBootNs.first;

  /// REALTIME (`date +%s%N`) → BOOTTIME.
  int realtimeToBoot(int realtimeNs) => realtimeNs - realToBootOffsetNs;

  /// BOOTTIME → tempo do vídeo (ms).
  double bootToVideoMs(int bootNs) => (bootNs - startBootNs) / 1e6;

  /// Confere a trilha contra os tempos do vídeo ([ptsMs], do `ffprobe`):
  /// mesmo número de quadros e `pts[i] ≈ boot[i] − boot[0]` (até
  /// [toleranceMs]). Divergente → [StateError] (`trilha-winscope-divergente`).
  void checkAgainst(List<double> ptsMs, {double toleranceMs = 0.01}) {
    if (ptsMs.length != frameBootNs.length) {
      throw StateError(
        'trilha-winscope-divergente: ${frameBootNs.length} tempos para '
        '${ptsMs.length} quadros',
      );
    }
    for (var i = 0; i < ptsMs.length; i++) {
      final d = (bootToVideoMs(frameBootNs[i]) - ptsMs[i]).abs();
      if (d > toleranceMs) {
        throw StateError(
          'trilha-winscope-divergente: quadro $i a ${d.toStringAsFixed(3)} ms',
        );
      }
    }
  }
}

/// Lê a trilha V2 de [bytes] (o MP4 inteiro). Sem a assinatura, versão ≠ 2,
/// lista vazia, cortada ou fora de ordem → [FormatException] com
/// [noWinscopeReason] na mensagem.
ScreenrecordMeta parseScreenrecordMeta(Uint8List bytes) {
  final magic = winscopeMagicV2.codeUnits;
  final at = _find(bytes, magic);
  if (at < 0) throw const FormatException('$noWinscopeReason: sem assinatura');
  final d = ByteData.sublistView(bytes);
  var p = at + magic.length;
  if (p + 16 > bytes.length) {
    throw const FormatException('$noWinscopeReason: cabeçalho cortado');
  }
  final version = d.getUint32(p, Endian.little);
  if (version != 2) {
    throw FormatException('$noWinscopeReason: versão $version');
  }
  final offset = d.getInt64(p + 4, Endian.little);
  final n = d.getUint32(p + 12, Endian.little);
  p += 16;
  if (n == 0 || p + 8 * n > bytes.length) {
    throw FormatException('$noWinscopeReason: $n quadros');
  }
  final ts = <int>[
    for (var i = 0; i < n; i++) d.getUint64(p + 8 * i, Endian.little),
  ];
  for (var i = 1; i < n; i++) {
    if (ts[i] < ts[i - 1]) {
      throw FormatException('$noWinscopeReason: tempos fora de ordem');
    }
  }
  return ScreenrecordMeta(realToBootOffsetNs: offset, frameBootNs: ts);
}

/// [parseScreenrecordMeta] do arquivo [path].
ScreenrecordMeta readScreenrecordMeta(String path) =>
    parseScreenrecordMeta(File(path).readAsBytesSync());

int _find(Uint8List b, List<int> m) {
  outer:
  for (var i = 0; i + m.length <= b.length; i++) {
    for (var j = 0; j < m.length; j++) {
      if (b[i + j] != m[j]) continue outer;
    }
    return i;
  }
  return -1;
}
