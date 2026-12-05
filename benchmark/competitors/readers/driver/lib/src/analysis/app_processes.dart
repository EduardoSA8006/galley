// Processos que pertencem a um app (spec §10.8): os do pacote (`<pkg>` e
// `<pkg>:*`) mais os isolados (`u0_i*`, ex.: renderer do WebView
// `…:sandboxed_process*`) cujo serviço tem como cliente um processo do app.
// Isolados de outros apps ficam de fora. O PSS nunca soma execuções
// diferentes: [sumApp] exige que os pids sejam os lidos no começo.
//
// A forma exata de `dumpsys activity services` sai da fixture real (Task 18);
// a regra de somar não muda.

import 'meminfo.dart';

/// Pids do app [package]. [ps] é a saída de `ps -A -o USER,PID,PPID,NAME`
/// (colunas lidas pelo cabeçalho), [activityProcesses] a de
/// `dumpsys activity processes` e [services] a de `dumpsys activity services`.
Set<int> appPids({
  required String package,
  required String ps,
  required String activityProcesses,
  required String services,
}) {
  bool isOwn(String name) => name == package || name.startsWith('$package:');

  final own = <int>{};
  final isolated = <int>{};
  for (final p in _parsePs(ps)) {
    if (isOwn(p.name)) {
      own.add(p.pid);
    } else if (RegExp(r'^u\d+_i\d+$').hasMatch(p.user)) {
      isolated.add(p.pid);
    }
  }
  // `ProcessRecord{hash pid:nome/uid}`: o processo do pacote também aparece aqui.
  final record = RegExp(r'ProcessRecord\{\w+ (\d+):([^/}\s]+)');
  for (final m in record.allMatches(activityProcesses)) {
    if (isOwn(m.group(2)!)) own.add(int.parse(m.group(1)!));
  }

  final result = {...own};
  for (final block in _serviceBlocks(services)) {
    final app = RegExp(r'\bapp=ProcessRecord\{\w+ (\d+):').firstMatch(block);
    if (app == null) continue;
    final pid = int.parse(app.group(1)!);
    if (!isolated.contains(pid)) continue;
    final clients = RegExp(
      r'Client AppBindRecord\{\w+ ProcessRecord\{\w+ (\d+):',
    ).allMatches(block).map((m) => int.parse(m.group(1)!));
    if (clients.any(own.contains)) result.add(pid);
  }
  return result;
}

typedef _PsRow = ({String user, int pid, String name});

List<_PsRow> _parsePs(String ps) {
  final lines = ps.split('\n').where((l) => l.trim().isNotEmpty).toList();
  if (lines.isEmpty) return const [];
  final header = lines.first.trim().split(RegExp(r'\s+'));
  final iUser = header.indexOf('USER');
  final iPid = header.indexOf('PID');
  final iName = header.indexOf('NAME');
  if (iUser < 0 || iPid < 0 || iName < 0) {
    throw FormatException('ps sem as colunas USER, PID e NAME', lines.first);
  }
  final rows = <_PsRow>[];
  for (final line in lines.skip(1)) {
    final f = line.trim().split(RegExp(r'\s+'));
    if (f.length <= iName) continue;
    final pid = int.tryParse(f[iPid]);
    if (pid == null) continue;
    // NAME é a última coluna e pode ter espaços.
    rows.add((user: f[iUser], pid: pid, name: f.sublist(iName).join(' ')));
  }
  return rows;
}

List<String> _serviceBlocks(String services) {
  final starts = RegExp(r'\* ServiceRecord\{').allMatches(services).toList();
  return [
    for (var i = 0; i < starts.length; i++)
      services.substring(
        starts[i].start,
        i + 1 < starts.length ? starts[i + 1].start : services.length,
      ),
  ];
}

/// Memória do app: por processo e somada.
final class AppMemory {
  const AppMemory({required this.byPid});

  final Map<int, MemInfo> byPid;

  int get totalPssKb => byPid.values.fold(0, (a, m) => a + m.totalPssKb);
  int get totalSwapPssKb =>
      byPid.values.fold(0, (a, m) => a + m.totalSwapPssKb);

  /// Valor principal: PSS + Swap PSS somados em todos os processos.
  int get pssPlusSwapKb => totalPssKb + totalSwapPssKb;
}

/// Soma [byPid]. Se as chaves diferem de [expectedPids] (processo reiniciado
/// ou novo) → `StateError('pid-mudou')`.
AppMemory sumApp(Map<int, MemInfo> byPid, {required Set<int> expectedPids}) {
  final keys = byPid.keys.toSet();
  if (keys.length != expectedPids.length || !keys.containsAll(expectedPids)) {
    throw StateError(
      'pid-mudou: lidos ${(keys.toList()..sort())}, '
      'esperados ${(expectedPids.toList()..sort())}',
    );
  }
  return AppMemory(byPid: Map.unmodifiable(byPid));
}
