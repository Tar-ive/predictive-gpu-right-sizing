# Joint CPU + GPU Right-Sizing for Serving Pods: Project Report

Nov 26, 2026 · Sudip Bhandari

## Summary

Right-sizing CPU and GPU together makes 3.7 times as much freed GPU capacity usable as right-sizing GPU alone: 37.9% of freed GPU-hours instead of 10.3%. This closes 48% of the gap to the ceiling where CPU never blocks (67.4%). Robustness checks support this: joint right-sizing beats GPU-only by 2.3–3.7× when GPUs are tracked per device, and closes 48–65% of the gap when short-lived pods are counted by measured time.

The study covers online-inference serving pods in the Alibaba ASI GPU trace: 1.78M pods and 54.6M pod-hours over days 158–184. A right-sizing rule was built on days 158–170 and tested on days 171–184. It cuts serving-pod CPU requests by 62.8% and GPU requests by 29.8%. Real use goes over the new request in 0.99% of test pod-hours, and 0.25% of pod-hours were already over their original request before the rule.

| Result | Value | With measured k | All sensitivity runs |
| --- | --- | --- | --- |
| Freed GPU-hours usable, GPU-only right-sizing (S1) | 10.3% | 10.3–13.3% | 4.5–16.1% |
| Freed GPU-hours usable, joint right-sizing (S3) | 37.9% | 37.9–42.0% | 23.8–49.9% |
| Ceiling, CPU never blocks (S4) | 67.4% | 67.4% | 67.4–67.8% |
| Gap closed, (S3 − S1) ÷ (S4 − S1) | 48% | 48–53% | 31–65% |
| Gap closed, short-lived pods counted by measured time | 65% | — | 48–65% across counting methods |
| S3 ÷ S1 | 3.7× | 3.2–3.7× | 3.1–5.3× |
| CPU / GPU requested by serving pods, saved | 62.8% / 29.8% | — | 60.4–65.3% / 28.1–32.1% |
| Test pod-hours with any violation | 0.99% | — | 0.85–1.67% |

Main setting: headroom 0.20, k = 12 cores per GPU for a new pod (arriving serving pods measure 12.5), every pod row counted in full. The lowest runs (31–33%) assume k values that no arriving job type shows, so they are kept only as a stress test. The gain comes from the dense 8- and 16-GPU servers, about 78% of it. Single-GPU servers gain almost nothing, and the reason there is GPU fragmentation, not CPU. The results do not reproduce the earlier GPU-only baseline of 3.8% and 29.5%, and a device-level replay shows that per-device tracking is not the reason (finding 7). The earlier replay must define freed capacity differently, so this replay is reported on its own terms (see Limitations).

## Background and research question

Shrinking a pod's GPU request frees GPU capacity, but a new pod can only use a freed GPU if the same server also has enough free CPU. Earlier GPU-only work on this trace found that most freed GPU capacity stays unusable for exactly that reason.

Serving pods also over-request CPU, so right-sizing GPU alone leaves the CPU side reserved and blocking. This project asks:

1. How much do online-inference serving pods over-request CPU and GPU, and do the two move together?
2. Can CPU and GPU requests be cut together with a simple, safe rule built from usage history?
3. How much of the freed GPU capacity becomes usable when CPU is right-sized as well, compared with GPU-only right-sizing and with a ceiling where CPU never blocks?

## Data and approach

All analysis ran in Snowflake on the hourly ASI tables. The GPU-side predictions come from the earlier Model A work.

| Source | Size | Used for |
| --- | --- | --- |
| `RAW.POD_HOURLY` | Days 158–184, about 41M rows a day | CPU and GPU requests and use per pod-hour |
| `RAW.SERVER_HOURLY` | 24.1M server-hours, about 37,000 servers | CPU cores and GPU count per server-hour |
| `ANALYSIS.GPU_PRED` | 45,669 test pods | Model A GPU request predictions |
| `ANALYSIS.SERVING_PH` | 1.78M pods, 54.6M pod-hours | Clean serving-pod base table (`job_type_public = 'online_inference'`) |

**Measures.** CPU used = CPU request × average CPU utilization of the request. The trace's GPU-hours column records allocated GPU time, not use. It equals the request in full hours and the share of the hour held in a pod's first and last hours (finding 8). GPU used = GPU request × the larger of SM utilization and GPU memory used as a share of the memory request. This matches Model A's target with correlation 0.9997. GPU memory, not compute, drives it.

**Day split.** The rule is built on days 158–170 and tested on days 171–184 (28.5M test pod-hours). This split differs from the one Model A was trained on.

**The work ran in five phases:**

1. **Phase 0, data checks.** Reloaded the data, confirmed what the utilization and GPU-hour columns mean, removed duplicate pod-hours, and built `SERVING_PH`.
2. **Phase 1, describe each pod.** Over-requesting by model type, busy/idle groups, CPU–GPU coupling, stability, CPU-request templating, and how full servers are.
3. **Phase 2, the right-sizing rule.** Built a new CPU and GPU request per pod from training days, then measured savings and violations on test days at headroom 0.10, 0.20 and 0.30.
4. **Phase 3, capacity replay.** Replayed every test server-hour under four scenarios and counted the freed GPUs a new pod could actually use.
5. **Phase 4, robustness checks.** A device-level replay, short-lived pods counted by measured time, k by wait time and priority, a peak-safe CPU scale, workload history for new pods, rule ageing and refresh, standby pods, and a check on each arrival's eventual server (findings 6–10).

**The rule, per pod (main setting: headroom 0.20):**

