-- Finding 6 (measured k): is there a pending state, and does CPU need rise with wait?
-- Outputs: results/phase4_robustness/L4a_state_values.csv, L4b_*.csv, L4c_wait_by_priority.csv

-- L4a: state values and rows without a server (one day)
SELECT state_public, COUNT(*) AS pod_rows,
       AVG(IFF(server_id IS NULL, 1, 0))           AS share_no_server,
       APPROX_PERCENTILE(schedule_delay_sec, 0.99) AS delay_p99
FROM ASI_TRACE.RAW.POD_HOURLY
WHERE day = 175
GROUP BY 1 ORDER BY 2 DESC;

-- ARRIVALS columns: POD_ID, DAY, HOUR, SERVER_ID, JOB_TYPE_PUBLIC, MODEL_TYPE_PUBLIC,
-- PRIORITY_CLASS, STATE_PUBLIC, SCHEDULE_DELAY_SEC, CPU, GPU, CPU_CAP, GPU_CAP
DESCRIBE TABLE ASI_TRACE.ANALYSIS.ARRIVALS;

-- L4b: k (cores per GPU, GPU-weighted) by scheduling wait
SELECT CASE WHEN schedule_delay_sec <= 10   THEN '1: <=10 s'
            WHEN schedule_delay_sec <= 300  THEN '2: 10 s-5 min'
            WHEN schedule_delay_sec <= 1800 THEN '3: 5-30 min'
            WHEN schedule_delay_sec <= 7200 THEN '4: 30 min-2 h'
            ELSE '5: >2 h' END                         AS wait_bucket,
       COUNT(*)                                       AS arrivals,
       SUM(cpu) / NULLIF(SUM(gpu), 0)                 AS k_all,
       COUNT_IF(job_type_public = 'online_inference') AS serving_arrivals,
       SUM(IFF(job_type_public = 'online_inference', cpu, 0))
         / NULLIF(SUM(IFF(job_type_public = 'online_inference', gpu, 0)), 0) AS k_serving
FROM ASI_TRACE.ANALYSIS.ARRIVALS
GROUP BY 1 ORDER BY 1;

-- L4c: wait and k by priority class
SELECT priority_class,
       COUNT(*)                                        AS arrivals,
       APPROX_PERCENTILE(schedule_delay_sec, 0.9)      AS p90_wait_sec,
       AVG(IFF(schedule_delay_sec > 300, 1, 0))        AS share_wait_over_5min,
       SUM(cpu) / NULLIF(SUM(gpu), 0)                  AS k_all
FROM ASI_TRACE.ANALYSIS.ARRIVALS
GROUP BY 1 ORDER BY arrivals DESC;
