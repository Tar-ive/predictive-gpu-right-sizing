-- Finding 9: new pods inherit CPU history from their WORKLOAD_ID
-- Outputs: results/phase4_robustness/B1, B4, B5, B6, B7

SET train_last = 170; SET headroom = 0.20; SET min_wl_hours = 24;

-- B1. Workload of each serving pod
ALTER WAREHOUSE ASI_WH SET WAREHOUSE_SIZE = 'SMALL';

CREATE OR REPLACE TABLE ASI_TRACE.ANALYSIS.POD_WL AS
SELECT pod_id, MIN(workload_id) AS workload_id, COUNT(DISTINCT workload_id) AS n_wl
FROM ASI_TRACE.RAW.POD_HOURLY
WHERE job_type_public = 'online_inference' AND gpu_request > 0
GROUP BY 1;

ALTER WAREHOUSE ASI_WH SET WAREHOUSE_SIZE = 'XSMALL';

SELECT COUNT(*)                            AS pods,
       AVG(IFF(workload_id IS NULL, 1, 0)) AS share_no_workload,
       AVG(IFF(n_wl > 1, 1, 0))            AS share_multi_workload,
       COUNT(DISTINCT workload_id)         AS workloads
FROM ASI_TRACE.ANALYSIS.POD_WL;

-- B2. Workload CPU profile from training days only
CREATE OR REPLACE TABLE ASI_TRACE.ANALYSIS.WL_TRAIN AS
SELECT w.workload_id,
       COUNT(*)                            AS wl_hours,
       COUNT(DISTINCT h.pod_id)            AS wl_pods,
       APPROX_PERCENTILE(h.cpu_util, 0.99) AS cpu_util_p99,
       APPROX_PERCENTILE(h.cpu_util, 0.95) AS cpu_util_p95
FROM ASI_TRACE.ANALYSIS.SERVING_PH h
JOIN ASI_TRACE.ANALYSIS.POD_WL w ON h.pod_id = w.pod_id
WHERE h.day <= $train_last AND w.workload_id IS NOT NULL
GROUP BY 1;

-- B3. New CPU request: fallback pods inherit their workload's history
CREATE OR REPLACE TABLE ASI_TRACE.ANALYSIS.POD_RULE_WL AS
SELECT r.pod_id, r.model_type_public, r.cpu_rule_source,
       r.cpu_req, r.gpu_new, r.cpu_new, t.wl_hours, t.wl_pods,
       COALESCE(r.cpu_rule_source ILIKE 'fallback%' AND t.wl_hours >= $min_wl_hours, FALSE) AS wl_covered,
       CASE
         WHEN NOT wl_covered          THEN r.cpu_new                    -- unchanged
         WHEN t.cpu_util_p95 >= 0.80  THEN r.cpu_req                    -- guardrail
         ELSE LEAST(r.cpu_req,
                GREATEST(CEIL(r.cpu_req * t.cpu_util_p99 * (1 + $headroom) * 2) / 2,
                         0.5, 1 * r.gpu_new))                           -- floors
       END AS cpu_new_wl
FROM ASI_TRACE.ANALYSIS.POD_RULE r
LEFT JOIN ASI_TRACE.ANALYSIS.POD_WL   w ON r.pod_id = w.pod_id
LEFT JOIN ASI_TRACE.ANALYSIS.WL_TRAIN t ON w.workload_id = t.workload_id;

-- B4. Fallback pods on test days: current p90 fallback vs workload history
SELECT r.model_type_public, r.wl_covered,
       COUNT(*)                                  AS test_pod_hours,
       AVG(IFF(h.cpu_used > h.cpu_req,    1, 0)) AS cpu_viol_original,
       AVG(IFF(h.cpu_used > r.cpu_new,    1, 0)) AS cpu_viol_current,
       AVG(IFF(h.cpu_used > r.cpu_new_wl, 1, 0)) AS cpu_viol_wl,
       AVG(IFF(1.25 * h.cpu_used > r.cpu_new,    1, 0)) AS viol125_current,
       AVG(IFF(1.25 * h.cpu_used > r.cpu_new_wl, 1, 0)) AS viol125_wl,
       1 - SUM(r.cpu_new)    / SUM(h.cpu_req) AS cpu_saved_current,
       1 - SUM(r.cpu_new_wl) / SUM(h.cpu_req) AS cpu_saved_wl
FROM ASI_TRACE.ANALYSIS.SERVING_PH h
JOIN ASI_TRACE.ANALYSIS.POD_RULE_WL r ON h.pod_id = r.pod_id
WHERE h.day > $train_last AND r.cpu_rule_source ILIKE 'fallback%'
GROUP BY ROLLUP (r.model_type_public, r.wl_covered)
ORDER BY 1 NULLS LAST, 2 NULLS LAST;

-- B5. All serving test pod-hours (current should match 62.8% saved, 0.65% CPU violations)
SELECT 1 - SUM(r.cpu_new)    / SUM(h.cpu_req)      AS cpu_saved_current,
       1 - SUM(r.cpu_new_wl) / SUM(h.cpu_req)      AS cpu_saved_wl,
       AVG(IFF(h.cpu_used > r.cpu_new,    1, 0))   AS cpu_viol_current,
       AVG(IFF(h.cpu_used > r.cpu_new_wl, 1, 0))   AS cpu_viol_wl,
       AVG(IFF(1.25 * h.cpu_used > r.cpu_new,    1, 0)) AS viol125_current,
       AVG(IFF(1.25 * h.cpu_used > r.cpu_new_wl, 1, 0)) AS viol125_wl
FROM ASI_TRACE.ANALYSIS.SERVING_PH h
JOIN ASI_TRACE.ANALYSIS.POD_RULE_WL r ON h.pod_id = r.pod_id
WHERE h.day > $train_last;

-- B6. Rule-source labels and how many pods are covered
SELECT cpu_rule_source, COUNT(*) AS pods, COUNT_IF(wl_covered) AS wl_covered_pods
FROM ASI_TRACE.ANALYSIS.POD_RULE_WL
GROUP BY 1 ORDER BY 2 DESC;

-- B7. Inheritance for all model types except GenAI (the version reported)
SELECT 1 - SUM(IFF(r.model_type_public = 'genai', r.cpu_new, r.cpu_new_wl)) / SUM(h.cpu_req) AS cpu_saved,
       AVG(IFF(h.cpu_used        > IFF(r.model_type_public = 'genai', r.cpu_new, r.cpu_new_wl), 1, 0)) AS cpu_viol,
       AVG(IFF(1.25 * h.cpu_used > IFF(r.model_type_public = 'genai', r.cpu_new, r.cpu_new_wl), 1, 0)) AS viol125
FROM ASI_TRACE.ANALYSIS.SERVING_PH h
JOIN ASI_TRACE.ANALYSIS.POD_RULE_WL r ON h.pod_id = r.pod_id
WHERE h.day > 170;
