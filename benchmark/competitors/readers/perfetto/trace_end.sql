-- Fim dos dados do trace (Task 18): o maior instante gravado, de contador
-- ou de fatia terminada. O fim da abertura da B exige 1 s parado antes dele
-- (`openEndNs`, `sem-fim-quieto`); o evento `stop` do driver não serve,
-- porque o que não passou por um flush antes do SIGTERM se perde.
SELECT max(t) AS end_ts
FROM (
  SELECT max(ts) AS t FROM counter
  UNION ALL
  SELECT max(ts + dur) AS t FROM slice WHERE dur >= 0
);
