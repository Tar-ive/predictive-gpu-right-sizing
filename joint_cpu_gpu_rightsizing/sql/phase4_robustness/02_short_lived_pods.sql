-- Finding 8: counting short-lived pods by measured time
-- Outputs: results/phase4_robustness/L3a ... L3g

-- L3a: no start/end timestamp columns exist
DESCRIBE TABLE ASI_TRACE.RAW.POD_HOURLY;

-- L3b: flag first and last hour of every pod on day 170 (days 169-171 scanned so edges are correct)
CREATE OR REPLACE TABLE ASI_TRACE.ANALYSIS.EDGE170 AS
SELECT * FROM (
  SELECT pod_id, server_id, day, hour, gpu_request, used_gpu_hours, cpu_request_cores,
         (LAG(day*24+hour)  OVER (PARTITION BY pod_id ORDER BY day, hour) IS DISTINCT FROM day*24+hour-1) AS is_first,
         (LEAD(day*24+hour) OVER (PARTITION BY pod_id ORDER BY day, hour) IS DISTINCT FROM day*24+hour+1) AS is_last
  FROM ASI_TRACE.RAW.POD_HOURLY
  WHERE day BETWEEN 169 AND 171
)
WHERE day = 170;

-- used_gpu_hours / gpu_request in edge hours = share of the hour the GPU was held
SELECT is_first, is_last, COUNT(*) AS pod_rows,
       APPROX_PERCENTILE(used_gpu_hours / NULLIF(gpu_request, 0), 0.05) AS ratio_p05,
       APPROX_PERCENTILE(used_gpu_hours / NULLIF(gpu_request, 0), 0.50) AS ratio_p50,
       AVG(IFF(used_gpu_hours < 0.99 * gpu_request, 1, 0))             AS share_partial
FROM ASI_TRACE.ANALYSIS.EDGE170
WHERE gpu_request > 0
GROUP BY 1, 2 ORDER BY 1, 2;

-- L3c: one weight for every edge hour (GPU over capacity is physically impossible)
WITH w AS (SELECT column1 AS wt FROM VALUES (1.0), (0.75), (0.5), (0.25), (0.0)),
srv AS (
  SELECT w.wt, e.server_id, e.hour,
         SUM(e.gpu_request       * IFF(e.is_first OR e.is_last, w.wt, 1)) AS gpu_sum,
         SUM(e.cpu_request_cores * IFF(e.is_first OR e.is_last, w.wt, 1)) AS cpu_sum
  FROM ASI_TRACE.ANALYSIS.EDGE170 e CROSS JOIN w
  GROUP BY 1, 2, 3
)
SELECT s.wt, COUNT(*) AS server_hours,
       AVG(IFF(s.gpu_sum > h.GPU_COUNT + 1e-6, 1, 0))  AS share_gpu_over_cap,
       AVG(IFF(s.cpu_sum > h.CPU_CAPACITY_CORES, 1, 0)) AS share_cpu_over_cap
FROM srv s
JOIN ASI_TRACE.RAW.SERVER_HOURLY h
  ON h.server_id = s.server_id AND h.day = 170 AND h.hour = s.hour
WHERE h.GPU_COUNT > 0
GROUP BY 1 ORDER BY 1 DESC;

-- L3d: each GPU pod weighted by its own measured share of the hour
SELECT COUNT(*) AS server_hours,
       AVG(IFF(s.gpu_full > h.GPU_COUNT + 1e-6, 1, 0))    AS gpu_over_cap_full,
       AVG(IFF(s.gpu_occ  > h.GPU_COUNT + 1e-6, 1, 0))    AS gpu_over_cap_weighted,
       AVG(IFF(s.cpu_occ  > h.CPU_CAPACITY_CORES, 1, 0))  AS cpu_over_cap_weighted
FROM (
  SELECT server_id, hour,
         SUM(gpu_request) AS gpu_full,
         SUM(gpu_request       * IFF(gpu_request > 0, LEAST(1, COALESCE(used_gpu_hours / gpu_request, 1)), 1)) AS gpu_occ,
         SUM(cpu_request_cores * IFF(gpu_request > 0, LEAST(1, COALESCE(used_gpu_hours / gpu_request, 1)), 1)) AS cpu_occ
  FROM ASI_TRACE.ANALYSIS.EDGE170
  GROUP BY 1, 2
) s
JOIN ASI_TRACE.RAW.SERVER_HOURLY h
  ON h.server_id = s.server_id AND h.day = 170 AND h.hour = s.hour
WHERE h.GPU_COUNT > 0;

-- L3e: which pods carry the CPU in first/last hours
SELECT (gpu_request > 0) AS gpu_pod, (is_first OR is_last) AS edge_hour,
       COUNT(*) AS pod_rows, SUM(cpu_request_cores) AS cpu_core_hours,
       RATIO_TO_REPORT(SUM(cpu_request_cores)) OVER () AS share_of_cpu
