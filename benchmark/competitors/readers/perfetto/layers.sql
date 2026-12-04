-- Apresentações por camada pelo FrameTimeline (spec §10.4, I6).
-- Parâmetro: $pkg (nome do pacote, entra como literal escapado).
--
-- A fatia de `actual_frame_timeline_slice` começa no início do trabalho do
-- quadro; a apresentação é `ts + dur`. Quadro descartado ('Dropped Frame')
-- não chegou à tela, e fatia sem fim (`dur` < 0) não foi apresentada.
-- Seleção por nome da camada (inclui a SurfaceView do Flutter, a janela da
-- activity e platform views), não por pid: parte do desenho da WebView pode
-- vir de outro processo. `instr` em vez de LIKE: o `_` do pacote não vira
-- curinga.
SELECT
  a.ts + a.dur AS present_ts,
  a.layer_name,
  a.present_type,
  a.jank_type
FROM actual_frame_timeline_slice a
WHERE a.layer_name IS NOT NULL
  AND instr(a.layer_name, $pkg) > 0
  AND coalesce(a.present_type, '') != 'Dropped Frame'
  AND a.dur >= 0
ORDER BY present_ts, a.layer_name;
