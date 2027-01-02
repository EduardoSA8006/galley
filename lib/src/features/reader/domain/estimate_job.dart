/// Estimativa do total de páginas antes do layout completo (spec §8.6,
/// §8.14.2): as estatísticas do worker viram `setEstimates` logo ao abrir
/// (com a largura padrão de 0,5 em por caractere) e a calibração pelo
/// medidor real mede uma chave por fatia ociosa e refina a conta no fim.
library;

import 'dart:async';

import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/estimate.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/frame_driver.dart';
import 'package:meta/meta.dart';

/// Tamanho da fonte da amostra de calibração (px).
const double kCalibrationFontSize = 16;

/// O estilo que mede a chave de calibração [key] (`'família|peso|itálico'`,
/// lida pelos **dois últimos** `|`: a família pode conter `|`): a família,
/// seguida das de reserva de [fonts], em [kCalibrationFontSize] px. `null`
/// se a chave não tem essa forma (peso inteiro, itálico `true`/`false`,
/// família não vazia).
TextStyleSpec? calibrationStyleOf(String key, FontContext fonts) {
  final italicBar = key.lastIndexOf('|');
  if (italicBar <= 0) return null;
  final weightBar = key.lastIndexOf('|', italicBar - 1);
  if (weightBar <= 0) return null;
  final family = key.substring(0, weightBar);
  final weight = int.tryParse(key.substring(weightBar + 1, italicBar));
  final italic = switch (key.substring(italicBar + 1)) {
    'true' => true,
    'false' => false,
    _ => null,
  };
  if (weight == null || italic == null) return null;
  return TextStyleSpec(
    fontFamilies: [
      family,
      for (final f in fonts.fallbackFamilies)
        if (f != family) f,
    ],
    fontSize: kCalibrationFontSize,
    fontWeight: weight,
    italic: italic,
  );
}

/// O trabalho da estimativa de um livro aberto.
///
/// [start] recolhe `source.stats()` (em `background` no worker) e, com
/// todas, faz `setEstimates` com `CharWidthCalibration({})` — antes da
/// primeira página, se o capítulo-alvo demora. Depois, cada chave de fonte
/// vista nas estatísticas é medida pelo [calibrationSlice] (uma por fatia
/// ociosa, com o medidor real) e a estimativa é refeita. A estimativa usa
/// a área de conteúdo de `config()` (sem o `@page` de cada capítulo).
///
/// Depois de um `reconfigure`: [restart] com `recollectStats: true` se
/// foi um `restyle` de métricas (as estatísticas dependem do estilo), ou
/// `false` se só mudou o tamanho ou o modo.
///
/// Só `GalleyException` sai do worker; uma falha das estatísticas deixa a
/// estimativa como estava (o worker morto chega ao controller pelo
/// provedor de capítulos).
final class EstimateJob {
  /// Estimativa de [paginator] pelas estatísticas de [source]; calibra com
  /// [measurer] (o real, no isolate raiz) e as famílias de reserva de
  /// [fonts]. Com [schedule] (em geral `LayoutScheduler.addIdleWork`), o
  /// [calibrationSlice] é registrado sempre que há chave a medir. Cada
  /// `setEstimates` avisa [onEstimate] (em geral
  /// `LayoutScheduler.estimatesChanged`, que emite em `changes`).
  /// [onStatsDone] sai no fim de cada coleta que não foi superada nem falhou,
  /// antes da estimativa dela: o worker já passou por todos os arquivos.
  EstimateJob({
    required this._source,
    required this._paginator,
    required this._measurer,
    required this._config,
    required this._fonts,
    this._schedule,
    this._onEstimate,
    this._onStatsDone,
  });

  final ChapterSource _source;
  final BookPaginator _paginator;
  final TextMeasurer _measurer;
  final LayoutConfig Function() _config;
  final FontContext Function() _fonts;
  final void Function(FrameWork work)? _schedule;
  final void Function()? _onEstimate;
  final void Function()? _onStatsDone;

  /// Estatísticas por capítulo (`null` até chegarem).
  List<ChapterStats>? _stats;

  /// Medidas por chave (em por caractere).
  final Map<String, double> _measured = {};

  /// Chaves ainda não medidas, em ordem de chegada.
  final List<String> _pending = [];

  /// Chaves sem estilo medível (não voltam à fila).
  final Set<String> _skipped = {};

