# SQL

All analysis runs in Snowflake against the `ASI_TRACE` database.

## Phases 0–3 (data checks, pod profiles, the rule, the capacity replay)

Add your final Snowsight worksheets for these phases here, one file per phase:

```
sql/phase0_data_checks.sql
sql/phase1_pod_profiles.sql
sql/phase2_rule.sql
sql/phase3_replay.sql
```

The original step-by-step plan is in the project runbook. The final versions differ from it in the ways listed in the report's appendix ("Changes made during the analysis"): CPU sized from p99, a p90 group fallback split by model type × GPU class, one row per pod, fractional GPUs not shrunk, S3/S4 measured against the matching pre-right-sizing state, and so on.

## Phase 4: robustness checks (`phase4_robustness/`)

Run `00_setup.sql` first, then in order:

| File | Report finding | Tables it creates |
| --- | --- | --- |
| `01_device_level_replay.sql` | 7, 8 | `DEV_SERVER` |
| `02_short_lived_pods.sql` | 8 | `EDGE170`, `PROXY_SERVER` |
| `03_peak_safe_scale.sql` | 6 (in-hour peaks) | — |
| `04_k_by_wait_and_priority.sql` | 6 (measured k) | — |
| `05_workload_history.sql` | 9 | `POD_WL`, `WL_TRAIN`, `POD_RULE_WL` |
| `06_standby_pods.sql` | 10 | — |
| `07_arrival_checks.sql` | 6 (scheduling) | `FIT_ENV` (needs `DEV_SERVER`) |
| `08_rule_ageing.sql` | 9 | — |

They read the Phase 0–3 tables `SERVING_PH`, `POD_RULE` and `ARRIVALS`.
