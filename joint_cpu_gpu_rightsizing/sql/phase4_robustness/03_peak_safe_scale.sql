-- Finding 6 (in-hour peaks): CPU scale that keeps violations <= 1% at 25% peaks
-- Output: results/phase4_robustness/L2_peak_safe_scale.csv
-- The scale is fitted on test days 171-177 and checked on 178-184.
-- (Fitting it on training days was in-sample: the rule fits those hours by design, giving a scale of 1.)

WITH x AS (
  SELECT r.model_type_public,
         CASE WHEN r.cpu_rule_source ILIKE 'guard%'    THEN 'guardrail'
              WHEN r.cpu_rule_source ILIKE 'fallback%' THEN 'fallback'
              ELSE 'history' END AS src,
         h.day, h.cpu_used, h.cpu_req, r.cpu_new
  FROM ASI_TRACE.ANALYSIS.SERVING_PH h
  JOIN ASI_TRACE.ANALYSIS.POD_RULE r ON h.pod_id = r.pod_id
  WHERE h.day > 170
),
m AS (
  SELECT model_type_public, src,
         IFF(src = 'guardrail', 1,
             GREATEST(1, 1.25 * APPROX_PERCENTILE(cpu_used / NULLIF(cpu_new, 0), 0.99))) AS scale
  FROM x WHERE day BETWEEN 171 AND 177
  GROUP BY 1, 2
)
SELECT x.model_type_public, x.src, MAX(m.scale) AS scale,
       COUNT(*) AS hours_178_184,
       1 - SUM(x.cpu_new) / SUM(x.cpu_req)                               AS cpu_saved_now,
       1 - SUM(LEAST(x.cpu_req, x.cpu_new * m.scale)) / SUM(x.cpu_req)   AS cpu_saved_scaled,
       AVG(IFF(1.25 * x.cpu_used > x.cpu_req, 1, 0))                     AS viol125_original,
       AVG(IFF(1.25 * x.cpu_used > x.cpu_new, 1, 0))                     AS viol125_now,
       AVG(IFF(1.25 * x.cpu_used > LEAST(x.cpu_req, x.cpu_new * m.scale), 1, 0)) AS viol125_scaled
FROM x JOIN m ON x.model_type_public = m.model_type_public AND x.src = m.src
WHERE x.day BETWEEN 178 AND 184
GROUP BY GROUPING SETS ((x.model_type_public, x.src), ())
ORDER BY 1 NULLS LAST, 2;