1. **GPU.** Model A prediction if one exists. Otherwise, for whole-GPU pods, history p95 × 1.2 (rounded up to 0.25 GPU). New whole-GPU pods get their group's p90 share of request. Fractional-GPU pods keep their GPU request unless Model A predicts one.
2. **CPU.** History p99 × 1.2 for pods with at least 24 training hours. Otherwise the group's p90 share of request × 1.2, by model type and fractional/whole GPU. Rounded up to 0.5 cores, with a floor of 0.5 cores and 1 core per GPU.
3. **Coupling.** For pods whose CPU and GPU use correlate at 0.5 or more, CPU also covers their p95 CPU-per-GPU × the new GPU request.
4. **Guardrail.** Pods with p95 CPU utilization at or above 80% keep their CPU request. No new request exceeds the original.

**Replay scenarios.** A freed GPU counts as usable only if the server also has CPU for it: usable = the smaller of free whole GPUs and free CPU ÷ k, with k = 12 cores per GPU for a new pod.

| Scenario | CPU request | GPU request |
| --- | --- | --- |
| S0 Current | Original | Original |
| S1 GPU-only | Original | Rule |
| S2 CPU-only | Rule | Original |
| S3 Joint | Rule | Rule |
| S4 Ceiling | CPU never blocks | Rule |

Each share is measured against the matching state before right-sizing, so S3 and S4 count only freed GPUs. The GPUs S2 unblocks are reported separately, in GPU-hours.

## Findings

### 1. CPU is heavily over-requested; GPU over-requesting depends on model type

At p95 use, serving pods leave 54–89% of their requested CPU unused in every model type. GPU over-requesting is concentrated in recommendation pods. GenAI and embedding GPUs are effectively full, because model memory stays loaded.

| Model type | Pods (24h+ history) | CPU unused at p95 | GPU unused at p95 | CPU per GPU requested (median) |
| --- | --- | --- | --- | --- |
| rec | 80,095 | 81% | 71% | 24 |
| genai | 39,398 | 82% | 17% | 4 |
| cv | 18,503 | 54% | 48% | 28.6 |
| embedding | 6,355 | 89% | 4% | 4 |
| unknown | 6,071 | 87% | 69% | 16 |

Recommendation pods request six times as much CPU per GPU as GenAI pods (24 vs 4 cores), which supports the OSDI claim. cv's high ratio is not a CPU need: 92% of cv pods request a fraction of a GPU (median 0.11 GPU with 2 cores), so the small denominator inflates the ratio.

### 2. Usage patterns: mostly idle, weakly coupled, CPU less stable than GPU

- **Busy/idle groups.** At a 50% cut-off, 85% of rec pod-hours are idle on both CPU and GPU. GenAI (75%) and embedding (99%) are mostly "GPU busy, CPU idle". The risky "GPU idle, CPU busy" group, where a GPU may be waiting on CPU, is only 1.9% of pod-hours. It stays 1.9% at a 30% cut-off and falls to 0.7% at 70%, and it sits mainly in cv (13.5% of cv pod-hours).
- **Coupling.** Among pods with a defined correlation, 19.5% have CPU and GPU use that move together (correlation 0.5 or more) and 48% are independent (under 0.2). Coupling is strongest in cv (35%) and rec (22%). 7.3% of pods have no defined correlation, mostly because their GPU use is flat. Two separate rules plus a coupling term and a guardrail therefore fit better than one coupled rule.
- **Stability.** GPU use is stable for 85–100% of pods (coefficient of variation under 0.5), CPU use for only 56–93%. That is why CPU is sized from p99, not p95.
- **Templating.** Four CPU-per-GPU values cover 72% of pods (36.4, 28.6, 18.2 and 4). Requests look set from fixed templates rather than tuned per job: 60% of GenAI pods request exactly 4 cores per GPU, and rec splits between 8 (30%) and 48 (26%).
- **Short lives.** The median pod runs only 2 hours, and just 8.4% of pods (150,422) have 24 or more hours. Those long-lived pods still hold 77.7% of test pod-hours, so a history rule covers most of the load.

### 3. Servers: CPU requests often exceed capacity, and short-lived pods inflate hourly totals

- **CPU is overcommitted.** Summed CPU requests exceed server capacity in 64.8% of server-hours (median 1.17× capacity), while measured CPU use is about half of capacity (median 0.52). Single-GPU hosts are the most overcommitted (median 1.35×). Dense 8- and 16-GPU hosts sit at exactly 1.0×, packed to capacity, which makes CPU the resource that runs out first there.
- **Hourly rows double-count short-lived pods.** On day 170, GPU requests exceed capacity in 13.5% of server-hours when every pod is counted, which is physically impossible. That falls to 2.2% when pods in their first or last hour are left out. CPU drops from 60% to 36% on the same test, so real CPU overcommit remains in at least a third of server-hours. Most of the excess comes from CPU-only pods: on day 170 their first and last hours hold 21% of all CPU requested, against 2.7% for GPU pods (finding 8).
- **Shapes.** Single- and two-GPU servers have 96–192 cores per GPU. 8- and 16-GPU servers have 12–28 cores per GPU, close to what a recommendation pod requests.

### 4. The rule saves 63% of CPU and 30% of GPU with violations under 1%

At headroom 0.20, CPU requests fall by 62.8% and GPU requests by 29.8%. Real use goes over the new request in 0.99% of test pod-hours (CPU 0.65%, GPU 0.34%), against a 0.25% baseline of hours already over the original request.

| Headroom | Any violation | CPU saved | GPU saved |
| --- | --- | --- | --- |
| 0.10 | 1.67% | 65.3% | 32.1% |
| **0.20 (main)** | **0.99%** | **62.8%** | **29.8%** |
| 0.30 | 0.85% | 60.4% | 28.1% |

Going from 0.10 to 0.20 cuts violations by about 40% for 2.5 points of CPU savings, while going from 0.20 to 0.30 cuts them only about 14% more. 0.20 is the bend in the trade-off.

