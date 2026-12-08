// Instante exato de cada toque injetado pelo `input` (sonda do toque,
// 2026-12-07): o `date` antes do `input` erra a injeção em 62–82 ms; o
// InputDispatcher marca cada evento no trace (`input_inject.sql`), em
// BOOTTIME, com precisão de µs e igual para todos os leitores.
//
// Qual evento abre a medida (decisão, igual para todos os leitores):
// - viradas e rolagens (`input swipe` de 150/200 ms): o **DOWN** — o gesto
//   começa no dedo, tanto para quem segue o dedo quanto para quem só age na
//   soltura (o spec §10.3 mede a resposta a partir do ACTION_DOWN); o UP
//   abre o assentamento.
// - "Abrir" da abertura quente (pressão parada de 80 ms num botão do
//   Flutter, que age na soltura): o **UP** — é o evento que dispara a
//   ação; o `input` só injeta o UP depois que o app tratou o DOWN.

import 'trace_processor.dart';

/// Um evento injetado: `motion` (`interceptMotionBeforeQueueing`) ou
/// `queue` (subida do contador `iq`).
typedef Injection = ({int tsNs, String kind});

/// Motivo de execução inválida quando o trace não tem nenhum evento injetado.
const String noInputReason = 'sem-toque-no-trace';

/// Linhas do `input_inject.sql`, em ordem.
List<Injection> parseInjections(String csv) {
  requireHeader(csv, const ['ts', 'kind']);
  return [
    for (final r in parseQueryCsv(csv))
      (tsNs: requireInt(r, 'ts'), kind: requireColumn(r, 'kind')),
  ]..sort((a, b) => a.tsNs.compareTo(b.tsNs));
}

/// DOWN e UP de um toque (BOOTTIME, ns).
typedef Touch = ({int downNs, int upNs});

/// O toque da ação gravada em [startBootNs] (o `date` antes do `input`,
/// já em BOOTTIME): os eventos de movimento em `[startBootNs, endBootNs)`
/// (o fim é a ação seguinte); o primeiro é o DOWN e o último o UP. Nenhum →
/// `null`.
Touch? touchIn(
  List<Injection> injections, {
  required int startBootNs,
  required int endBootNs,
}) {
  final m = [
    for (final i in injections)
      if (i.kind == 'motion' && i.tsNs >= startBootNs && i.tsNs < endBootNs)
        i.tsNs,
  ];
  if (m.isEmpty) return null;
  return (downNs: m.first, upNs: m.last);
}
