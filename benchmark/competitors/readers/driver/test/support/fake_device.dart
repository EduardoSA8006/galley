import 'dart:collection';
import 'dart:io';

import 'package:galley_bench_readers/src/analysis/ink.dart';
import 'package:galley_bench_readers/src/analysis/timeline.dart';
import 'package:galley_bench_readers/src/device/adb.dart';
import 'package:galley_bench_readers/src/device/device.dart';

import 'fake_clock.dart';

/// Dublê do aparelho (F2): grava cada chamada em [log] (o comando `adb shell`
/// equivalente, em ordem) e devolve saídas roteirizadas por fila; fila vazia
/// lança [StateError]. A Task 17 só acrescenta filas.
final class FakeDevice implements Device {
  FakeDevice({this.clock});

  /// Com relógio, o `deviceNs` acompanha `clock.nowMs()` (e cresce sempre).
  final FakeClock? clock;

  final List<String> log = [];

  /// Arquivos no aparelho (caminho → conteúdo), mexidos pelos comandos
  /// `cat <p> 2>/dev/null || true`, `rm -f <p>` e
  /// `mkdir -p <dir> && printf '%s' <texto> > <p>` (o marcador de ajustes).
  final Map<String, String> files = {};

  @override
  bool traceMarkerDenied = false;

  final Queue<String> roiHashes = Queue();
  final Queue<int?> pids = Queue();
  final Queue<ThermalReading> thermalReadings = Queue();
  final Queue<String> meminfos = Queue();
  final Queue<Battery> batteries = Queue();
  final Queue<AppProcessesDump> appProcessDumps = Queue();
  final Queue<String> procStats = Queue();
  final Queue<int> amStartTotals = Queue();

  // Fontes da Task 17: usadas só quando a fila correspondente está vazia
  // (sem elas, fila vazia continua lançando).

  /// Pid de cada chamada de [pid].
  int? Function(String pkg)? pidOf;

  /// Saída de cada [meminfo].
  String Function(int pid)? meminfoOf;

  /// Saídas de cada [appProcesses].
  AppProcessesDump Function(String pkg)? appProcessesOf;

  /// Leitura de cada [thermals].
  ThermalReading Function()? thermalsOf;

  /// Leitura de cada [battery].
  Battery Function()? batteryOf;

  /// Hash de cada [roiHash].
  String Function(Rect roi)? roiHashOf;

  /// Saída de cada [procStat].
  String Function(int pid)? procStatOf;

  /// `true` = `stopScreenrecord`/`stopPerfetto` criam o arquivo "puxado"
  /// (vazio) em `localDir`.
  bool writePulledFiles = false;

  /// Respostas do [shell] pelo prefixo do comando (o primeiro que casa):
  /// `String` ou `String Function(String comando)`.
  final Map<String, Object> shellReplies = {};

  /// Resposta para comando sem prefixo em [shellReplies]; `null` = lança.
  String? shellFallback;

  /// Pedidos de [roiHash], em ordem.
  final List<Rect> roiRequests = [];

  int _lastNs = 1000000000000;

  /// Instante do aparelho: crescente e, com [clock], ≥ `nowMs × 10⁶`.
  int nextNs() {
    final fromClock = (clock?.nowMs() ?? 0) * 1000000;
    _lastNs = fromClock > _lastNs ? fromClock : _lastNs + 1000;
    return _lastNs;
  }

  T _take<T>(Queue<T> q, String what, [T Function()? source]) {
    if (q.isEmpty) {
      if (source != null) return source();
      throw StateError('FakeDevice: fila "$what" acabou');
    }
    return q.removeFirst();
  }

  String _pulled(String path) {
    if (writePulledFiles) {
      // Como o `adb pull`: a pasta de destino tem de existir.
      File(path).writeAsBytesSync(const []);
    }
    return path;
  }

  static String _unquote(String q) => q.startsWith("'")
      ? q.substring(1, q.length - 1).replaceAll(r"'\''", "'")
      : q;

  String? _fileCommand(String command) {
    final cat = RegExp(r'^cat (\S+) 2>/dev/null \|\| true$')
        .firstMatch(command);
    if (cat != null) return files[cat.group(1)!] ?? '';
    final rm = RegExp(r'^rm -f (\S+)$').firstMatch(command);
    if (rm != null) {
      files.remove(rm.group(1)!);
      return '';
    }
    final write = RegExp(
      r"^mkdir -p \S+ && printf '%s' (.*) > (\S+)$",
      dotAll: true,
    ).firstMatch(command);
    if (write != null) {
      files[write.group(2)!] = _unquote(write.group(1)!);
      return '';
    }
    return null;
  }

  @override
  Future<String> shell(String command) async {
    log.add(command);
    final fileReply = _fileCommand(command);
    if (fileReply != null) return fileReply;
    for (final e in shellReplies.entries) {
      if (command.startsWith(e.key)) {
        final v = e.value;
        return v is String ? v : (v as String Function(String))(command);
      }
    }
    final f = shellFallback;
    if (f != null) return f;
    throw StateError('FakeDevice: sem resposta para "$command"');
  }

  @override
  Future<void> push(String local, String remote) async =>
      log.add('push $local $remote');

  @override
  Future<void> pull(String remote, String local) async =>
      log.add('pull $remote $local');

