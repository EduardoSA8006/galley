// CPU dos processos do app (spec §10.7): tempo em `sched` por processo e
// residência por frequência, do `cpu.sql`; conferência por `/proc/<pid>/stat`.

import 'trace_processor.dart';

/// Linhas `kind = 'cpu_ms'` do `cpu.sql`: pid → ms de CPU na janela.
Map<int, double> parseCpuMs(String csv) => _byKind(csv, 'cpu_ms');

/// Linhas `kind = 'freq_ms'` do `cpu.sql`: frequência (kHz) → ms de CPU dos
/// processos do app rodando nela. Não cobre o trecho antes da primeira
/// mudança de frequência de cada núcleo (o ftrace só emite na mudança).
Map<int, double> parseFreqResidencyMs(String csv) => _byKind(csv, 'freq_ms');

Map<int, double> _byKind(String csv, String kind) {
  requireHeader(csv, const ['kind', 'key', 'value']);
  return {
    for (final r in parseQueryCsv(csv))
      if (r['kind'] == kind) requireInt(r, 'key'): requireDouble(r, 'value'),
  };
}

/// `utime` e `stime` de um `/proc/<pid>/stat`, em ticks do relógio
/// (`CLK_TCK`).
final class ProcTimes {
  const ProcTimes({required this.utimeTicks, required this.stimeTicks});

  final int utimeTicks;
  final int stimeTicks;

  int get totalTicks => utimeTicks + stimeTicks;
}

/// Lê `utime` (campo 14) e `stime` (15) de [stat]. O nome (campo 2) fica
/// entre parênteses e pode ter espaços e parênteses: os campos contam a
/// partir do **último** `)`. Linha sem `)` ou curta → [FormatException].
ProcTimes parseProcStat(String stat) {
  final close = stat.lastIndexOf(')');
  if (close < 0) throw FormatException('/proc/<pid>/stat sem nome', stat);
  // Depois do `)` vem o campo 3 (estado): campo n está no índice n − 3.
  final rest = stat.substring(close + 1).trim().split(RegExp(r'\s+'));
  if (rest.length < 13) {
    throw FormatException('/proc/<pid>/stat curto', stat);
  }
  final utime = int.tryParse(rest[14 - 3]);
  final stime = int.tryParse(rest[15 - 3]);
  if (utime == null || stime == null) {
    throw FormatException('/proc/<pid>/stat: utime/stime inválidos', stat);
  }
  return ProcTimes(utimeTicks: utime, stimeTicks: stime);
}
