// Memória do app (spec §10.8): PSS lido do `dumpsys meminfo <pid>` do
// Android 14 (linha `TOTAL PSS: … TOTAL SWAP PSS: …` e `App Summary`).
//
// O valor principal é só `TOTAL PSS`: no AOSP, `getTotalPss()` já inclui o PSS
// trocado (swapped out), então somar `TOTAL SWAP PSS` contaria o swap duas
// vezes. `TOTAL SWAP PSS` fica como campo informativo. A Task 18 confirma isso
// no aparelho com [totalMatchesComponents] sobre o dumpsys real.

/// Valores de um `dumpsys meminfo <pid>`, em kB.
final class MemInfo {
  const MemInfo({
    required this.totalPssKb,
    required this.totalSwapPssKb,
    required this.graphicsKb,
    required this.glMtrackKb,
    required this.nativeHeapKb,
  });

  /// Valor principal (já inclui o PSS trocado).
  final int totalPssKb;

  /// Só informativo: parcela do PSS que está trocada; não se soma ao total.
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
///
/// Mais de um cabeçalho `** MEMINFO in pid` (ex.: `dumpsys meminfo <pacote>`)
/// → [FormatException]: a leitura é de um pid por chamada.
MemInfo parseMeminfo(String dumpsys) {
  if (RegExp(r'\*\* MEMINFO in pid').allMatches(dumpsys).length > 1) {
    throw FormatException('meminfo com mais de um processo', dumpsys);
  }
  return MemInfo(
    totalPssKb: _field(dumpsys, 'TOTAL PSS', r'TOTAL PSS:\s*(\d+)'),
    totalSwapPssKb: _field(
      dumpsys,
      'TOTAL SWAP PSS',
      r'TOTAL SWAP PSS:\s*(\d+)',
    ),
    graphicsKb: _field(dumpsys, 'Graphics', r'^\s*Graphics:\s*(\d+)'),
    // O One UI 6 (A13, Android 14) não imprime a linha `GL mtrack` (só a
    // `EGL mtrack`): ausente = 0. É só informativa.
    glMtrackKb: _optionalField(dumpsys, r'^\s*GL mtrack\s+(\d+)'),
    nativeHeapKb: _field(dumpsys, 'Native Heap', r'^\s*Native Heap:\s*(\d+)'),
  );
}

int _optionalField(String text, String pattern) {
  final m = RegExp(pattern, multiLine: true).firstMatch(text);
  return m == null ? 0 : int.parse(m.group(1)!);
}

int _field(String text, String name, String pattern) {
  final m = RegExp(pattern, multiLine: true).firstMatch(text);
  if (m == null) throw FormatException('meminfo sem o campo "$name"', text);
  return int.parse(m.group(1)!);
}

/// Valor principal da memória: `TOTAL PSS` (kB), sem somar o swap.
int mainPssKb(MemInfo m) => m.totalPssKb;

/// Conferência do `App Summary`: soma dos componentes contra `TOTAL PSS`.
final class TotalCheck {
  const TotalCheck({required this.totalKb, required this.componentsKb});

  final int totalKb;
  final int componentsKb;

  bool get matches => totalKb == componentsKb;

  @override
  String toString() =>
      'TotalCheck(total=$totalKb, componentes=$componentsKb, ok=$matches)';
}

const _summaryLabels = [
  'Java Heap',
  'Native Heap',
  'Code',
  'Stack',
  'Graphics',
  'Private Other',
  'System',
];

/// Soma as linhas do `App Summary` (coluna Pss) e compara com `TOTAL PSS`.
/// A Task 18 roda isto na fixture real e reporta a divergência em vez de
/// confiar no total. Linha ausente → [FormatException] com o nome.
TotalCheck totalMatchesComponents(String dumpsys) {
  var sum = 0;
  for (final label in _summaryLabels) {
    sum += _field(dumpsys, label, '^\\s*${RegExp.escape(label)}:\\s*(\\d+)');
  }
  return TotalCheck(
    totalKb: _field(dumpsys, 'TOTAL PSS', r'TOTAL PSS:\s*(\d+)'),
    componentsKb: sum,
  );
}
