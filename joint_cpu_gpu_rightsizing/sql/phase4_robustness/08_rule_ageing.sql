-- Finding 9: does the rule age, and does a weekly refresh fix it?
-- Outputs: results/phase4_robustness/E_rule_ageing_by_day.csv, E2_weekly_refresh.csv

-- E. Violations per test day for pods sized from history
SELECT h.day,
       COUNT(*)                                             AS history_pod_hours,
       AVG(IFF(h.cpu_used > h.cpu_req, 1, 0))               AS cpu_viol_original,
       AVG(IFF(h.cpu_used > r.cpu_new, 1, 0))               AS cpu_viol_rule,
       AVG(IFF(h.gpu_used IS NULL, NULL,
               IFF(h.gpu_used > r.gpu_new, 1, 0)))          AS gpu_viol_rule,
       1 - SUM(r.cpu_new) / SUM(h.cpu_req)                  AS cpu_saved,
       1 - SUM(r.gpu_new) / SUM(h.gpu_req)                  AS gpu_saved
FROM ASI_TRACE.ANALYSIS.SERVING_PH h
JOIN ASI_TRACE.ANALYSIS.POD_RULE r ON h.pod_id = r.pod_id
WHERE h.day > 170 AND r.cpu_rule_source = 'history'
GROUP BY 1 ORDER BY 1;

-- E2. Simplified weekly refresh: history pods' CPU rebuilt on days 164-177, tested on 178-184
-- (leaves out the coupling term, which only adds CPU, so part of the savings gain comes from that)
WITH ref AS (
  SELECT pod_id,
         APPROX_PERCENTILE(cpu_used, 0.99) AS cpu_p99,
         APPROX_PERCENTILE(cpu_util, 0.95) AS util_p95
  FROM ASI_TRACE.ANALYSIS.SERVING_PH
  WHERE day BETWEEN 164 AND 177
  GROUP BY 1 HAVING COUNT(*) >= 24
),
r2 AS (
  SELECT r.pod_id, r.cpu_new AS cpu_old,
         IFF(f.util_p95 >= 0.80, r.cpu_req,
             LEAST(r.cpu_req, GREATEST(CEIL(f.cpu_p99 * 1.2 * 2) / 2, 0.5, 1 * r.gpu_new))) AS cpu_ref
  FROM ASI_TRACE.ANALYSIS.POD_RULE r
  JOIN ref f ON r.pod_id = f.pod_id
  WHERE r.cpu_rule_source = 'history'
)
SELECT h.day,
       COUNT(*)                                   AS pod_hours,
       AVG(IFF(h.cpu_used > r2.cpu_old, 1, 0))    AS cpu_viol_old_rule,
       AVG(IFF(h.cpu_used > r2.cpu_ref, 1, 0))    AS cpu_viol_refreshed,
       1 - SUM(r2.cpu_old) / SUM(h.cpu_req)       AS cpu_saved_old,
       1 - SUM(r2.cpu_ref) / SUM(h.cpu_req)       AS cpu_saved_refreshed
FROM ASI_TRACE.ANALYSIS.SERVING_PH h
JOIN r2 ON h.pod_id = r2.pod_id
WHERE h.day BETWEEN 178 AND 184
GROUP BY ROLLUP (h.day)
ORDER BY h.day NULLS LAST;
