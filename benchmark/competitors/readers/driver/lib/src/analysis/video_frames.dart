// Extração dos quadros do vídeo (`ffprobe` + `ffmpeg` em fluxo) e o resumo
// de cada quadro numa passada única (spec §10.2, F4).
//
// O `screenrecord` só emite quadro quando a tela muda: o vídeo é esparso, o
// analisador nunca supõe cadência fixa e um intervalo sem quadro significa
// "tela igual ao último quadro".

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../build/build_host.dart';
import '../config/campaign_config.dart';
import 'ink.dart';

export '../build/build_host.dart' show ProcessRunner, ProcessStarter;
export 'ink.dart';

/// Tempos de apresentação (`best_effort_timestamp_time`, em segundos, um por
/// linha) → ms, arredondados ao microssegundo.
List<double> parseFramePts(String ffprobeCsv) {
  final out = <double>[];
  for (final raw in const LineSplitter().convert(ffprobeCsv)) {
    // Com várias entradas o `csv=p=0` pode deixar vírgula sobrando.
    final line = raw.trim().replaceAll(RegExp(r',+$'), '');
    if (line.isEmpty) continue;
    final s = double.tryParse(line);
    if (s == null) {
      throw StateError('tempo de quadro inválido no ffprobe: "$line"');
    }
    out.add((s * 1e6).round() / 1000);
  }
  return out;
}

/// Quadros em cinza de [video], em fluxo e com memória limitada.
///
/// O `ffprobe` (via [run]) dá as dimensões e os tempos; o `ffmpeg` (via
/// [start]) entrega os bytes crus pelo `stdout`, cortados em quadros à medida
/// que chegam. O buffer guarda no máximo um quadro incompleto e cada quadro é
/// emitido antes do próximo pedaço ser lido, então um vídeo de 45 s nunca fica
/// inteiro na memória.
///
/// Nº de quadros ≠ nº de tempos, bytes sobrando que não fecham um quadro ou
/// saída ≠ 0 do `ffmpeg` → [StateError].
Stream<GrayFrame> extractFrames(
  String video, {
  required ProcessRunner run,
  required ProcessStarter start,
}) async* {
  final dims = await run('ffprobe', [
    '-v',
    'error',
    '-select_streams',
    'v:0',
    '-show_entries',
    'stream=width,height',
    '-of',
    'csv=p=0',
    video,
  ]);
  if (dims.exitCode != 0) {
    throw StateError(
      'ffprobe (dimensões) saiu com ${dims.exitCode}: '
      '${dims.stderr}',
    );
  }
  final wh = (dims.stdout as String).trim().split(RegExp(r'[,\s]+'));
  final width = wh.isNotEmpty ? int.tryParse(wh[0]) : null;
  final height = wh.length > 1 ? int.tryParse(wh[1]) : null;
  if (width == null || height == null || width <= 0 || height <= 0) {
    throw StateError('dimensões inválidas no ffprobe: "${dims.stdout}"');
  }

  final ptsRes = await run('ffprobe', [
    '-v',
    'error',
    '-select_streams',
    'v:0',
    '-show_entries',
    'frame=best_effort_timestamp_time',
    '-of',
    'csv=p=0',
    video,
  ]);
  if (ptsRes.exitCode != 0) {
    throw StateError(
      'ffprobe (tempos) saiu com ${ptsRes.exitCode}: '
      '${ptsRes.stderr}',
    );
  }
  final pts = parseFramePts(ptsRes.stdout as String);

  final proc = await start('ffmpeg', [
    '-hide_banner',
    '-loglevel',
    'error',
    '-nostdin',
    '-i',
    video,
    '-vf',
    'format=gray',
    '-fps_mode',
    'passthrough',
    '-f',
    'rawvideo',
    '-',
  ]);
  // O stderr é drenado em paralelo (senão o ffmpeg trava com o pipe cheio);
  // guarda só o fim, para a mensagem de erro. Um erro de leitura do stderr
  // não pode ficar sem tratamento quando o caminho de erro do stdout sai antes
  // de esperá-lo: vira uma nota no fim do texto.
  final errTail = StringBuffer();
  final errDone = proc.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .forEach((s) {
        errTail.write(s);
        if (errTail.length > 4096) {
          final keep = errTail.toString().substring(errTail.length - 2048);
          errTail
            ..clear()
            ..write(keep);
        }
      })
      .catchError((Object e) => errTail.write('\n(stderr ilegível: $e)'));

  final frameSize = width * height;
  var buf = Uint8List(frameSize);
  var filled = 0;
  var index = 0;
  try {
    await for (final chunk in proc.stdout) {
      var offset = 0;
      while (offset < chunk.length) {
        final n = (chunk.length - offset < frameSize - filled)
            ? chunk.length - offset
            : frameSize - filled;
        buf.setRange(filled, filled + n, chunk, offset);
        filled += n;
        offset += n;
        if (filled == frameSize) {
          if (index >= pts.length) {
            throw StateError(
              'ffmpeg entregou mais quadros que os ${pts.length} tempos do '
              'ffprobe',
            );
          }
          yield GrayFrame(
            tMs: pts[index++],
            width: width,
            height: height,
            pixels: buf,
          );
          buf = Uint8List(frameSize);
          filled = 0;
        }
      }
    }
  } finally {
    // Se o consumidor parar no meio, não deixa o ffmpeg órfão.
    if (index < pts.length || filled != 0) proc.kill();
  }
  final code = await proc.exitCode;
  await errDone;
  if (code != 0) {
    throw StateError('ffmpeg saiu com $code: ${errTail.toString().trim()}');
  }
  if (filled != 0) {
    throw StateError(
      'sobraram $filled bytes que não fecham um quadro de $width × $height',
    );
  }
  if (index != pts.length) {
    throw StateError(
      'ffmpeg entregou $index quadros e o ffprobe ${pts.length} tempos',
    );
  }
}