| CPU rule source | Test pod-hours | CPU violation | CPU saved |
| --- | --- | --- | --- |
| History (24h+ training) | 21.96M | 0.37% | 66.0% |
| Fallback, new pods | 6.18M | 0.76% | 45.6% |
| Guardrail (kept original) | 0.20M | 28.2% | 0% |
| Fallback, short history | 0.18M | 0.24% | 42.7% |

Guardrail pods keep their original CPU and still exceed it 28% of the time: these violations already existed. Sizing new pods from the group *median* left 15.4% of their hours in violation, because about half of any group uses more than its median. Switching to the group's p90 brought that down to 0.76%. Bursty GenAI pods are where the rule still adds risk: 1.6% CPU violations against a 1.0% baseline.

By model type, rec carries most of the GPU savings (66% CPU, 42% GPU, 0.9% violations). GenAI saves 63% of CPU but only 7% of GPU, and cv 20% of each, since its 2-core requests leave little to cut. Embedding pods appear only in training days, so they have no test results.

### 5. Joint right-sizing makes 3.7× as much freed GPU capacity usable

In the main setting, 10.3% of freed GPU-hours are usable under GPU-only right-sizing (S1), 37.9% under joint right-sizing (S3), and 67.4% when CPU never blocks (S4). Joint right-sizing closes 48% of the gap between S1 and S4. Right-sizing CPU alone (S2) also unblocks 144,000 GPU-hours that were free but stuck behind CPU, 9% more usable GPU-hours than today's 1.54M.

![Phase 3 replay, typed in chat · test days 171–184 · per-device runs left out, since their shares are not comparable (finding 7)](../figures/fig1_robustness_s1_vs_s3.png)

*Phase 3 replay, typed in chat · test days 171–184 · per-device runs left out, since their shares are not comparable (finding 7)*

| Sensitivity run | S1 | S3 | S4 | Gap closed |
| --- | --- | --- | --- | --- |
| **k = 12, measured for arriving serving pods (main)** | **10.3%** | **37.9%** | **67.4%** | **48%** |
| k measured per hour, all arriving GPU pods (median 6.5) | 13.3% | 42.0% | 67.4% | 53% |
| k measured per server shape (4.4–8.4) | 13.0% | 41.5% | 67.4% | 52% |
| k = 8 | 12.6% | 41.1% | 67.4% | 52% |
| k = 12, first/last hour half-weighted | 13.3% | 46.1% | 67.8% | 60% |
| Headroom 0.10 | 10.2% | 39.4% | 67.8% | 51% |
| Headroom 0.30 | 10.3% | 36.8% | 67.4% | 46% |
| Stress test: k = 28.6 (not seen among arrivals) | 5.1% | 25.9% | 67.4% | 33% |
| Stress test: k = 32 (not seen among arrivals) | 4.5% | 23.8% | 67.4% | 31% |

Joint right-sizing beats GPU-only in all eight k × counting runs (3.1–5.3×) and on all 14 test days (S1 8.3–12.6%, S3 35.8–45.7%). The CPU need of a new pod, k, moves the result most, and finding 6 measures it. Headroom barely moves it. S1 is slightly lower on days 180–184 (about 8.5% vs 11%), consistent with a rule that ages, but the S3–S1 gap does not narrow. Finding 9 measures that ageing directly.

### 6. Checks on the main uncertainties: k, scheduling and in-hour peaks

**Measured k.** With the CPU need of a new pod measured from arriving pods, joint right-sizing closes 48–53% of the gap. The trace does not record pending pods, but it does record each pod's first hour and how long it waited to be scheduled. The figures below come from 6.67M whole-GPU pods that arrived on test days.

| Arriving pods | Share of arriving GPUs | k (cores per GPU, GPU-weighted) |
| --- | --- | --- |
| All job types | 100% | 6.6 |
| Offline inference | 81% | 4.7 |
| Training | 11% | 15.9 |
| Online inference (serving) | 6% | 12.5 |
| Placed within 10 seconds | 67% | 6.6 |
| Waited over 5 minutes | 3% | 8.5 |

- Arriving serving pods need 12.5 cores per GPU, so the main setting of k = 12 is measured, not assumed.
- k is steady: 5.4–8.2 per hour (p10–p90, at least 6,946 arrivals in every hour) and 4.4–8.4 on every common server shape.
- No job type arrives at 28.6–32 cores per GPU, so those values are a stress test, not a plausible case.
- Pods that waited over 5 minutes need slightly more CPU than pods placed at once (8.5 vs 6.6). Placed pods lean toward small CPU requests, but only a little, and CPU need does not keep rising with wait: pods that waited over 2 hours need 8.1 (11.0 for serving pods). Only serving pods that waited 5–30 minutes (11K arrivals) reach 23.7, close to the stress test.
- Rerunning the replay with each hour's measured k gives S1 13.3%, S3 42.0%, S4 67.4% and 53% of the gap closed. Using each server shape's k gives 52%.
- Part of the wait is a priority effect. High-priority pods need 14.9 cores per GPU and wait over 5 minutes 7.2% of the time; low-priority pods need 4.7 and wait that long 2.7% of the time.

**Scheduling delays.** On servers that still had a free GPU, pods waited longer when the server's CPU was fully requested. This is the pattern expected if CPU blocks GPU placement.

| Server CPU requested in the arrival hour | Arrivals | p90 wait | Waited over 5 min |
| --- | --- | --- | --- |
| Under 80% | 9,261 | 2 s | 1.0% |
| 80–95% | 1,612 | 115 s | 3.7% |
| 95–105% | 2,592 | 155 s | 3.2% |
| Over 105% | 28,210 | 158 s | 3.9% |

The median wait is 0 s in every group, so the difference is in the slow tail. This is an association, and the arriving pod's own request is part of the hour's total, so it supports the premise without proving it.

