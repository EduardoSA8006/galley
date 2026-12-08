import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;

import '../analysis/ink.dart' show Rect;
import '../config/campaign_config.dart';
import '../data/campaign_info.dart';
import '../device/device.dart';
import '../device/stable_wait.dart';
import '../paths.dart';
import '../run/calibration_file.dart';
import '../run/runner.dart' show calibrationPathFor;
import 'command_failure.dart';
import 'device_options.dart';
import 'install_command.dart' show pushBook, readBookManifest, verifiedApk;

/// ROI da espera estável sem calibração: a tela do A13 (1080 × 2408) sem a
/// barra de status (80 px) e sem a de navegação (144 px).
const Rect defaultStableRoi = Rect(0, 80, 1080, 2184);

/// Capturas de referência de um leitor num livro (Task 18).
///
/// `calibrate --campaign <c> --reader <id> --book <id>` (mais `--mode` e
/// `--turns 30`): no mesmo estado das execuções (prelúdio da Task 17:
/// `pm clear` → livro → abertura de aquecimento → `force-stop`), abre o livro
/// (`autoOpen`), espera a página estável e grava
/// `screens/<leitor>-<livro>-p1.jpg` (JPEG de 540 px de largura): a página da
/// abertura, a referência da `pagina-errada` do cenário A; depois [turns]
/// viradas, cada uma depois da página estável, e `-p31.jpg`. Com `--mode scroll`, rolagens no lugar das
/// viradas e `-scroll-p1.jpg`/`-scroll-end.jpg` (quadro final da rolagem).
/// Instala o host se preciso (o mesmo APK conferido do `install`).
final class CalibrateCommand extends Command<int> {
  /// [root] é a pasta `readers/`; [device] substitui o aparelho (testes).
  /// [jpeg] substitui a conversão PNG → JPEG pelo `ffmpeg` (testes).
  CalibrateCommand({
    this._root,
    this._device,
    Clock? clock,
    Future<void> Function(String png, String jpg)? jpeg,
  }) : _clock = clock ?? const SystemClock(),
       _toJpeg = jpeg ?? _ffmpegJpeg {
    argParser
      ..addOption(
        'campaign',
        help: 'Campanha (pasta em results/).',
        mandatory: true,
      )
      ..addOption('reader', help: 'Host (leitor ou baseline).', mandatory: true)
      ..addOption('book', help: 'Id do livro.', mandatory: true)
      ..addOption(
        'mode',
        allowed: ['paginated', 'scroll'],
        help: 'Modo do leitor (padrão: paginated se o leitor pagina).',
      )
      ..addOption(
        'turns',
        defaultsTo: '30',
        help: 'Viradas (ou rolagens) até a captura final.',
      );
    addSerialOption(argParser);
  }

  final Directory? _root;
  final Device Function()? _device;
  final Clock _clock;
  final Future<void> Function(String png, String jpg) _toJpeg;

  @override
  String get name => 'calibrate';

  @override
  String get description =>
      'Captura as referências de um leitor num livro (página 1 e 31).';

