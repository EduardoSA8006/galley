-- Entradas entregues ao app (F17): uma fatia `deliverInputEvent` (atrace
-- `view`/`input`, na thread de UI) por evento — DOWN, vários MOVE, UP. A
-- primeira por gesto é escolhida no driver (`firstInputPerGesture`).
-- Parâmetro: $pkg. Processos do pacote: `<pkg>` e `<pkg>:<sufixo>`.
SELECT DISTINCT s.ts
FROM slice s
JOIN thread_track tt ON s.track_id = tt.id
JOIN thread USING (utid)
JOIN process p USING (upid)
WHERE s.name GLOB 'deliverInputEvent*'
  AND (p.name = $pkg OR substr(p.name, 1, length($pkg) + 1) = $pkg || ':')
ORDER BY s.ts;