**Arrivals on their eventual server.** In every test hour, some server in the cluster had room for each arriving pod, so waits are not caused by the cluster running out of capacity. On the server that eventually took each pod, a free GPU in the hour before was blocked by CPU about half the time. Joint right-sizing would often have made room there an hour earlier:

| Serving pods by wait | Arrivals | Free GPU blocked by CPU, today | Room an hour before, today | Room an hour before, joint right-sizing |
| --- | --- | --- | --- | --- |
| 10 s or less | 107K | 3.3% | 1.4% | 6.5% |
| 10 s–5 min | 105K | 1.4% | 0.9% | 4.9% |
| 5–30 min | 11K | 2.3% | 1.4% | 7.7% |
| Over 30 min | 11K | 3.2% | 3.8% | 12.8% |

This ignores pods competing for the same space, so it is an upper bound on how many waits right-sizing could shorten. 93–98% of pods land on a server that had no free GPU the hour before, so placement mostly follows capacity freed within the hour.

**In-hour peaks.** The trace has only hourly averages, so in-hour CPU spikes cannot be measured. Scaling each hourly CPU average by an assumed peak factor shows how much the rule's safety depends on them:

| Peak ÷ hourly average | CPU violation, current requests | CPU violation, rule | Rule: GenAI / cv / rec |
| --- | --- | --- | --- |
| 1.00 (measured) | 0.25% | 0.65% | 1.6% / 0.1% / 0.4% |
| 1.25 | 0.67% | 3.0% | 5.0% / 5.6% / 1.7% |
| 1.50 | 1.9% | 9.8% | 13.5% / 16.8% / 7.1% |
| 2.00 | 4.1% | 25.2% | 25.7% / 38.4% / 22.9% |

If peaks run up to 25% above the hourly average, CPU violations stay near 3%. Beyond 50%, the rule would need more headroom, first for cv and GenAI. GPU is left out of this check: GPU use is driven by memory, which barely moves within an hour and sits near the request for GenAI, so scaling it overstates violations (72% for GenAI at 1.25) and means nothing.

A CPU scale per model type and rule source, fitted on days 171–177 so that at most 1% of hours break the request at 25% peaks and tested on days 178–184, shows what that safety costs:

| Requests, days 178–184 | CPU saved | CPU violations at 25% peaks |
| --- | --- | --- |
| Original | 0% | 0.68% |
| Rule | 62.0% | 3.38% |
| Rule with peak-safe scale | 59.2% | 1.80% |

Pods with history need about 1.03× more CPU, about 1 point of savings. New pods carry most of the cost: new GenAI pods need 1.57× (savings 43.9% → 12.3%), and new cv pods effectively need their original request.

### 7. Joint right-sizing still wins when GPUs are tracked per device

The trace has no device IDs, so the replay was rerun with free GPUs counted per device: whole-GPU pods hold whole devices, and fractional pods share devices. If a whole-GPU pod cut below one GPU can move to a shared device, usable GPU-hours match the pooled replay. If every whole-GPU pod must keep whole devices (1.25 GPUs → 2 devices), 92% of the usable gain disappears, but joint right-sizing still beats GPU-only by 2.3×.

| Free GPUs counted | Freed GPU-hours | Usable, GPU-only (S1) | Usable, joint (S3) | S3 ÷ S1 | Gap closed |
| --- | --- | --- | --- | --- | --- |
| Pooled within a server (main) | 7.39M | 761K | 2.81M | 3.7× | 48% |
| Per device, cut pods can share a device | 4.98M | 761K | 2.80M | 3.7× | 48% |
| Per device, whole pods keep whole devices | 0.28M | 95K | 214K | 2.3× | 63% |

Per-device counting counts only whole freed devices, so its ceiling is about 100% by construction and its shares are not comparable with the pooled ones; the table compares usable GPU-hours instead. Pooling adds freed fractions that never form a whole GPU, which inflates freed capacity but not the usable gain. Neither per-device rule reproduces the earlier 3.8% and 29.5% (S1 15–33%).

### 8. Counting short-lived pods by measured time puts the gap closed at 48–65%

`used_gpu_hours` records how much of the hour a GPU pod held its GPU. On day 170 the mean is 43% of a first hour, 42% of a last hour and 20% for one-hour pods, against 99.9% in full hours. Weighting GPU pods by it removes 73% of the impossible GPU overcommit (13.5% → 5.3% of server-hours, against a 2.2% floor) and leaves the result unchanged.

CPU-only pods have no such record, and on day 170 their first and last hours hold 21% of all CPU requested, against 2.7% for GPU pods. Weighting them like GPU pods gives the upper end of the range:

| Counting | S1 | S3 | S4 | Gap closed | S3 ÷ S1 | Usable joint GPU-hours |
| --- | --- | --- | --- | --- | --- | --- |
| Every row in full (main) | 10.3% | 37.9% | 67.4% | 48% | 3.7× | 2.81M |
| GPU pods by measured time | 10.3% | 37.8% | 67.8% | 48% | 3.7× | 2.94M |
| First and last hours half-weighted | 13.3% | 46.1% | 67.8% | 60% | 3.5× | — |
| GPU pods by measured time, CPU-only pods weighted like GPU pods | 15.1% | 49.6% | 67.8% | 65% | 3.3× | 3.86M |

The true value lies between the first and last rows, depending on how long short CPU-only pods actually run. Joint right-sizing beats GPU-only by 3.3–3.7× in every row.

### 9. Workload history and a weekly refresh improve the rule

