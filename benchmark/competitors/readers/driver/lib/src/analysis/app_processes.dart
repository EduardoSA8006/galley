// Processos que pertencem a um app (spec §10.8): os do pacote (`<pkg>` e
// `<pkg>:*`) mais os isolados (`u0_i*`, ex.: renderer do WebView
// `…:sandboxed_process*`) cujo serviço tem como cliente um processo do app.
// Isolados de outros apps ficam de fora. O PSS nunca soma execuções
// diferentes: [sumApp] exige que os pids sejam os lidos no começo.
//
// A forma exata de `dumpsys activity services` sai da fixture real (Task 18);
// a regra de somar não muda.

import 'meminfo.dart';

/// Pids do app, separados em próprios e isolados (renderer).
final class AppPids {
  const AppPids({required this.own, required this.isolated});

  final Set<int> own;
  final Set<int> isolated;

  Set<int> get all => {...own, ...isolated};
}

/// Pids do app [package] (próprios + isolados atribuídos). [ps] é a saída de
/// `ps -A -o USER,PID,PPID,NAME` (colunas lidas pelo cabeçalho),
/// [activityProcesses] a de `dumpsys activity processes` e [services] a de
/// `dumpsys activity services`.
///
/// Falha alto em vez de omitir o renderer em silêncio ([FormatException]):
/// - [services] sem nenhum bloco `ServiceRecord` (formato não reconhecido);
/// - com [expectRenderer], há isolados (`u0_i*`) no `ps` e nenhum foi ligado
///   ao app. Leitores sem WebView passam `expectRenderer: false`, pois isolados
///   de outros apps são esperados.
Set<int> appPids({
  required String package,
  required String ps,
  required String activityProcesses,
  required String services,
  bool expectRenderer = true,
}) => appPidsDetailed(
  package: package,
  ps: ps,
  activityProcesses: activityProcesses,
  services: services,
  expectRenderer: expectRenderer,
).all;

/// Como [appPids], mantendo a separação própria/isolada.
AppPids appPidsDetailed({
  required String package,
  required String ps,
  required String activityProcesses,
  required String services,
  bool expectRenderer = true,
}) {
  bool isOwn(String name) => name == package || name.startsWith('$package:');

  final own = <int>{};
  final isolatedInPs = <int>{};
  final inPs = <int>{};
  for (final p in _parsePs(ps)) {
    inPs.add(p.pid);
    if (isOwn(p.name)) {
      own.add(p.pid);
    } else if (RegExp(r'^u\d+_i\d+$').hasMatch(p.user)) {
      isolatedInPs.add(p.pid);
    }
  }
  // `ProcessRecord{hash pid:nome/uid}`: o processo do pacote também aparece
  // aqui; só vale se ainda estiver no `ps` (registro em cache pode estar morto).
  final record = RegExp(r'ProcessRecord\{\w+ (\d+):([^/}\s]+)');
  for (final m in record.allMatches(activityProcesses)) {
    final pid = int.parse(m.group(1)!);
    if (isOwn(m.group(2)!) && inPs.contains(pid)) own.add(pid);
  }

  final blocks = _serviceBlocks(services);
  if (blocks.isEmpty) {
    throw FormatException(
      'dumpsys activity services sem nenhum ServiceRecord',
      services,
    );
  }
  final isolated = <int>{};
  for (final block in blocks) {
    final app = RegExp(r'\bapp=ProcessRecord\{\w+ (\d+):').firstMatch(block);
    if (app == null) continue;
    final pid = int.parse(app.group(1)!);
    if (!isolatedInPs.contains(pid)) continue;
    final clients = RegExp(
      r'Client AppBindRecord\{\w+ ProcessRecord\{\w+ (\d+):',
    ).allMatches(block).map((m) => int.parse(m.group(1)!));
    if (clients.any(own.contains)) isolated.add(pid);
  }
  if (expectRenderer && isolatedInPs.isNotEmpty && isolated.isEmpty) {
    throw FormatException(
      'há processos isolados no ps (${(isolatedInPs.toList()..sort())}) e '
      'nenhum foi ligado ao app $package pelo dumpsys activity services',
      services,
    );
  }
  return AppPids(own: own, isolated: isolated);
}

/// Motivo de invalidar a amostra de memória, ou `null` se vale. Um leitor que
/// espera renderer de WebView (`ReaderSpec.webviewRenderer`) sem nenhum
/// isolado atribuído → `'sem-renderer'` (contaria a menos, spec §10.8).
String? memoryInvalidReason({
  required bool expectsRenderer,
  required AppPids pids,
}) => expectsRenderer && pids.isolated.isEmpty ? 'sem-renderer' : null;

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

  /// Valor principal: `TOTAL PSS` somado em todos os processos (já inclui o
  /// swap; ver `meminfo.dart`).
  int get totalPssKb => byPid.values.fold(0, (a, m) => a + m.totalPssKb);

  /// Só informativo; não entra no valor principal.
  int get totalSwapPssKb =>
      byPid.values.fold(0, (a, m) => a + m.totalSwapPssKb);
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
