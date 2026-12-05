// Quadros sintéticos 54 × 120 para os testes do analisador de vídeo.
//
// Os vídeos são **esparsos**, como os do `screenrecord`: um quadro só quando a
// tela muda; entre dois quadros a tela é igual ao anterior.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:galley_bench_readers/src/analysis/video_frames.dart';
import 'package:galley_bench_readers/src/config/campaign_config.dart';

const int frameW = 54;
const int frameH = 120;

/// Barra de status (linhas 0–5) e de navegação (linhas 112–119).
const statusBar = Rect(0, 0, frameW, 6);
const navBar = Rect(0, 112, frameW, 8);

/// Área de texto: linhas 10–109, colunas 2–51 (5.000 pixels).
const roi = Rect(2, 10, 50, 100);

/// Faixa do gesto (linhas 55–66), dentro da ROI.
const band = Rect(0, 55, frameW, 12);

/// Caixas de toque: sincronia (em cima) e botão "Abrir" (embaixo).
const syncBox = Rect(17, 20, 20, 20);
const buttonBox = Rect(17, 85, 20, 20);

const geometry = AnalysisGeometry(
  roi: roi,
  bars: [statusBar, navBar],
  touchBoxes: {'sync': syncBox, 'button': buttonBox},
);

const geometryWithBand = AnalysisGeometry(
  roi: roi,
  bars: [statusBar, navBar],
  band: band,
  touchBoxes: {'sync': syncBox, 'button': buttonBox},
);

/// Círculo do `show_touches`: cinza médio (160) sobre fundo liso.
const touchSignature = TouchSignature(lumMin: 140, lumMax: 180, minPixels: 150);

/// Os limiares do `campaign.yaml`.
const thresholds = Thresholds(
  iouStable: 0.90,
  iouReference: 0.85,
  inkFraction: 0.005,
  stableHoldMs: 3000,
  settleQuietMs: 300,
  animationGapMs: 200,
  vsyncMs: 16.67,
  dropFactor: 1.5,
  minAnimationFrames: 6,
  touchBoxHalfPx: 40,
  pressMs: 80,
  stablePollMs: 1000,
  stableMinFirstPollMs: 2000,
  stableFirstPollFactor: 1.5,
  stableTimeoutMs: 60000,
  diffThreshold: 2.0,
  inkChangeFraction: 0.001,
  maxLostGestureFraction: 0.1,
  droppedMarginPp: 1.0,
);

/// Limiar de luminância da tinta destes quadros (no aparelho vem do
/// `calibration.json`, por leitor e livro).
const int inkLum = 128;

/// Tela sintética mutável (cinza, linha a linha).
final class Screen {
  Screen([int background = 255])
    : pixels = Uint8List(frameW * frameH)
        ..fillRange(0, frameW * frameH, background);

  final Uint8List pixels;

  Screen copy() => Screen._(Uint8List.fromList(pixels));
  Screen._(this.pixels);

  Screen fill(Rect r, int lum) {
    for (var y = r.top; y < r.top + r.height; y++) {
      for (var x = r.left; x < r.left + r.width; x++) {
        pixels[y * frameW + x] = lum;
      }
    }
    return this;
  }

  /// Círculo do toque: 200 pixels cinza 160 (20 × 10) no meio da caixa.
  Screen touch(Rect box) =>
      fill(Rect(box.left, box.top + (box.height - 10) ~/ 2, 20, 10), 160);

  GrayFrame at(double tMs) => GrayFrame(
    tMs: tMs,
    width: frameW,
    height: frameH,
    pixels: Uint8List.fromList(pixels),
  );
}

/// Tela inicial do launcher: fundo 230 com ícones escuros.
Screen homeScreen() => Screen(230)
  ..fill(const Rect(6, 70, 10, 10), 60)
  ..fill(const Rect(22, 70, 10, 10), 60)
  ..fill(const Rect(38, 70, 10, 10), 60);

/// Janela inicial do app: branca e sem tinta.
Screen windowScreen() => Screen();

/// Linhas de texto (2 px de altura) a partir de [firstRow], a cada 6 linhas.
Screen textScreen({required int firstRow, required int width}) {
  final s = Screen();
  for (var y = firstRow; y + 2 <= 108; y += 6) {
    s.fill(Rect(4, y, width, 2), 0);
  }
  return s;
}

/// Texto provisório: outra máscara que a do final.
Screen provisionalText() => textScreen(firstRow: 15, width: 40);

/// Texto final da página.
Screen finalText() => textScreen(firstRow: 18, width: 44);

/// Casca do leitor na abertura quente: só a barra de ferramentas.
Screen shellScreen() => Screen()..fill(const Rect(2, 10, 50, 5), 40);

/// Fluxo a partir de uma lista de quadros.
Stream<GrayFrame> streamOf(List<GrayFrame> frames) =>
    Stream.fromIterable(frames);

/// `Process` falso: `stdout` com os pedaços dados, `stderr` com um texto.
final class FakeProcess implements Process {
  FakeProcess(
    List<List<int>> chunks, {
    int exitCode = 0,
    String stderrText = '',
  }) : this.stream(
         Stream.fromIterable(chunks),
         exitCode: exitCode,
         stderrText: stderrText,
       );

  /// Com um `stdout` qualquer (para medir a pressão de volta) e um aviso de
  /// `kill`.
  FakeProcess.stream(
    this.stdout, {
    int exitCode = 0,
    String stderrText = '',
    this.onKill,
  }) : stderr = Stream.value(utf8.encode(stderrText)),
       exitCode = Future.value(exitCode);

  final void Function()? onKill;

  @override
  final Stream<List<int>> stdout;

  @override
  final Stream<List<int>> stderr;

  @override
  final Future<int> exitCode;

  @override
  int get pid => 4242;

  @override
  IOSink get stdin => IOSink(StreamController<List<int>>().sink);

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    onKill?.call();
    return true;
  }
}