| Change | Pods and test days | CPU saved | CPU violations | Violations at 25% peaks |
| --- | --- | --- | --- | --- |
| New pods inherit their workload's CPU history, except GenAI | All serving pods, days 171–184 | 62.8% → 63.9% | 0.653% → 0.649% | 2.99% → 2.97% |
| History CPU rebuilt on days 164–177 (weekly refresh) | History pods, days 178–184 | 65.9% → 70.9% | 0.47% → 0.21% | — |

![Rule-ageing checks, typed in chat · pods sized from history, test days 171–184 · rebuilt rule tested on days 178–184](../figures/fig2_rule_ageing_weekly_refresh.png)

*Rule-ageing checks, typed in chat · pods sized from history, test days 171–184 · rebuilt rule tested on days 178–184*

- **Workload history.** Only 13% of serving pods carry a `WORKLOAD_ID`, so 7% of new pods, holding 21% of new-pod test hours, can inherit it. It helps rec most (CPU saved 53.0% → 66.7%, violations at 25% peaks 2.3% → 1.8%) but makes GenAI riskier (violations 3.1% → 4.9%), so GenAI keeps the group fallback. Without that exclusion, savings reach 64.0% with 0.67% violations.
- **Rule ageing.** Built once, the rule ages: CPU violations for history pods rise from 0.04% on day 171 to 0.3–0.6% from day 175, against 0.01–0.06% for the original requests. Savings stay flat (66.5% → 65.8%).
- **Weekly refresh.** Rebuilt on the latest two weeks, violations start again at 0.07% on day 178 and reach 0.27% by day 184. The rebuild leaves out the coupling term, which only adds CPU, so part of the 5-point savings gain comes from that.

### 10. Standby pods hold 5.5% of serving GPU requests

Standby is almost all serving pods: 3.70M pod-hours on test days and 1.54M GPU-hours requested, 5.5% of serving GPU requests and 8.4% of serving CPU requests. While in standby they use 1.5% of their CPU and 14% of their GPU, probably the model kept loaded in memory. They are part of `SERVING_PH`, so the rule already sizes them.

| Standby serving pods | Pods | Median standby time | Share of life in standby | GPU-hours held in standby |
| --- | --- | --- | --- | --- |
| Whole GPU | 27,716 | 35 h | 20% | 1.31M |
| Fractional GPU | 541,239 | 2 h | 90% (77% never leave standby) | 0.23M |

Whole-GPU pods hold 84% of standby GPU, about 3,900 GPUs on average, roughly half the size of the joint gain. They look like warm spare replicas. Whether they can be released depends on why they are kept warm, which the trace does not record.

## Where the gain comes from

![Phase 3 replay (R3.5c), typed in chat · test days 171–184, every pod row counted, five largest server shapes](../figures/fig3_gain_by_server_shape.png)

*Phase 3 replay (R3.5c), typed in chat · test days 171–184, every pod row counted, five largest server shapes*

- [ ] On 192-core servers with 8 and 16 GPUs, joint right-sizing raises the usable share about fourfold, and these two shapes hold about 78% of the joint gain. On single-GPU servers the ceiling itself stays under 5%: freeing part of a lone GPU rarely makes a whole GPU free, so fragmentation, not CPU, limits reuse there.

## Validation

The results are validated on held-out days and across every assumption the trace lets us vary, and they agree with how the trace's own scheduler behaved. They are not validated on a live cluster.

| Type | Question it answers | Evidence | Result |
| --- | --- | --- | --- |
| Held-out testing | Does the rule work on data it was not built from? | Rule built on days 158–170, tested on 171–184; peak-safe scale fitted on 171–177, checked on 178–184 | Joint beats GPU-only on all 14 test days (S1 8.3–12.6%, S3 35.8–45.7%), with violations in 0.99% of test pod-hours |
| Robustness | Does the conclusion survive other assumptions? | k from 4.4 to 32, measured by hour, shape and wait time; three ways of counting short-lived pods; pooled and per-device GPUs; headroom 0.10–0.30; in-hour peaks up to 2×; rule ageing | Joint beats GPU-only in every run (2.3–5.3×), closing 31–65% of the gap |
| Consistency with observed behaviour | Does the trace show CPU blocking placement? | Scheduling delays by server CPU load; the server each arriving pod eventually took | Waits over 5 minutes rise from 1.0% to 3.2–3.9% once server CPU is 80% or more requested; on the eventual server, CPU blocked a free GPU about half the time |
| Live behaviour | Would a real cluster place pods in the freed capacity, and would pods keep their latency? | Not tested | Needs a live test (further work, item 8) |

The replay therefore shows how much freed GPU capacity joint right-sizing makes placeable. Whether a live scheduler would place new pods there, and whether pods keep their latency with less CPU, requires a live test on a small set of real serving pods.

## Deployment feasibility

CPU right-sizing can be deployed with existing tools today. GPU right-sizing is practical where GPUs can be shared, and only at deployment time, not while pods run.

### How CPU and GPU right-sizing work together

Neither does the job alone. GPU right-sizing alone frees GPUs, but only 10.3% of freed GPU-hours become usable because server CPU stays reserved. CPU right-sizing alone frees no GPUs but unblocks 144,000 GPU-hours that were already free. Together, 37.9% of freed GPU-hours become usable (2.81M GPU-hours, 3.7× GPU-only).

They work together at the server level, not inside each pod. Within a pod CPU and GPU use mostly move independently (19.5% of pods are strongly coupled), so the rule sizes each separately and adds a coupling term where they move together. The gain comes from freeing both resources on the same server, so a new pod finds a free GPU and the CPU to use it.

### Limitations and delays when combined

