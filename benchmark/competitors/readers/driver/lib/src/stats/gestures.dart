// ignore_for_file: implementation_imports

// Agregado por execução das medidas por gesto do vídeo (Tasks 10 e 11) e
// contagem do que sai das estatísticas (Task 14).
//
// Regras:
// - `responseLost`: o gesto sai de todas as medidas.
// - `responseContaminated`: a resposta sai das estatísticas de resposta; o
//   assentamento sai também quando a contaminação veio do gesto anterior
//   perdido (a resposta atrasada dele cairia neste gesto). Com animação ainda
//   em curso, o assentamento fica (ele mede o fim da mudança, não o começo).
// - Mínimo de valores limpos por execução: se os gestos fora de uma medida
//   passam de `maxLostGestureFraction`, a execução é inválida para essa
//   medida (o motivo vai para o `ExclusionLedger`).
// - Assentamento censurado (`settleCensored`, a animação não parou dentro da
//   janela) nunca é descartado: o valor é um limite inferior. A mediana é
//   calculada com os valores observados e é exata se trocar cada censurado
//   por +∞ não a muda; senão é declarada limite inferior ("≥ x"). Simples e
//   sem suposição de distribuição: os valores verdadeiros só podem ser
//   maiores, então a mediana observada é sempre um limite inferior válido, e
//   o teste com +∞ diz quando ela é exata. A fração censurada vai junto.

import 'package:galley_benchmark/src/modes/stats.dart';

import '../analysis/gestures_video.dart';
import '../config/campaign_config.dart';

/// Mediana de valores possivelmente censurados à direita.
final class LowerBoundedMedian {
  const LowerBoundedMedian({
    required this.value,
    required this.lowerBound,
    required this.censoredFraction,
  });

  /// Mediana dos valores observados.
  final double value;

  /// A censura alcança a mediana: o verdadeiro é `≥ value`.
  final bool lowerBound;
  final double censoredFraction;

  Map<String, Object?> toJson() => {
    'value': value,
    'lowerBound': lowerBound,
    'censoredFraction': censoredFraction,
  };
}

/// Mediana de [xs] com censura à direita (`censored` = o verdadeiro é
/// `≥ value`). API pública para o relatório (Task 15): use por gesto (os
/// `settleMs` de uma execução com `settleCensored`) ou por célula (as
/// medianas das execuções com `lowerBound` delas como `censored`) e mostre
/// `≥ value` quando [LowerBoundedMedian.lowerBound], com
/// [LowerBoundedMedian.censoredFraction] ao lado. `value` é a mediana
/// observada (sempre um limite inferior válido); é exata quando trocar cada
/// censurado por +∞ não a muda. Lista vazia → `ArgumentError`.
LowerBoundedMedian censoredMedian(List<({double value, bool censored})> xs) {
  if (xs.isEmpty) throw ArgumentError.value(xs, 'xs', 'lista vazia');
  final observed = median([for (final x in xs) x.value]);
  final worst = median([
    for (final x in xs) x.censored ? double.infinity : x.value,
  ]);
  final censored = xs.where((x) => x.censored).length;
  return LowerBoundedMedian(
    value: observed,
    lowerBound: worst != observed,
    censoredFraction: censored / xs.length,
  );
}

/// Por que um gesto saiu de alguma medida (cada gesto conta num motivo só,
/// nesta ordem de prioridade).
enum GestureExclusion {
  /// Sem resposta na janela: fora de todas as medidas.
  lost,

  /// Contaminado porque o gesto anterior ficou perdido: fora da resposta e
  /// do assentamento.
  contaminatedAfterLost,

  /// Contaminado com a ROI ainda mudando no `down`: fora só da resposta.
  contaminatedStillChanging,
}

/// Agregado de uma sequência de gestos medida no vídeo.
final class RunGestureSummary {
  const RunGestureSummary({
    required this.n,
    required this.exclusions,
    required this.responseUsed,
    required this.responseMedian,
    required this.responseInvalidReason,
    required this.settleUsed,
    required this.settleCensored,
    required this.settleMedian,
    required this.settleInvalidReason,
  });

  final int n;

  /// Gestos excluídos por motivo (só os motivos com algum gesto).
  final Map<GestureExclusion, int> exclusions;

  /// Respostas limpas medidas no vídeo.
  final int responseUsed;

  /// Mediana das respostas limpas; `null` com [responseInvalidReason].
  final double? responseMedian;

  /// `null` = válida; `resposta-no-perfetto` (o círculo não se separa do
  /// texto, a resposta vem do Perfetto) ou
  /// `respostas-limpas-insuficientes: <k> de <n>`.
  final String? responseInvalidReason;

  final int settleUsed;

  /// Quantos dos [settleUsed] são censurados (limite inferior).
  final int settleCensored;

  /// `null` com [settleInvalidReason].
  final LowerBoundedMedian? settleMedian;

  /// `null` = válida; senão `assentamentos-limpos-insuficientes: <k> de <n>`.
  final String? settleInvalidReason;

  Map<String, Object?> toJson() => {
    'n': n,
    'exclusions': {for (final e in exclusions.entries) e.key.name: e.value},
    'responseUsed': responseUsed,
    'responseMedian': responseMedian,
    'responseInvalidReason': responseInvalidReason,
    'settleUsed': settleUsed,
    'settleCensored': settleCensored,
    'settleMedian': settleMedian?.toJson(),
    'settleInvalidReason': settleInvalidReason,
  };
}

