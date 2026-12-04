-- Plano B das apresentações (spec §10.4, I6): para quando a SurfaceView do
-- Flutter (que não manda FrameTimelineInfo) não aparece, ou aparece mal, no
-- FrameTimeline. Mesma saída do layers.sql sem as colunas do FrameTimeline:
-- `present_ts, layer_name`. Parâmetro: $pkg.
--
-- Fonte 1: contador `BufferTX - <camada>` do SurfaceFlinger (atrace `gfx`):
-- buffers entregues à camada e ainda não travados. Sobe quando o app entrega
-- um buffer e desce quando o SurfaceFlinger o trava (latch) para compor o
-- próximo quadro. Cada **descida** é um buffer que vai à tela na composição
-- seguinte: o intervalo entre descidas é o intervalo entre apresentações
-- (a subida mede o ritmo do app, não o da tela; buffer substituído antes do
-- latch não desce o contador por si).
-- Fonte 2 (só se a 1 não tiver nada): fatias `latchBuffer <camada> - <n>`
-- do SurfaceFlinger, uma por buffer travado.
-- Conferir na Task 18 contra o FrameTimeline num leitor que tem os dois.
WITH tx AS (
  SELECT
    c.ts,
    substr(t.name, length('BufferTX - ') + 1) AS layer_name,
    c.value,
    lag(c.value) OVER (PARTITION BY c.track_id ORDER BY c.ts) AS prev
  FROM counter c
  JOIN counter_track t ON c.track_id = t.id
  WHERE t.name GLOB 'BufferTX - *'
    AND instr(t.name, $pkg) > 0
),
latched AS (
  SELECT ts AS present_ts, layer_name
  FROM tx
  WHERE prev IS NOT NULL AND value < prev
),
latch_slices AS (
  SELECT
    s.ts AS present_ts,
    regexp_extract(s.name, '^latchBuffer (.*) - [0-9]+$') AS layer_name
  FROM slice s
  JOIN thread_track tt ON s.track_id = tt.id
  JOIN thread USING (utid)
  JOIN process p USING (upid)
  WHERE p.name GLOB '*surfaceflinger'
    AND s.name GLOB 'latchBuffer *'
    AND instr(s.name, $pkg) > 0
)
SELECT present_ts, layer_name FROM latched
UNION ALL
SELECT present_ts, layer_name FROM latch_slices
WHERE layer_name IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM latched)
ORDER BY present_ts, layer_name;