| Issue | Size | How the project handles it |
| --- | --- | --- |
| Two cuts, two chances to under-size | 0.99% of test pod-hours break the new request (CPU 0.65%, GPU 0.34%), against 0.25% today | 20% headroom, p99 for CPU, 80% guardrail for CPU-hot pods |
| Cutting CPU can starve a GPU | "GPU idle, CPU busy" is 1.9% of pod-hours | Guardrail keeps their CPU; coupled pods get CPU per GPU |
| In-hour spikes the trace cannot see | CPU violations reach 3.0% at 25% peaks | Peak-safe scale costs about 3 points of savings (finding 6) |
| New pods have no history | 22% of test pod-hours | Group p90 fallback, plus workload history where it exists (finding 9) |
| The rule goes stale | Violations rise from 0.04% to about 0.5% over two weeks | Weekly refresh halves them (finding 9) |
| Whole GPUs cannot be split | Usable gain falls 92% if whole-GPU pods must keep whole devices | Needs GPU sharing (finding 7) |

Computing the rule adds no scheduling delay, because it runs offline on history. The delay is in applying new requests. CPU can change while a pod runs: in-place pod resize is stable since Kubernetes 1.35 ([Kubernetes blog](https://kubernetes.io/blog/2025/12/19/kubernetes-v1-35-in-place-pod-resize-ga/)). GPU requests stay immutable, so a new GPU request means a restart and, for a serving pod, reloading its model, which belongs at the next rollout. Scheduling waits should get shorter, not longer: 12.8% of long-waiting serving pods would have found room on their eventual server an hour earlier, against 3.8% today (finding 6).

### Is it realistic?

- **CPU: yes.** Sizing requests from usage history is what Kubernetes' Vertical Pod Autoscaler already does, and in-place resize makes it non-disruptive. This rule is a stricter version, with p99 × 1.2, a guardrail and a weekly refresh.
- **GPU: where GPUs can be shared.** Cutting a pod from 1 GPU to 0.5 frees capacity only if another pod can use the other half. This cluster already shares GPUs (92% of cv pods use a fraction of one); a cluster that hands out only whole GPUs would see a much smaller gain.
- **Unproven: live behaviour.** Latency and throttling with less CPU, and whether the real scheduler fills the freed space, need a live test.

### Where it fits in a job scheduler

1. **At admission, before placement (most feasible).** A webhook rewrites each pod's CPU and GPU requests to the rule's values when it is submitted, as VPA's admission controller does. No restarts are needed.
2. **In the scheduler's placement score (research-level).** Servers are scored by whether placing a pod there would leave free GPUs without CPU, attacking GPU stranding directly.
3. **While jobs run (CPU only).** CPU can be resized in place; GPU changes wait for the next rollout.

Other job types need their own validation. Arriving training pods need 15.9 cores per GPU and offline inference pods 4.7, against 12.5 for serving pods, and training jobs often depend on CPU to feed the GPU. The method transfers, but its thresholds must be rebuilt and tested per job type.

### Overall feasibility

| Part | Feasibility | Why |
| --- | --- | --- |
| The research result | High | Tested on held-out days and across every assumption the trace allows |
| Deploying CPU right-sizing | High | History-based sizing and in-place CPU resize already exist |
| Deploying GPU right-sizing | Medium | Needs GPU sharing; changes need a restart |
| Resizing GPUs while jobs run | Low today | Kubernetes does not support it |
| Extending to training and batch jobs | Needs work | Different CPU needs and coupling; rebuild and re-test |

A realistic rollout goes in stages: run the rule in recommend-only mode, compare its suggestions with actual use for a few weeks, then apply it to a small group of serving pods and watch latency and throttling before widening it.

## Recommendations

CPU right-sizing is the safest first step; the joint gain comes from dense GPU servers.

1. **Right-size CPU first.** It is the larger and safer lever: 62.8% of serving-pod CPU can be returned with history pods at 0.37% violations. Size from p99 use × 1.2, keep the 80% guardrail for CPU-hot pods, and never exceed the original request.
2. **Size CPU and GPU together on dense GPU servers.** 8- and 16-GPU hosts (192 cores) hold about 78% of the joint gain. There, joint right-sizing roughly halves the hours where CPU blocks a free GPU (192/8: 33% → 20%; 192/16: 29% → 13%).
3. **Treat single-GPU servers as a fragmentation problem.** Their ceiling is only 1–4% even with CPU removed as a constraint. Packing fractional-GPU pods onto fewer devices would help them more than any CPU change.
4. **Replace templated CPU-per-GPU requests with measured ones.** Four fixed ratios cover 72% of pods, and GenAI's 4 cores per GPU and rec's 8 or 48 look like defaults, not measured needs.
5. **Size new pods from a group's upper percentile, not its median.** A median default under-sizes about half of new pods: switching to p90 cut their CPU violations from 15.4% to 0.76%.
6. **Let new pods inherit workload history where it exists.** Pods that share a `WORKLOAD_ID` with a known workload can take its CPU profile, except GenAI. This adds 1.1 points of CPU savings with no added violations.
7. **Watch bursty GenAI pods.** They are the one group where the rule adds noticeable CPU risk (1.6% violations vs a 1.0% baseline) and, with cv, the most sensitive to in-hour bursts (5.0% and 5.6% violations at 25% peaks, against 1.7% for rec). A higher percentile or headroom for GenAI alone is the cheapest fix, though protecting new GenAI pods at 25% peaks costs most of their savings (43.9% → 12.3%).
8. **Refresh the rule weekly.** Built once, its CPU violations rise more than tenfold over two weeks. A rebuild on the latest two weeks halved them on the following week (0.47% → 0.21%) without losing savings.
9. **Treat warm standby replicas as a capacity question of their own.** Whole-GPU serving pods in standby hold about 3,900 GPUs on average, roughly half the size of the joint gain.
10. **Revisit how CPU is reserved.** Requests run 1.0–1.35× capacity while use sits at 0.30–0.57. The scheduler already overcommits CPU, so the question is whether it can do so on purpose, based on measured use.

## Limitations

The results are a what-if replay on hourly data, so they show what joint right-sizing would allow, not what a live cluster would achieve.

- **The earlier baseline is not reproduced.** No combination of k and counting gives the earlier 3.8% (GPU-only) and 29.5% (ceiling). This replay's ceiling is 67.4%. A device-level replay does not reproduce them either (S1 15–33%), so per-device tracking is not the explanation. Per device, usable GPU-hours match this pooled replay when pods cut below one GPU can share a device (2.80M vs 2.81M), and fall by 92% if whole-GPU pods must keep whole devices. Joint right-sizing beats GPU-only by 2.3–3.7× either way (finding 7). Only the earlier replay's code can show how it defined freed capacity.
- **Hourly averages.** The trace records only hourly averages, with no peak or maximum columns, so CPU spikes and throttling within an hour cannot be measured and violation rates are a lower bound. Finding 6 shows the size of the risk: if peaks run 25% above the hourly average, CPU violations under the rule rise from 0.65% to 3.0%; at 50%, to 9.8%. Variation between hours is captured by p99 sizing, but bursts shorter than an hour are averaged away. Making the rule safe at 25% peaks costs about 3 points of CPU savings (62.0% → 59.2%) and halves violations at that level (3.4% → 1.8%), mostly paid by new pods (finding 6).
- **Short-lived CPU-only pods are counted for the full hour.** For GPU pods the trace records the share of the hour held (43% of a first hour, 42% of a last hour, 20% for one-hour pods), and weighting by it leaves the result unchanged. CPU-only pods have no such record, and their first and last hours hold 21% of all CPU requested. Counting those hours in full gives the main 48% of the gap closed; weighting them like GPU pods gives 65%. The true value lies between (finding 8).
- **The CPU need of a new pod (k) is measured from pods that were placed.** Pending pods are not recorded, so k comes from arriving pods: 12.5 cores per GPU for serving pods and 6.6 for all GPU pods. Arrivals favour pods that fit easily, but pods that waited over 5 minutes need only slightly more (8.5), so the bias is small. CPU need does not rise with wait either: pods that waited over 2 hours need 8.1 (11.0 for serving pods), and even at k = 32 joint right-sizing beats GPU-only by 5.3×. Across measured values, the gap closed is 48–53%.
- **No host memory capacity.** Memory cannot be checked as a third bottleneck.
- **The replay does not reschedule pods.** Freed capacity is counted where it appears, and real pods could behave differently with less CPU.
- **Correlation, not cause.** The coupling and "GPU waiting on CPU" findings are associations in hourly data. Scheduling waits are also partly a priority effect: high-priority pods wait over 5 minutes 7.2% of the time, low-priority pods 2.7%.
- **Exploratory test days.** The test days were looked at before, and the day split differs from Model A's. The consistency across all 14 days is the main protection against overfitting. The peak-safe scale in finding 6 is fitted on test days 171–177 and checked on 178–184.
- **Coverage.** Embedding pods have no test pod-hours, and cv results rest mostly on the fallback rule (61% of cv test hours are new pods).

## Further work

The most valuable next steps are a live test on real serving pods, sub-hour usage data, which this trace does not have, and the original replay code, to settle the gap to the earlier 3.8% and 29.5%.

1. **The original replay.** A per-device bound (finding 7) shows the ratio holds (2.3–3.7×), but the size of the gain depends on whether whole-GPU pods can drop to a shared device. Adding the CPU-shrink step to the original replay code would explain the gap to the earlier 3.8% and 29.5%.
2. **Sub-hour usage data.** The trace has only hourly averages, and finding 6 shows the rule's safety depends on in-hour peaks. Minute-level CPU use, from a trace that records it or a shadow test, would replace the assumed peak factors with measured ones and give exact pod start and stop times.
3. **An arrival-driven replay.** Instead of one k for every new pod, place the pods that actually arrived in each hour (`ARRIVALS`) into the capacity freed under each scenario, and count how many more fit and how much their wait would shrink. A first check on each pod's eventual server (finding 6) suggests joint right-sizing would have made room an hour earlier for 12.8% of serving pods that waited over 30 minutes, against 3.8% today.
4. **A CPU predictor for new pods.** 22% of test pod-hours, and 61% for cv, belong to pods with no history. Pods that share a `WORKLOAD_ID` with an existing workload could inherit its history, and a model like Model A, but for CPU, could cover the rest. Either could save more than the p90 group fallback (46% CPU saved today) without more violations. Finding 9 tests the first part: only 13% of serving pods carry a workload ID, so inheritance adds 1.1 points of CPU savings, and a CPU model for new pods remains the larger opportunity.
5. **Standby pods.** Finding 10 measures them: whole-GPU standby replicas hold about 3,900 GPUs on average. A replay that releases them, and data on why they are kept warm, would show how much of that can be reclaimed.
6. **Fragmentation-aware packing on single-GPU servers.** Simulate packing fractional pods onto fewer devices to see how much of the near-zero single-GPU ceiling it recovers.
7. **Rule refresh.** A simplified weekly rebuild halves the next week's violations (finding 9). Test the full rule, coupling term included, on a rolling window over a longer horizon.
8. **Host memory, other job types and a live test.** Add memory as a third constraint where capacity data exists, extend the analysis beyond online inference, and apply the rule to a small set of real serving pods to compare latency and throttling against unchanged pods.

## Draft abstract

GPU right-sizing frees capacity that new pods often cannot use, because the server's CPU stays reserved. We study 1.78 million online-inference serving pods (54.6 million pod-hours) in the Alibaba ASI GPU trace and find that they leave 54–89% of requested CPU unused at p95, while GPU over-requesting is concentrated in recommendation models. CPU requests follow a few fixed per-GPU templates, and CPU and GPU use are mostly independent within a pod. We propose a history-based rule that sizes CPU and GPU together, with a guardrail for CPU-bound pods and an upper-percentile default for new pods. On 14 held-out days, it cuts CPU requests by 62.8% and GPU requests by 29.8%, with use exceeding the new request in 0.99% of pod-hours. A server-level replay shows that joint right-sizing makes 37.9% of freed GPU-hours usable, against 10.3% for GPU-only right-sizing, closing 48–53% of the gap to a CPU-unconstrained ceiling, depending on the measured CPU need of arriving pods. On servers with a free GPU, pods wait longer to be scheduled when the server's CPU is fully requested, consistent with CPU blocking placement. The advantage holds in a per-device replay (2.3–3.7×) and when short-lived pods are counted by measured time (48–65% of the gap closed). The gain comes from dense 8- and 16-GPU servers. On single-GPU servers, fragmentation rather than CPU limits reuse. CPU right-sizing can be deployed with existing tools; GPU right-sizing needs GPU sharing and a restart to apply.

## Appendix: method changes, settings and tables

### Changes made during the analysis

Each change came from a check that showed the original runbook step would mislead. Each is listed so the method can be defended and repeated.

| Step | Change | Why |
| --- | --- | --- |
| 1.2 | GPU reclaimable share counts only pods with GPU readings | Pods without readings were dropped from the numerator but kept in the denominator |
| 1.3–1.5 | Grouped by model type, not job type | Every serving pod has the same job type, so job-type groups gave one row |
| 2.2 | CPU sized from p99 instead of p95 | CPU use is less stable than GPU use (1.5) |
| 2.2–2.4 | One row per pod, with its most common model type | 5,990 pods appeared under two model types and would have been counted twice in the joins |
| 2.3 | Fallback split by model type × fractional/whole GPU, at the p90 share | The median left 15.4% of new-pod hours in violation |
| 2.4 | Fractional-GPU pods not shrunk by history or fallback; 0.5-core CPU floor | cv is the fractional-GPU group; prevents cuts below a usable CPU size |
| 2.4 | Missing CPU-per-GPU values treated as 0 in the coupling term | A missing value made the whole new CPU request missing |
| 3.0 | k = 12 from whole-GPU pod-hours | The per-pod median (28.6) is inflated by fractional GPUs |
| 3.4 | S3 and S4 measured against the matching pre-right-sizing state | Comparing against S0 counted already-free, CPU-blocked GPUs as freed (S4 above 100%) |
| 3.4 | Half-weighted first and last hours as a sensitivity run | Short-lived pods are counted for the full hour (day 170 check) |
| 0.3, 3.4 | `used_gpu_hours` read as the share of the hour held in first and last hours | It records partial hours; the all-row p50 and p99 in step 0.3 hid this |
| 3.4 | CPU-only pods' first and last hours weighted like GPU pods, as a sensitivity run | They have no record of time held |
| Finding 6 | Peak-safe CPU scale fitted on days 171–177, checked on 178–184 | Fitting it on training days was in-sample and gave a scale of 1 |

### Final settings

| Setting | Value |
| --- | --- |
| Training / test days | 158–170 / 171–184 |
| Headroom | 0.20 (0.10 and 0.30 as sensitivity) |
| CPU sizing | History p99 × (1 + headroom), rounded up to 0.5 cores |
| GPU sizing | Model A, else history p95 × (1 + headroom) for whole GPUs, rounded up to 0.25 GPU |
| New-pod fallback | Group p90 share of request, by model type × GPU class |
| Minimum history | 24 hours |
| Guardrail | p95 CPU utilization ≥ 0.80 keeps the original CPU |
| Coupling | Correlation ≥ 0.50 adds the CPU-per-GPU term |
| Floors | 0.5 cores and 1 core per GPU |
| k (replay) | 12 cores per GPU, measured for arriving serving pods (12.5); measured per hour and per shape (4.4–8.4) as sensitivity; 28.6 and 32 as a stress test only |
| Counting (replay) | Every pod row in full (half-weighted first/last hours, and measured time shares, as sensitivity) |

### Tables built in `ASI_TRACE.ANALYSIS`

| Table | Contents |
| --- | --- |
| `SERVING_PH` | Clean serving pod-hours with CPU and GPU use |
| `POD_PROFILE` | Per-pod profile over all days (Phase 1) |
| `SERVER_LOAD` | Requests and use per server-hour, all pods |
| `POD_TRAIN` | Per-pod profile on training days |
| `GROUP_FALLBACK` | p90 shares by model type × GPU class |
| `POD_RULE_SWEEP`, `POD_RULE` | New requests per pod, at all three headroom values / at 0.20 |
| `POD_SPAN` | First and last hour of each pod |
| `REPLAY_PH`, `REPLAY_SERVER` | Replay inputs per pod-hour, and results per server-hour × counting × k |
| `RULE_DELTA` | Change in requests per server-hour at each headroom value |
| `ARRIVALS` | Whole-GPU pods in their first hour on test days, with scheduling delay and server shape |
| `K_SHAPE`, `K_HOUR` | Measured k per server shape and per hour |
| `EDGE170` | Day-170 pod rows with first- and last-hour flags |
| `DEV_SERVER` | Free CPU and GPUs per server-hour, pooled and per device, with full and time-weighted counting |
| `PROXY_SERVER` | Free CPU and GPUs per server-hour, CPU-only pods weighted like GPU pods |
| `POD_WL`, `WL_TRAIN` | Workload of each serving pod, and each workload's CPU profile on training days |
| `POD_RULE_WL` | New CPU request with workload history for new pods |
| `FIT_ENV` | Best free server per hour and GPU size, for the arrival check |

The step-by-step SQL is in the [runbook](https://claude.ai/artifact/M293T5HDp7cuyu5eWwvZTQ).
