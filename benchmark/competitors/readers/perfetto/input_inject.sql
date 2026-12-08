-- Eventos de entrada injetados vistos pelo InputDispatcher (system_server,
-- atrace `input`), em BOOTTIME (o relógio do trace). Sonda do toque
-- (2026-12-07): `interceptMotionBeforeQueueing` marca cada evento de
-- movimento injetado (DOWN, MOVEs, UP) com precisão de µs, antes do app; o
-- contador `iq` sobe a cada evento posto na fila, também de tecla (BACK).
-- Saída `ts, kind` em ordem: `motion` (um por evento de movimento) e
-- `queue` (cada subida do `iq`).
SELECT s.ts AS ts, 'motion' AS kind
FROM slice s
WHERE s.name = 'interceptMotionBeforeQueueing'
UNION ALL
SELECT c.ts AS ts, 'queue' AS kind
FROM counter c
JOIN counter_track t ON c.track_id = t.id
WHERE t.name = 'iq' AND c.value > 0
ORDER BY ts, kind;
