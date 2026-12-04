-- Finding 6 (scheduling): would arriving pods have found room after right-sizing?
-- Outputs: results/phase4_robustness/D_fit_anywhere_previous_hour.csv, D2_fit_eventual_server.csv
-- Uses DEV_SERVER from 01_device_level_replay.sql (full counting, pooled GPUs).

-- D. Was there any server in the cluster with room in the hour before arrival?
CREATE OR REPLACE TABLE ASI_TRACE.ANALYSIS.FIT_ENV AS
WITH need AS (
  SELECT DISTINCT CEIL(gpu) AS g FROM ASI_TRACE.ANALYSIS.ARRIVALS WHERE gpu > 0
)
SELECT d.day * 24 + d.hour AS t, n.g,
       MAX(IFF(FLOOR(d.fg0_pool) >= n.g, d.free_cpu0, NULL)) AS max_free_cpu_s0,
       MAX(IFF(FLOOR(d.fg1_pool) >= n.g, d.free_cpu1, NULL)) AS max_free_cpu_s3,
       COUNT_IF(FLOOR(d.fg0_pool) >= n.g) AS servers_with_gpus_s0,
       COUNT_IF(FLOOR(d.fg1_pool) >= n.g) AS servers_with_gpus_s3
FROM ASI_TRACE.ANALYSIS.DEV_SERVER d
CROSS JOIN need n
WHERE d.counting = 'full'
GROUP BY 1, 2;

SELECT CASE WHEN a.schedule_delay_sec <= 10   THEN '1: <=10 s'
            WHEN a.schedule_delay_sec <= 300  THEN '2: 10 s-5 min'
            WHEN a.schedule_delay_sec <= 1800 THEN '3: 5-30 min'
            WHEN a.schedule_delay_sec <= 7200 THEN '4: 30 min-2 h'
            ELSE '5: >2 h' END                                     AS wait_bucket,
       IFF(a.job_type_public = 'online_inference', 'serving', 'other') AS pods,
       COUNT(*)                                                    AS arrivals,
       AVG(IFF(e.max_free_cpu_s0 >= a.cpu, 1, 0))                  AS share_fit_s0,
       AVG(IFF(e.max_free_cpu_s3 >= a.cpu, 1, 0))                  AS share_fit_s3,
       AVG(IFF(e.servers_with_gpus_s0 > 0, 1, 0))                  AS share_gpu_free_s0,
       AVG(IFF(e.servers_with_gpus_s3 > 0, 1, 0))                  AS share_gpu_free_s3
FROM ASI_TRACE.ANALYSIS.ARRIVALS a
JOIN ASI_TRACE.ANALYSIS.FIT_ENV e
  ON e.t = a.day * 24 + a.hour - 1 AND e.g = CEIL(a.gpu)
WHERE a.day * 24 + a.hour - 1 >= 171 * 24
GROUP BY 1, 2 ORDER BY 2, 1;
-- Result: 100% everywhere -> waits are not caused by the cluster running out of capacity.

-- D2. The server each pod eventually landed on, in the hour before it arrived
SELECT CASE WHEN a.schedule_delay_sec <= 10   THEN '1: <=10 s'
            WHEN a.schedule_delay_sec <= 300  THEN '2: 10 s-5 min'
            WHEN a.schedule_delay_sec <= 1800 THEN '3: 5-30 min'
            ELSE '4: >30 min' END                                   AS wait_bucket,
       IFF(a.job_type_public = 'online_inference', 'serving', 'other') AS pods,
       COUNT(*)                                                    AS arrivals,
       AVG(IFF(FLOOR(d.fg0_pool) >= CEIL(a.gpu), 1, 0))            AS gpu_free_s0,
       AVG(IFF(FLOOR(d.fg0_pool) >= CEIL(a.gpu) AND d.free_cpu0 >= a.cpu, 1, 0)) AS fit_s0,
       AVG(IFF(FLOOR(d.fg1_pool) >= CEIL(a.gpu) AND d.free_cpu1 >= a.cpu, 1, 0)) AS fit_s3,
       AVG(IFF(FLOOR(d.fg0_pool) >= CEIL(a.gpu) AND d.free_cpu0 < a.cpu, 1, 0))  AS cpu_blocked_s0
FROM ASI_TRACE.ANALYSIS.ARRIVALS a
JOIN ASI_TRACE.ANALYSIS.DEV_SERVER d
  ON d.counting = 'full' AND d.server_id = a.server_id
 AND d.day * 24 + d.hour = a.day * 24 + a.hour - 1
GROUP BY 1, 2 ORDER BY 2, 1;