FROM ASI_TRACE.ANALYSIS.EDGE170
GROUP BY 1, 2 ORDER BY 1, 2;

-- L3f: mean measured share of the hour for GPU pods (stand-in for CPU-only pods)
SELECT is_first, is_last, COUNT(*) AS pod_rows,
       AVG(LEAST(1, used_gpu_hours / gpu_request)) AS mean_occ
FROM ASI_TRACE.ANALYSIS.EDGE170
WHERE gpu_request > 0
GROUP BY 1, 2 ORDER BY 1, 2;

-- L3g: replay with GPU pods by measured time and CPU-only pods weighted like GPU pods
ALTER WAREHOUSE ASI_WH SET WAREHOUSE_SIZE = 'SMALL';
SET k = 12;
SET w_first = 0.43; SET w_last = 0.42; SET w_single = 0.20;   -- from L3f

CREATE OR REPLACE TABLE ASI_TRACE.ANALYSIS.PROXY_SERVER AS
WITH x AS (
  SELECT pod_id, server_id, day, hour, gpu_request, used_gpu_hours, cpu_request_cores,
         (LAG(day*24 + hour)  OVER (PARTITION BY pod_id ORDER BY day, hour) IS DISTINCT FROM day*24 + hour - 1) AS is_first,
         (LEAD(day*24 + hour) OVER (PARTITION BY pod_id ORDER BY day, hour) IS DISTINCT FROM day*24 + hour + 1) AS is_last
  FROM ASI_TRACE.RAW.POD_HOURLY
  WHERE day BETWEEN 170 AND 184
),
ph AS (
  SELECT x.server_id, x.day, x.hour,
         CASE WHEN x.gpu_request > 0          THEN LEAST(1, COALESCE(x.used_gpu_hours / x.gpu_request, 1))
              WHEN x.is_first AND x.is_last   THEN $w_single
              WHEN x.is_first                 THEN $w_first
              WHEN x.is_last                  THEN $w_last
              ELSE 1 END                             AS w,
         x.cpu_request_cores                         AS c0,
         COALESCE(r.cpu_new, x.cpu_request_cores)    AS c1,
         x.gpu_request                               AS g0,
         COALESCE(r.gpu_new, x.gpu_request)          AS g1
  FROM x
  LEFT JOIN ASI_TRACE.ANALYSIS.POD_RULE r ON x.pod_id = r.pod_id
  WHERE x.day BETWEEN 171 AND 184
),
agg AS (
  SELECT server_id, day, hour,
         SUM(w * c0) AS cpu0, SUM(w * c1) AS cpu1,
         SUM(w * g0) AS gp0,  SUM(w * g1) AS gp1
  FROM ph GROUP BY 1, 2, 3
)
SELECT s.server_id, s.day, s.hour, s.GPU_COUNT AS gpu_cap,
       GREATEST(s.CPU_CAPACITY_CORES - COALESCE(a.cpu0, 0), 0) AS free_cpu0,
       GREATEST(s.CPU_CAPACITY_CORES - COALESCE(a.cpu1, 0), 0) AS free_cpu1,
       GREATEST(s.GPU_COUNT - COALESCE(a.gp0, 0), 0)           AS fg0,
       GREATEST(s.GPU_COUNT - COALESCE(a.gp1, 0), 0)           AS fg1
FROM ASI_TRACE.RAW.SERVER_HOURLY s
LEFT JOIN agg a ON a.server_id = s.server_id AND a.day = s.day AND a.hour = s.hour
WHERE s.day BETWEEN 171 AND 184 AND s.GPU_COUNT > 0;

ALTER WAREHOUSE ASI_WH SET WAREHOUSE_SIZE = 'XSMALL';

WITH u AS (
  SELECT gpu_cap, fg1 - fg0 AS freed,
         LEAST(FLOOR(fg0), FLOOR(free_cpu0 / $k)) AS u0,
         LEAST(FLOOR(fg1), FLOOR(free_cpu0 / $k)) AS u1,
         LEAST(FLOOR(fg0), FLOOR(free_cpu1 / $k)) AS u2,
         LEAST(FLOOR(fg1), FLOOR(free_cpu1 / $k)) AS u3,
         FLOOR(fg0) AS u4_before, FLOOR(fg1) AS u4
  FROM ASI_TRACE.ANALYSIS.PROXY_SERVER
)
SELECT SUM(freed)                AS freed_gpu_hours,
       SUM(GREATEST(u3 - u2, 0)) AS s3_usable_gpu_hours,
       SUM(GREATEST(u1 - u0, 0))        / NULLIF(SUM(freed), 0) AS s1,
       SUM(GREATEST(u3 - u2, 0))        / NULLIF(SUM(freed), 0) AS s3,
       SUM(GREATEST(u4 - u4_before, 0)) / NULLIF(SUM(freed), 0) AS s4,
       (s3 - s1) / NULLIF(s4 - s1, 0) AS gap_closed,
       s3 / NULLIF(s1, 0)             AS s3_over_s1
FROM u;
