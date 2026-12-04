-- Finding 7: device-level replay (and time-weighted counting, finding 8)
-- Output: results/phase4_robustness/A2_device_level_replay.csv
--
-- Three ways of counting free whole GPUs per server-hour:
--   pooled      : free GPU fractions combine within a server (the main replay)
--   dev strict  : whole-GPU pods hold CEIL(new request) devices; fractional pods share devices
--   dev share   : as strict, but a whole-GPU pod cut below 1 GPU moves to a shared device
-- Two ways of counting time:
--   full          : every pod-hour row counted in full (main)
--   time_weighted : GPU pods weighted by used_gpu_hours / gpu_request (share of the hour held)

ALTER WAREHOUSE ASI_WH SET WAREHOUSE_SIZE = 'SMALL';
SET k = 12;

CREATE OR REPLACE TABLE ASI_TRACE.ANALYSIS.DEV_SERVER AS
WITH ph AS (
  SELECT p.server_id, p.day, p.hour,
         IFF(p.gpu_request > 0, LEAST(1, COALESCE(p.used_gpu_hours / p.gpu_request, 1)), 1) AS occ,
         p.cpu_request_cores                      AS c0,
         COALESCE(r.cpu_new, p.cpu_request_cores) AS c1,
         p.gpu_request                            AS g0,
         COALESCE(r.gpu_new, p.gpu_request)       AS g1
  FROM ASI_TRACE.RAW.POD_HOURLY p
  LEFT JOIN ASI_TRACE.ANALYSIS.POD_RULE r ON p.pod_id = r.pod_id
  WHERE p.day BETWEEN 171 AND 184
),
ph2 AS (
  SELECT *,
         IFF(g0 >= 1, CEIL(ROUND(g0, 6)), 0)                    AS wh0,    -- whole devices, original
         IFF(g0 >= 1, GREATEST(CEIL(ROUND(g1, 6)), 1), 0)       AS wh1s,   -- strict: whole pods stay whole
         IFF(g0 <  1, g0, 0)                                    AS fr0,
         IFF(g0 <  1, g1, 0)                                    AS fr1s,
         IFF(g0 >= 1 AND g1 >= 1, CEIL(ROUND(g1, 6)), 0)        AS wh1h,   -- share: cut below 1 GPU -> shared device
         IFF(g0 <  1 OR  g1 <  1, g1, 0)                        AS fr1h
  FROM ph
),
agg AS (
  SELECT ph2.server_id, ph2.day, ph2.hour, c.counting,
         SUM(w * c0) AS cpu0, SUM(w * c1) AS cpu1,
         SUM(w * g0) AS gp0,  SUM(w * g1) AS gp1,
         SUM(w * wh0) AS wh0, SUM(w * wh1s) AS wh1s, SUM(w * wh1h) AS wh1h,
         SUM(w * fr0) AS fr0, SUM(w * fr1s) AS fr1s, SUM(w * fr1h) AS fr1h
  FROM ph2
  CROSS JOIN (SELECT column1 AS counting FROM VALUES ('full'), ('time_weighted')) c,
  LATERAL (SELECT IFF(c.counting = 'full', 1, ph2.occ) AS w) x
  GROUP BY 1, 2, 3, 4
)
SELECT c.counting, s.server_id, s.day, s.hour,
       s.CPU_CAPACITY_CORES AS cpu_cap, s.GPU_COUNT AS gpu_cap,
       GREATEST(s.CPU_CAPACITY_CORES - COALESCE(a.cpu0, 0), 0) AS free_cpu0,
       GREATEST(s.CPU_CAPACITY_CORES - COALESCE(a.cpu1, 0), 0) AS free_cpu1,
       GREATEST(s.GPU_COUNT - COALESCE(a.gp0, 0), 0) AS fg0_pool,
       GREATEST(s.GPU_COUNT - COALESCE(a.gp1, 0), 0) AS fg1_pool,
       GREATEST(s.GPU_COUNT - COALESCE(a.wh0, 0)  - CEIL(ROUND(COALESCE(a.fr0, 0), 6)), 0)  AS fg0_dev,
       GREATEST(s.GPU_COUNT - COALESCE(a.wh1s, 0) - CEIL(ROUND(COALESCE(a.fr1s, 0), 6)), 0) AS fg1_strict,
       GREATEST(s.GPU_COUNT - COALESCE(a.wh1h, 0) - CEIL(ROUND(COALESCE(a.fr1h, 0), 6)), 0) AS fg1_share
FROM ASI_TRACE.RAW.SERVER_HOURLY s
CROSS JOIN (SELECT column1 AS counting FROM VALUES ('full'), ('time_weighted')) c
LEFT JOIN agg a
  ON a.server_id = s.server_id AND a.day = s.day AND a.hour = s.hour AND a.counting = c.counting
WHERE s.day BETWEEN 171 AND 184 AND s.GPU_COUNT > 0;

ALTER WAREHOUSE ASI_WH SET WAREHOUSE_SIZE = 'XSMALL';

-- A2: S1 / S3 / S4 per counting x variant.
-- S1 vs S0, S3 vs S2, S4 vs free GPUs before right-sizing (matching pre-right-sizing state).
-- Check: the 'full / 1 pooled' row reproduces the main replay (10.3% / 37.9% / 67.4%).
WITH v AS (
  SELECT counting, '1 pooled (report)'   AS variant, gpu_cap, free_cpu0, free_cpu1, fg0_pool AS fg0, fg1_pool   AS fg1 FROM ASI_TRACE.ANALYSIS.DEV_SERVER
  UNION ALL
  SELECT counting, '2 device, strict'    AS variant, gpu_cap, free_cpu0, free_cpu1, fg0_dev  AS fg0, fg1_strict AS fg1 FROM ASI_TRACE.ANALYSIS.DEV_SERVER
  UNION ALL
  SELECT counting, '3 device, can share' AS variant, gpu_cap, free_cpu0, free_cpu1, fg0_dev  AS fg0, fg1_share  AS fg1 FROM ASI_TRACE.ANALYSIS.DEV_SERVER
),
u AS (
  SELECT counting, variant, gpu_cap, fg1 - fg0 AS freed,
         LEAST(FLOOR(fg0), FLOOR(free_cpu0 / $k)) AS u0,
         LEAST(FLOOR(fg1), FLOOR(free_cpu0 / $k)) AS u1,
         LEAST(FLOOR(fg0), FLOOR(free_cpu1 / $k)) AS u2,
         LEAST(FLOOR(fg1), FLOOR(free_cpu1 / $k)) AS u3,
         FLOOR(fg0) AS u4_before, FLOOR(fg1) AS u4
  FROM v
)
SELECT counting, variant,
       SUM(freed)                AS freed_gpu_hours,
       SUM(GREATEST(u1 - u0, 0)) AS s1_usable_gpu_hours,
       SUM(GREATEST(u3 - u2, 0)) AS s3_usable_gpu_hours,
       SUM(GREATEST(u1 - u0, 0))        / NULLIF(SUM(freed), 0) AS s1,
       SUM(GREATEST(u3 - u2, 0))        / NULLIF(SUM(freed), 0) AS s3,
       SUM(GREATEST(u4 - u4_before, 0)) / NULLIF(SUM(freed), 0) AS s4,
       (s3 - s1) / NULLIF(s4 - s1, 0) AS gap_closed,
       s3 / NULLIF(s1, 0)             AS s3_over_s1
FROM u
GROUP BY 1, 2 ORDER BY 1, 2;
