import 'dart:ui';

/// Tempos do quadro [number], montado em [at] µs e rasterizado 8 ms depois.
FrameTiming frameTiming(int number, {required int at}) => FrameTiming(
  vsyncStart: at,
  buildStart: at,
  buildFinish: at,
  rasterStart: at,
  rasterFinish: at + 8000,
  rasterFinishWallTime: at + 8000,
  frameNumber: number,
);