  @override
  Future<int> run() async {
    final args = argResults!;
    final readers = (_root ?? readersRoot()).path;
    final campaignDir = p.join(readers, 'results', args['campaign'] as String);
    final cfg = CampaignConfig.load(p.join(readers, 'campaign.yaml'));
    final host = args['reader'] as String;
    final book = args['book'] as String;
    final spec = cfg.hosts[host];
    if (spec == null) {
      throw CommandFailure('Host desconhecido: $host.');
    }
    if (!cfg.books.any((b) => b.id == book)) {
      throw CommandFailure('Livro desconhecido: $book.');
    }
    final reader = cfg.readers.where((r) => r.id == host).firstOrNull;
    final mode =
        (args['mode'] as String?) ??
        (reader == null
            ? 'blank'
            : reader.paginated
            ? 'paginated'
            : 'scroll');
    final vertical = mode == 'scroll';
    final turns = int.parse(args['turns'] as String);

    final calPath = calibrationPathFor(campaignDir, readers);
    final cal = File(calPath).existsSync()
        ? CalibrationFile.load(calPath)
        : null;
    // Sem `calibration.json`, ou sem a entrada deste host e livro (antes da
    // calibração), vale o padrão, com aviso; um arquivo malformado sobe.
    T? fromCal<T>(String what, T Function(CalibrationFile c) f) {
      if (cal == null) return null;
      final v = _orNull(() => f(cal));
      if (v == null) {
        stderr.writeln('aviso: $calPath sem $what de $host/$book; padrão.');
      }
      return v;
    }

    final roi =
        fromCal('stableRoi', (c) => c.stableRoi(host, book)) ??
        defaultStableRoi;
    final gesture = vertical ? cfg.scroll : cfg.turn;
    final swipe =
        fromCal(
          'swipe',
          (c) => vertical
              ? c.scrollSwipe(host, book, distancePx: gesture.distancePx)
              : c.turnSwipe(host, book, distancePx: gesture.distancePx),
        ) ??
        _defaultSwipe(roi, gesture.distancePx, vertical: vertical);

    final d =
        _device?.call() ??
        await adbDeviceFor(
          args['serial'] as String?,
          clock: _clock,
          readersDir: readers,
        );
    final installed = await d.shell('pm path ${spec.package} || true');
    if (!installed.contains('package:')) {
      // Instala se preciso, do mesmo build que o `install` usaria.
      final builds = Directory(p.join(campaignDir, 'builds')).existsSync()
          ? p.join(campaignDir, 'builds')
          : p.join(readers, 'builds');
      final infoPath = p.join(campaignDir, 'campaign.json');
      final apk = verifiedApk(
        spec,
        cfg: cfg,
        buildsDir: builds,
        hostsDir: p.join(readers, 'hosts'),
        recordedSha256: File(infoPath).existsSync()
            ? CampaignInfo.load(infoPath).apkSha256[host]
            : null,
      );
      stdout.writeln('Instalando ${spec.package} ($apk)');
      await d.install(apk);
    }

    Future<void> stable(String what, int firstPollMs) async {
      final w = await waitStable(
        d,
        roi,
        firstPollMs: firstPollMs,
        pollMs: cfg.thresholds.stablePollMs,
        timeoutMs: cfg.thresholds.stableTimeoutMs,
        clock: _clock,
      );
      if (!w.stable) {
        throw CommandFailure('$host/$book: $what não estabilizou.');
      }
    }

    Future<void> gestures(int count, String log) async {
      for (var i = 0; i < count; i++) {
        await d.runGestureScript(
          GestureScriptArgs(
            kind: vertical ? 'scroll' : 'turn',
            count: 1,
            cadenceMs: cfg.cadenceMs,
            x1: swipe.x1,
            y1: swipe.y1,
            x2: swipe.x2,
            y2: swipe.y2,
            durationMs: gesture.durationMs,
            log: '$deviceBenchDir/$log',
            firstIndex: i,
          ),
        );
        await stable('gesto $i', 2000);
      }
    }

    final screens = Directory(p.join(campaignDir, 'screens'))
      ..createSync(recursive: true);
    final prefix = vertical && reader != null && reader.paginated
        ? '$host-$book-scroll'
        : '$host-$book';
    final last = vertical ? 'end' : 'p${turns + 1}';

    // Prelúdio das execuções: sem ele, um leitor que guarda a posição
    // (cosmos_epub) abriria onde a calibração anterior parou.
    await d.pmClear(spec.package);
    await pushBook(
      d,
      spec.package,
      cfg.books.firstWhere((b) => b.id == book),
      booksDir: p.join(readers, '.books'),
      bookSha256: readBookManifest(p.join(readers, 'books', 'manifest.json')),
      clock: _clock,
    );
    await d.forceStop(spec.package);
    await d.start(spec.package, book: book, mode: mode, autoOpen: true);
    await stable('aquecimento', cfg.thresholds.stableMinFirstPollMs);
    await d.forceStop(spec.package);
    await d.start(spec.package, book: book, mode: mode, autoOpen: true);
    await stable('abertura', cfg.thresholds.stableMinFirstPollMs);
    final p1 = await _jpeg(d, p.join(screens.path, '$prefix-p1.jpg'));
    stdout.writeln('Gravado $p1');
    await gestures(turns, 'cal.log');
    final pn = await _jpeg(d, p.join(screens.path, '$prefix-$last.jpg'));
    stdout.writeln('Gravado $pn');
    await d.forceStop(spec.package);
    return 0;
  }

  /// `screencap` → JPEG de 540 px de largura em [path].
  Future<String> _jpeg(Device d, String path) async {
    final tmp = Directory.systemTemp.createTempSync('bench_cal');
    try {
      await _toJpeg(await d.screencap(p.join(tmp.path, 'cap.png')), path);
      return path;
    } finally {
      tmp.deleteSync(recursive: true);
    }
  }
}

Future<void> _ffmpegJpeg(String png, String jpg) async {
  final r = await Process.run('ffmpeg', [
    '-v',
    'error',
    '-y',
    '-i',
    png,
    '-vf',
    'scale=540:-2',
    '-q:v',
    '3',
    jpg,
  ]);
  if (r.exitCode != 0) {
    throw CommandFailure('ffmpeg falhou em $jpg: ${r.stderr}');
  }
}

/// Valor de [f], ou `null` se o `calibration.json` não tem a entrada (a
/// leitura lança `StateError` para chave ausente). Outros erros sobem.
T? _orNull<T>(T Function() f) {
  try {
    return f();
  } on StateError {
    return null;
  }
}

Swipe _defaultSwipe(Rect r, int distancePx, {required bool vertical}) {
  final cx = r.left + r.width ~/ 2;
  final cy = r.top + r.height ~/ 2;
  final half = distancePx ~/ 2;
  return vertical
      ? (x1: cx, y1: cy + half, x2: cx, y2: cy - half)
      : (x1: cx + half, y1: cy, x2: cx - half, y2: cy);
}
