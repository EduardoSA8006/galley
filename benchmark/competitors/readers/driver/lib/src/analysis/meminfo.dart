// Memória do app (spec §10.8): PSS + Swap PSS lidos do `dumpsys meminfo`
// do Android 14 (linha `TOTAL PSS: … TOTAL SWAP PSS: …` e `App Summary`).

/// Valores de um `dumpsys meminfo <pid>`, em kB.
final class MemInfo {
  const MemInfo({
    required this.totalPssKb,
    required this.totalSwapPssKb,
    required this.graphicsKb,
    required this.glMtrackKb,
    required this.nativeHeapKb,
  });

  final int totalPssKb;
  final int totalSwapPssKb;
  final int graphicsKb;
  final int glMtrackKb;
  final int nativeHeapKb;

  @override
  String toString() =>
      'MemInfo(pss=$totalPssKb, swapPss=$totalSwapPssKb, graphics=$graphicsKb, '
      'glMtrack=$glMtrackKb, nativeHeap=$nativeHeapKb)';
}

/// Lê [dumpsys]; campo ausente → [FormatException] com o nome do campo.
MemInfo parseMeminfo(String dumpsys) {
  return MemInfo(
    totalPssKb: _field(dumpsys, 'TOTAL PSS', r'TOTAL PSS:\s*(\d+)'),
    totalSwapPssKb: _field(
      dumpsys,
      'TOTAL SWAP PSS',
      r'TOTAL SWAP PSS:\s*(\d+)',
    ),
    graphicsKb: _field(dumpsys, 'Graphics', r'^\s*Graphics:\s*(\d+)'),
    glMtrackKb: _field(dumpsys, 'GL mtrack', r'^\s*GL mtrack\s+(\d+)'),
    nativeHeapKb: _field(dumpsys, 'Native Heap', r'^\s*Native Heap:\s*(\d+)'),
  );
}

int _field(String text, String name, String pattern) {
  final m = RegExp(pattern, multiLine: true).firstMatch(text);
  if (m == null) throw FormatException('meminfo sem o campo "$name"', text);
  return int.parse(m.group(1)!);
}

/// Valor principal da memória: `TOTAL PSS` + `TOTAL SWAP PSS` (kB).
int pssPlusSwapKb(MemInfo m) => m.totalPssKb + m.totalSwapPssKb;
