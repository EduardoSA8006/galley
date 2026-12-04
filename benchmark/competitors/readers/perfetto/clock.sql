-- Instantâneos de relógio do trace (plano B quando o `trace_marker` é
-- negado): liga o REALTIME (`clock_id` 1, o `date +%s%N` do driver) ao
-- relógio do trace (`ts`, BOOTTIME).
SELECT snapshot_id, clock_id, clock_name, clock_value, ts
FROM clock_snapshot
ORDER BY snapshot_id, clock_id;
