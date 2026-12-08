-- CPU dos processos do app numa janela (spec §10.7).
-- Parâmetros: $pkg; $pids (pids extras ligados ao app, como o renderer da
-- WebView `sandboxed_process*` achado pelo `dumpsys activity processes`;
-- vazio → -1); $startNs e $endNs (janela no relógio do trace: a sequência
-- de gestos, um gesto ou a abertura até o `openEndNs`).
--
-- Pid reaproveitado (Task 17): um pid extra só vale para a encarnação do
-- processo viva no fim da janela (`start_ts`/`end_ts` do `process`, quando o
-- trace os tem), a mesma que o driver leu no aparelho; os do pacote são
-- reconhecidos pelo nome, que um pid reaproveitado por outro app não tem.
--
-- Saída `kind, key, value`:
--   cpu_ms  | pid | ms das fatias de `sched` das threads do processo,
--                   cortadas na janela;
--   freq_ms | kHz | ms dessas fatias com o núcleo naquela frequência
--                   (contador `cpufreq` do ftrace `power/cpu_frequency`; o
--                   trecho antes da primeira mudança de cada núcleo fica de
--                   fora).
WITH app AS (
  SELECT upid, pid
  FROM process
  WHERE name = $pkg
    OR substr(name, 1, length($pkg) + 1) = $pkg || ':'
    OR (
      pid IN ($pids)
      AND (start_ts IS NULL OR start_ts <= $endNs)
      AND (end_ts IS NULL OR end_ts >= $endNs)
    )
),
s AS (
  SELECT
    a.pid,
    sc.cpu,
    max(sc.ts, $startNs) AS ts,
    min(sc.ts + sc.dur, $endNs) AS te
  FROM sched sc
  JOIN thread t USING (utid)
  JOIN app a USING (upid)
  WHERE sc.utid != 0
    AND sc.dur > 0
    AND sc.ts < $endNs
    AND sc.ts + sc.dur > $startNs
),
f AS (
  SELECT
    t.cpu,
    c.ts,
    lead(c.ts, 1, 9223372036854775807)
      OVER (PARTITION BY t.cpu ORDER BY c.ts) AS te,
    cast(c.value AS INT) AS khz
  FROM counter c
  JOIN cpu_counter_track t ON c.track_id = t.id
  WHERE t.name = 'cpufreq'
)
SELECT 'cpu_ms' AS kind, pid AS key, sum(te - ts) / 1e6 AS value
FROM s
GROUP BY pid
UNION ALL
SELECT
  'freq_ms' AS kind,
  f.khz AS key,
  sum(min(s.te, f.te) - max(s.ts, f.ts)) / 1e6 AS value
FROM s
JOIN f ON s.cpu = f.cpu AND f.ts < s.te AND f.te > s.ts
GROUP BY f.khz
ORDER BY kind, key;
