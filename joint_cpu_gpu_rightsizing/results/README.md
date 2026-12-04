# Results

CSV outputs downloaded from Snowsight. Rates are shares (0.0099 = 0.99%).

## Phase 4 robustness checks (`phase4_robustness/`)

| File | Produced by | What it shows |
| --- | --- | --- |
| `A2_device_level_replay.csv` | `01_device_level_replay.sql` | S1/S3/S4 for pooled vs per-device GPUs, full vs time-weighted counting |
| `L3a_pod_hourly_columns.csv` | `02_short_lived_pods.sql` | Columns of `POD_HOURLY` (no start/end timestamps) |
| `L3b_edge_hour_time_share.csv` | `02_short_lived_pods.sql` | `used_gpu_hours` records the share of the hour held in first/last hours |
| `L3c_uniform_edge_weight_overcap.csv` | `02_short_lived_pods.sql` | Server-hours over capacity under one edge-hour weight |
| `L3d_measured_weight_overcap.csv` | `02_short_lived_pods.sql` | Over capacity with each GPU pod's measured share |
| `L3e_cpu_by_edge_hour_and_pod_type.csv` | `02_short_lived_pods.sql` | CPU-only pods' first/last hours hold 21% of CPU requested |
| `L3f_gpu_pod_mean_edge_share.csv` | `02_short_lived_pods.sql` | Mean share of the hour held by GPU pods in edge hours |
| `L3g_replay_cpu_only_weighted.csv` | `02_short_lived_pods.sql` | Replay with CPU-only pods weighted like GPU pods (65% of gap closed) |
| `L2_peak_safe_scale.csv` | `03_peak_safe_scale.sql` | CPU scale and savings cost for safety at 25% in-hour peaks |
| `L4a_state_values.csv` | `04_k_by_wait_and_priority.sql` | `STATE_PUBLIC` values (no pending state) |
| `L4b_arrivals_columns.csv` | `04_k_by_wait_and_priority.sql` | Columns of `ARRIVALS` |
| `L4b_k_by_wait.csv` | `04_k_by_wait_and_priority.sql` | CPU need (k) by scheduling wait |
| `L4c_wait_by_priority.csv` | `04_k_by_wait_and_priority.sql` | Wait and k by priority class |
| `B1_workload_coverage.csv` | `05_workload_history.sql` | 87% of serving pods have no `WORKLOAD_ID` |
| `B4_fallback_pods_workload_history.csv` | `05_workload_history.sql` | New pods: p90 fallback vs workload history, by model type |
| `B5_all_pods_workload_history.csv` | `05_workload_history.sql` | All serving pods, current rule vs workload history |
| `B6_rule_source_coverage.csv` | `05_workload_history.sql` | Pods per CPU rule source and how many are covered |
| `B7_workload_history_except_genai.csv` | `05_workload_history.sql` | Reported version: 63.9% CPU saved, 0.649% violations |
| `C1_standby_by_state.csv` | `06_standby_pods.sql` | What Standby pods hold and use |
| `C2_standby_dwell.csv` | `06_standby_pods.sql` | How long pods stay in Standby |
| `D_fit_anywhere_previous_hour.csv` | `07_arrival_checks.sql` | Some server always had room (waits are not capacity-driven) |
| `D2_fit_eventual_server.csv` | `07_arrival_checks.sql` | Room on each pod's eventual server, today vs joint right-sizing |
| `E_rule_ageing_by_day.csv` | `08_rule_ageing.sql` | Violations by test day for history pods |
| `E2_weekly_refresh.csv` | `08_rule_ageing.sql` | Rule rebuilt on days 164–177, tested on 178–184 |

## Phases 0–3

Add the CSV outputs of the main analysis (pod profiles, rule sweep, replay results) under `results/phase0-3/` if you kept them.