  CharWidthCalibration _calibration = CharWidthCalibration(const {});

  /// Conta as coletas: uma coleta superada por [restart] é descartada.
  int _generation = 0;
  Future<void> _collecting = Future.value();

  /// Há medida nova ainda não refletida em `setEstimates`.
  bool _dirty = false;
  bool _sliceScheduled = false;

  /// A calibração atual.
  CharWidthCalibration get calibration => _calibration;

  /// Chaves ainda por medir.
  List<String> get pendingKeys => List.unmodifiable(_pending);

  /// Completa quando a coleta de estatísticas em andamento termina.
  @visibleForTesting
  Future<void> get idle => _collecting;

  /// Recolhe as estatísticas e faz a primeira estimativa.
  Future<void> start() => _collect();

  /// Uma fatia ociosa: mede **uma** chave; a estimativa é refeita na fatia
  /// que esvazia a fila. Completa com `true` se ainda há chave a medir.
  FrameWork get calibrationSlice => _calibrationSlice;

  Future<bool> _calibrationSlice(int budgetMicros) async {
    if (_pending.isEmpty || _stats == null) {
      _sliceScheduled = false;
      return false;
    }
    final key = _pending.removeAt(0);
    try {
      final style = calibrationStyleOf(key, _fonts());
      final em = style == null
          ? null
          : calibrate(_measurer, [style]).emPerChar.values.firstOrNull;
      if (em == null) {
        _skipped.add(key);
      } else {
        // A calibração mede com a família pedida; a chave é a da
        // estatística (a família pode ter `|`).
        _measured[key] = em;
        _calibration = CharWidthCalibration(_measured);
        _dirty = true;
      }
    } on Object {
      // Medidor ou fontes que lançam: a chave fica sem medida (vale a
      // média) e a fila segue.
      _skipped.add(key);
    } finally {
      // Nunca preso: sem chave pendente, um `start`/`restart` agenda de
      // novo. A estimativa só se refaz quando a fila esvazia (`_apply` é
      // O(blocos): uma vez por chave custaria K varreduras do livro).
      if (_pending.isEmpty) {
        _sliceScheduled = false;
        if (_dirty) _apply();
      }
    }
    return _pending.isNotEmpty;
  }

  /// Refaz a estimativa: com [recollectStats], recolhe as estatísticas de
  /// novo (depois de um `restyle` de métricas; as chaves já medidas
  /// valem); senão, só refaz a conta com a configuração atual (tamanho ou
  /// modo novo).
  void restart({required bool recollectStats}) {
    if (recollectStats) {
      unawaited(_collect());
    } else {
      _apply();
    }
  }

  Future<void> _collect() {
    final generation = ++_generation;
    final done = _gather(generation);
    _collecting = done;
    return done;
  }

  Future<void> _gather(int generation) async {
    final count = _paginator.chapterCount;
    final stats = List<ChapterStats>.filled(
      count < 0 ? 0 : count,
      const ChapterStats([]),
    );
    try {
      await for (final (spine, s) in _source.stats()) {
        if (generation != _generation) return;
        if (spine >= 0 && spine < stats.length) stats[spine] = s;
      }
    } on GalleyException {
      // Worker fechado ou morto: a estimativa fica como estava.
      return;
    }
    if (generation != _generation) return;
    _stats = stats;
    for (final s in stats) {
      for (final (key, _, _, _) in s.blocks) {
        if (_measured.containsKey(key) ||
            _skipped.contains(key) ||
            _pending.contains(key)) {
          continue;
        }
        _pending.add(key);
      }
    }
    _onStatsDone?.call();
    _apply();
    final schedule = _schedule;
    if (_pending.isNotEmpty && schedule != null && !_sliceScheduled) {
      _sliceScheduled = true;
      schedule(_calibrationSlice);
    }
  }

  /// `setEstimates` pela calibração atual e a área de conteúdo de
  /// `config()`.
  void _apply() {
    final stats = _stats;
    if (stats == null) return;
    _dirty = false;
    final config = _config();
    final area = config.contentAreaFor(config.margins);
    _paginator.setEstimates([
      for (final s in stats)
        estimatePageCount(
          s,
          _calibration,
          contentWidth: area.width,
          contentHeight: area.height,
        ),
    ]);
    _onEstimate?.call();
  }
}