  @override
  Future<void> install(String apk) async => log.add('install -r $apk');

  @override
  Future<void> uninstall(String pkg) async =>
      log.add('uninstall ${requireBenchPackage(pkg)}');

  @override
  Future<void> forceStop(String pkg) async =>
      log.add('am force-stop ${requireBenchPackage(pkg)}');

  @override
  Future<void> pmClear(String pkg) async =>
      log.add('pm clear ${requireBenchPackage(pkg)}');

  @override
  Future<AmStart> start(
    String pkg, {
    String? book,
    required String mode,
    bool autoOpen = false,
  }) async {
    final ns = nextNs();
    log.add(
      AdbDevice.amStartCommand(pkg, book: book, mode: mode, autoOpen: autoOpen),
    );
    return (
      deviceNs: ns,
      amStartTotalMs: amStartTotals.isEmpty ? 0 : amStartTotals.removeFirst(),
    );
  }

  @override
  Future<int> press(int x, int y, {int ms = 80}) async {
    final ns = nextNs();
    log.add('input swipe $x $y $x $y $ms');
    return ns;
  }

  @override
  Future<int> back() async {
    final ns = nextNs();
    log.add('input keyevent 4');
    return ns;
  }

  @override
  Future<int?> pid(String pkg) async {
    log.add('pidof $pkg');
    final f = pidOf;
    return _take(pids, 'pid', f == null ? null : () => f(pkg));
  }

  @override
  Future<int> startScreenrecord(
    String name, {
    String size = '540x1204',
    int bitRate = 8000000,
    int timeLimitS = maxScreenrecordS,
  }) async {
    final ns = nextNs();
    log.add(
      'screenrecord --size $size --bit-rate $bitRate '
      '--time-limit $timeLimitS $name',
    );
    _recording = name;
    return ns;
  }

  String? _recording;

  /// `true` = o `stopScreenrecord` lança (falha do aparelho).
  bool failStopScreenrecord = false;

  /// Gravações que o `screenrecord` "parou sozinho" (vídeo cortado).
  final Set<String> screenrecordDied = {};

  @override
  Future<({int deviceNs, String file, bool wasRunning})> stopScreenrecord(
    String localDir,
  ) async {
    final ns = nextNs();
    log.add('kill -INT screenrecord');
    if (failStopScreenrecord) {
      _recording = null;
      throw StateError('FakeDevice: stopScreenrecord falhou');
    }
    final name = _recording;
    _recording = null;
    return (
      deviceNs: ns,
      file: _pulled('$localDir/${name ?? 'screenrecord'}.mp4'),
      wasRunning: !screenrecordDied.contains(name),
    );
  }

  @override
  Future<int> startPerfetto(String configLocal, String name) async {
    final ns = nextNs();
    log.add('perfetto $configLocal $name');
    return ns;
  }

  @override
  Future<({int deviceNs, String file})> stopPerfetto(String localDir) async {
    final ns = nextNs();
    log.add('kill -TERM perfetto');
    return (deviceNs: ns, file: _pulled('$localDir/trace.pftrace'));
  }

  @override
  Future<List<TimelineEvent>> runGestureScript(GestureScriptArgs a) async {
    log.add('sh $deviceBenchDir/gestures.sh ${a.argv.join(' ')}');
    final out = <TimelineEvent>[];
    for (var i = 0; i < a.count; i++) {
      out.add(TimelineEvent('gesture-${a.firstIndex + i}', nextNs()));
      // Com relógio, o gesto leva a duração do roteiro.
      clock?.advance(Duration(milliseconds: a.durationMs));
    }
    return out;
  }

  @override
  Future<({int deviceNs, String dump})> meminfo(int pid) async {
    final ns = nextNs();
    log.add('dumpsys meminfo $pid');
    final f = meminfoOf;
    return (
      deviceNs: ns,
      dump: _take(meminfos, 'meminfo', f == null ? null : () => f(pid)),
    );
  }

  @override
  Future<AppProcessesDump> appProcesses(String pkg) async {
    log.add('appProcesses $pkg');
    final f = appProcessesOf;
    return _take(
      appProcessDumps,
      'appProcesses',
      f == null ? null : () => f(pkg),
    );
  }

  @override
  Future<String> procStat(int pid) async {
    log.add('cat /proc/$pid/stat');
    final f = procStatOf;
    return _take(procStats, 'procStat', f == null ? null : () => f(pid));
  }

  @override
  Future<ThermalReading> thermals() async {
    log.add('thermals');
    return _take(thermalReadings, 'thermals', thermalsOf);
  }

  @override
  Future<Battery> battery() async {
    log.add('dumpsys battery');
    return _take(batteries, 'battery', batteryOf);
  }

  @override
  Future<String> screencap(String localPath) async {
    log.add('screencap -p $localPath');
    return localPath;
  }

  @override
  Future<RoiCapture> roiHash(Rect roiPx) async {
    final ns = nextNs();
    roiRequests.add(roiPx);
    log.add(
      'roiHash ${roiPx.left},${roiPx.top},${roiPx.width},${roiPx.height}',
    );
    final f = roiHashOf;
    final h = _take(roiHashes, 'roiHash', f == null ? null : () => f(roiPx));
    return (hash: h, deviceNs: ns);
  }
}
