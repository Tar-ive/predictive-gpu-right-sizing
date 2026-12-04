# Joint CPU + GPU Right-Sizing for Serving Pods

ISAN 3392 course project · Texas State University · Sudip Bhandari · Fall 2026

Right-sizing CPU and GPU **together** makes 3.7× as much freed GPU capacity usable as right-sizing GPU alone: **37.9% of freed GPU-hours instead of 10.3%**, closing 48% of the gap to a ceiling where CPU never blocks (67.4%). Joint right-sizing beats GPU-only in every robustness check (2.3–5.3×), closing 31–65% of the gap.

Data: online-inference serving pods in the [Alibaba ASI GPU trace](https://github.com/alibaba/clusterdata) (1.78M pods, 54.6M pod-hours, days 158–184), analysed in Snowflake.

![Joint right-sizing beats GPU-only in every check](figures/fig1_robustness_s1_vs_s3.png)

## The problem

Shrinking a pod's GPU request frees GPU capacity, but a new pod can only use a freed GPU if the same server also has enough free CPU. Serving pods over-request CPU heavily (54–89% unused at p95), so right-sizing GPU alone leaves CPU reserved and blocking.

## Key results

| Result | Value |
| --- | --- |
| Freed GPU-hours usable, GPU-only right-sizing (S1) | 10.3% |
| Freed GPU-hours usable, joint right-sizing (S3) | 37.9% |
| Ceiling, CPU never blocks (S4) | 67.4% |
| Gap closed, (S3 − S1) ÷ (S4 − S1) | 48% (31–65% across all checks) |
| CPU / GPU requested by serving pods, saved | 62.8% / 29.8% |
| Test pod-hours where use exceeds the new request | 0.99% (0.25% before the rule) |

- **Where the gain comes from:** dense 8- and 16-GPU servers hold about 78% of it. On single-GPU servers, fragmentation, not CPU, limits reuse.
- **Per-device check:** usable GPU-hours match the pooled replay if pods cut below one GPU can share a device; they fall 92% if whole-GPU pods must keep whole devices. Joint still wins 2.3–3.7×.
- **Short-lived pods:** counted by measured time, the gap closed is 48–65%.
- **Rule refinements:** inheriting CPU history from `WORKLOAD_ID` (except GenAI) adds 1.1 points of CPU savings with no added violations; a weekly rule refresh halves violations (0.47% → 0.21%).
- **Standby pods** hold 5.5% of serving GPU requests (about 3,900 GPUs on average).

The full write-up, with all ten findings, validation, deployment feasibility, limitations and further work, is in [`docs/report.md`](docs/report.md).

## The right-sizing rule (per pod, headroom 0.20)

1. **GPU:** Model A prediction if one exists; otherwise history p95 × 1.2 for whole-GPU pods (rounded up to 0.25 GPU); new whole-GPU pods get their group's p90 share.
2. **CPU:** history p99 × 1.2 for pods with ≥ 24 training hours; otherwise the group's p90 share × 1.2. Floors of 0.5 cores and 1 core per GPU.
3. **Coupling:** pods whose CPU and GPU use correlate at ≥ 0.5 also get p95 CPU-per-GPU × new GPU request.
4. **Guardrail:** pods with p95 CPU utilization ≥ 80% keep their CPU; no new request exceeds the original.

Built on days 158–170, tested on days 171–184.

## Repository layout

```
docs/report.md                 Full project report (findings, validation, feasibility, limitations)
figures/                       Charts used in the report
sql/phase4_robustness/         SQL for the robustness checks (findings 6–10), in run order
sql/README.md                  How the SQL is organised, and where Phases 0–3 live
results/phase4_robustness/     CSV outputs of every Phase 4 query
results/README.md              Which query produced which file
```

## Reproducing

1. Load the ASI trace into Snowflake (`ASI_TRACE.RAW.POD_HOURLY`, `ASI_TRACE.RAW.SERVER_HOURLY`) and build the Phase 0–3 tables (see [`sql/README.md`](sql/README.md)).
2. Run `sql/phase4_robustness/00_setup.sql`, then files `01`–`08` in order. Each file names the result CSV it produces.
3. Use an X-Small warehouse; the heavy queries switch to Small and back.

## Limitations

This is a what-if replay on hourly data: it shows how much freed capacity becomes placeable, not what a live scheduler would do. In-hour CPU peaks cannot be measured, pending pods are not recorded, and host memory capacity is not in the trace. See the Validation and Limitations sections of the report.
