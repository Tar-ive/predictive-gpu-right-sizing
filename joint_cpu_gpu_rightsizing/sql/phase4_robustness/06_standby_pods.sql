-- Finding 10: standby pods
-- Outputs: results/phase4_robustness/C1_standby_by_state.csv, C2_standby_dwell.csv

ALTER WAREHOUSE ASI_WH SET WAREHOUSE_SIZE = 'SMALL';

-- C1. What Standby vs other pods hold and use, test days
SELECT state_public, job_type_public,
       COUNT(*)                               AS pod_hours,
       COUNT(DISTINCT pod_id)                 AS pods,
       SUM(gpu_request)                       AS gpu_hours_req,
       RATIO_TO_REPORT(SUM(gpu_request)) OVER () AS share_of_all_gpu_req,
       AVG(IFF(gpu_request >= 1, 1, 0))       AS share_whole_gpu,
       SUM(cpu_request_cores)                 AS cpu_core_hours_req,
       SUM(cpu_request_cores * avg_cpu_request_util) / NULLIF(SUM(cpu_request_cores), 0) AS cpu_used_share,
       SUM(gpu_request * GREATEST_IGNORE_NULLS(
             LEAST(1, avg_gpu_sm_util / NULLIF(100 * gpu_request, 0)),
             LEAST(1, avg_gpu_mem_gib * POWER(2, 30) / NULLIF(gpu_mem_request, 0))))
         / NULLIF(SUM(gpu_request), 0)        AS gpu_used_share      -- no readings count as 0
FROM ASI_TRACE.RAW.POD_HOURLY
WHERE day BETWEEN 171 AND 184 AND gpu_request > 0
GROUP BY 1, 2 HAVING COUNT(*) > 10000
ORDER BY gpu_hours_req DESC;

-- C2. How long pods stay in Standby, and how much GPU they hold while there
WITH p AS (
  SELECT pod_id,
         MAX(job_type_public)                         AS job_type,
         MAX(gpu_request)                             AS gpu_req,
         MAX(cpu_request_cores)                       AS cpu_req,
         COUNT_IF(state_public = 'Standby')           AS standby_hours,
         COUNT(*)                                     AS total_hours
  FROM ASI_TRACE.RAW.POD_HOURLY
  WHERE day BETWEEN 171 AND 184 AND gpu_request > 0
  GROUP BY 1
  HAVING COUNT_IF(state_public = 'Standby') > 0
)
SELECT job_type,
       IFF(gpu_req >= 1, 'whole GPU', 'fractional') AS gpu_class,
       COUNT(*)                                     AS standby_pods,
       MEDIAN(standby_hours)                        AS median_standby_hours,
       AVG(standby_hours / total_hours)             AS avg_share_of_life_standby,
       AVG(IFF(standby_hours = total_hours, 1, 0))  AS share_always_standby,
       SUM(standby_hours * gpu_req)                 AS standby_gpu_hours_held,
       SUM(standby_hours * cpu_req)                 AS standby_cpu_core_hours_held
FROM p
GROUP BY 1, 2
ORDER BY standby_gpu_hours_held DESC;

ALTER WAREHOUSE ASI_WH SET WAREHOUSE_SIZE = 'XSMALL';
