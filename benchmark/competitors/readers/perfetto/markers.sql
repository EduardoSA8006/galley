-- Marcadores dos gestos escritos pelo driver no `trace_marker`
-- (`B|<pid>|gesture-<i>` / `E|<pid>`, ou instantâneos com dur 0).
SELECT ts, dur, name
FROM slice
WHERE name GLOB 'gesture-[0-9]*'
ORDER BY ts;