/// Resume os gestos [gs] (em ordem) de uma execução. Ver o cabeçalho.
RunGestureSummary summarizeGestures(List<GestureTiming> gs, Thresholds t) {
  if (gs.isEmpty) throw ArgumentError.value(gs, 'gs', 'sem gestos');
  final n = gs.length;
  final exclusions = <GestureExclusion, int>{};
  final responses = <double>[];
  final settles = <({double value, bool censored})>[];
  var responseExcluded = 0;
  var settleExcluded = 0;
  var fromPerfetto = 0;
  for (var i = 0; i < n; i++) {
    final g = gs[i];
    final GestureExclusion? why;
    if (g.responseLost) {
      why = GestureExclusion.lost;
    } else if (g.responseContaminated) {
      why = i > 0 && gs[i - 1].responseLost
          ? GestureExclusion.contaminatedAfterLost
          : GestureExclusion.contaminatedStillChanging;
    } else {
      why = null;
    }
    if (why != null) exclusions[why] = (exclusions[why] ?? 0) + 1;

    if (why == null) {
      final r = g.responseMs;
      if (r != null) {
        responses.add(r);
      } else {
        fromPerfetto++;
      }
    } else {
      responseExcluded++;
    }

    if (why == GestureExclusion.lost ||
        why == GestureExclusion.contaminatedAfterLost) {
      settleExcluded++;
    } else {
      final s = g.settleMs;
      if (s == null) {
        settleExcluded++;
      } else {
        settles.add((value: s, censored: g.settleCensored));
      }
    }
  }

  final max = t.maxLostGestureFraction;
  final String? responseInvalid;
  if (responseExcluded / n > max) {
    responseInvalid =
        'respostas-limpas-insuficientes: ${n - responseExcluded} '
        'de $n';
  } else if (responses.isEmpty || fromPerfetto > 0) {
    // Resposta medida no Perfetto (Task 11); misturar fontes na mesma
    // execução não acontece no driver, mas não é agregado aqui.
    responseInvalid = 'resposta-no-perfetto';
  } else {
    responseInvalid = null;
  }
  final settleInvalid = settleExcluded / n > max || settles.isEmpty
      ? 'assentamentos-limpos-insuficientes: ${n - settleExcluded} de $n'
      : null;

  return RunGestureSummary(
    n: n,
    exclusions: Map.unmodifiable(exclusions),
    responseUsed: responseInvalid == null ? responses.length : 0,
    responseMedian: responseInvalid == null ? median(responses) : null,
    responseInvalidReason: responseInvalid,
    settleUsed: settles.length,
    settleCensored: settles.where((s) => s.censored).length,
    settleMedian: settleInvalid == null ? censoredMedian(settles) : null,
    settleInvalidReason: settleInvalid,
  );
}

/// Contagem, por leitor e por motivo, dos gestos e das execuções que saíram
/// das estatísticas (o relatório mostra o efeito de seleção).
final class ExclusionLedger {
  final Map<String, _ReaderTally> _byReader = {};

  _ReaderTally _of(String reader) =>
      _byReader.putIfAbsent(reader, _ReaderTally.new);

  /// Uma execução válida com gestos: soma os gestos excluídos e, se a
  /// execução ficou inválida para resposta ou assentamento, conta o motivo
  /// (`response:<motivo>`, `settle:<motivo>`, sem a contagem).
  void addRun(String reader, RunGestureSummary s) {
    final r = _of(reader)
      ..runsSeen += 1
      ..gesturesSeen += s.n;
    for (final e in s.exclusions.entries) {
      r.gestures[e.key.name] = (r.gestures[e.key.name] ?? 0) + e.value;
    }
    final resp = s.responseInvalidReason;
    // A resposta medida no Perfetto não é exclusão.
    if (resp != null && resp != 'resposta-no-perfetto') {
      r.addRunReason('response:${_reasonKey(resp)}');
    }
    final settle = s.settleInvalidReason;
    if (settle != null) r.addRunReason('settle:${_reasonKey(settle)}');
  }

  /// Uma execução inválida inteira (linha `metric = run` do `runs.csv`).
  void addInvalidRun(String reader, String reason) {
    _of(reader)
      ..runsSeen += 1
      ..addRunReason('run:${_reasonKey(reason)}');
  }

  Map<String, Object?> toJson() => {
    for (final e in _byReader.entries)
      e.key: {
        'runsSeen': e.value.runsSeen,
        'gesturesSeen': e.value.gesturesSeen,
        'gestures': Map<String, int>.of(e.value.gestures),
        'runs': Map<String, int>.of(e.value.runs),
      },
  };
}

/// Motivo sem a contagem (`respostas-perdidas: 4 de 30` →
/// `respostas-perdidas`).
String _reasonKey(String reason) => reason.split(':').first.trim();

final class _ReaderTally {
  int runsSeen = 0;
  int gesturesSeen = 0;
  final Map<String, int> gestures = {};
  final Map<String, int> runs = {};

  void addRunReason(String key) => runs[key] = (runs[key] ?? 0) + 1;
}