/// Geometria da análise, do `calibration.json` (Task 18).
final class AnalysisGeometry {
  const AnalysisGeometry({
    required this.roi,
    required this.bars,
    this.band,
    required this.touchBoxes,
  });

  factory AnalysisGeometry.fromJson(Map<String, Object?> json) =>
      AnalysisGeometry(
        roi: Rect.fromJson(json['roi']! as Map<String, Object?>),
        bars: [
          for (final b in json['bars']! as List<Object?>)
            Rect.fromJson(b! as Map<String, Object?>),
        ],
        band: json['band'] == null
            ? null
            : Rect.fromJson(json['band']! as Map<String, Object?>),
        touchBoxes: {
          for (final e in (json['touchBoxes']! as Map<String, Object?>).entries)
            e.key: Rect.fromJson(e.value! as Map<String, Object?>),
        },
      );

  /// Área de texto analisada.
  final Rect roi;

  /// Barras de status e de navegação.
  final List<Rect> bars;

  /// Faixa do gesto (±80 px em volta da linha do swipe), se houver.
  final Rect? band;

  /// Caixas de toque: `sync`, `button`, `gestureStart`, `gestureEnd`.
  final Map<String, Rect> touchBoxes;

  Map<String, Object?> toJson() => {
    'roi': roi.toJson(),
    'bars': [for (final b in bars) b.toJson()],
    'band': band?.toJson(),
    'touchBoxes': {for (final e in touchBoxes.entries) e.key: e.value.toJson()},
  };
}

/// Resumo de um quadro.
final class FrameSummary {
  const FrameSummary({
    required this.tMs,
    required this.changed,
    required this.changedOutsideBars,
    required this.changedOutsideBand,
    required this.ink,
    required this.touchIn,
  });

  final double tMs;

  /// Mudou na ROI em relação ao quadro anterior.
  final bool changed;

  /// Mudou na tela inteira fora das barras.
  final bool changedOutsideBars;

  /// Mudou na ROI fora da faixa do gesto (sem faixa, igual a [changed]).
  final bool changedOutsideBand;

  /// Máscara de tinta da ROI (sem as barras).
  final InkMask ink;

  /// Chaves de `touchBoxes` com o círculo do toque.
  final Set<String> touchIn;
}

/// Resume [frames] numa passada única: guarda só o quadro anterior, a
/// máscara anterior e as máscaras de cada quadro.
///
/// A ROI "mudou" quando a média de `|Δ|` passa de `t.diffThreshold` (cor,
/// imagem, fundo) **ou** quando a fração de pixels cuja tinta trocou passa de
/// `t.inkChangeFraction` (uma linha de texto nova, pequena demais para mexer
/// na média; o ruído do codec que não cruza [inkLuminance] não conta).
/// `changedOutsideBars` usa só a média, na tela inteira fora das barras. O
/// primeiro quadro conta como mudado. Sem [touch], `touchIn` fica vazio.
///
/// [inkLuminance] é obrigatório: vem do `calibration.json` por leitor e livro
/// (Task 18), nunca de um padrão.
Future<List<FrameSummary>> summarizeFrames(
  Stream<GrayFrame> frames,
  AnalysisGeometry g,
  Thresholds t, {
  required int inkLuminance,
  TouchSignature? touch,
}) async {
  final out = <FrameSummary>[];
  final outsideBand = [...g.bars, ?g.band];
  GrayFrame? prev;
  InkMask? prevInk;
  await for (final f in frames) {
    final ink = inkMask(
      f,
      g.roi,
      luminanceThreshold: inkLuminance,
      exclude: g.bars,
    );
    final before = prev;
    final beforeInk = prevInk;
    bool roiChanged(List<Rect> exclude) =>
        before == null ||
        beforeInk == null ||
        meanAbsDiff(before, f, g.roi, exclude: exclude) > t.diffThreshold ||
        inkDiffFraction(beforeInk, ink, exclude: exclude) > t.inkChangeFraction;
    final changed = roiChanged(g.bars);
    out.add(
      FrameSummary(
        tMs: f.tMs,
        changed: changed,
        changedOutsideBars:
            before == null ||
            meanAbsDiff(
                  before,
                  f,
                  Rect(0, 0, f.width, f.height),
                  exclude: g.bars,
                ) >
                t.diffThreshold,
        changedOutsideBand: g.band == null ? changed : roiChanged(outsideBand),
        ink: ink,
        touchIn: touch == null
            ? const {}
            : {
                for (final e in g.touchBoxes.entries)
                  if (touchPresent(f, e.value, touch)) e.key,
              },
      ),
    );
    prev = f;
    prevInk = ink;
  }
  return out;
}
