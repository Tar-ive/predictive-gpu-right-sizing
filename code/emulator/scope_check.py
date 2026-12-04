"""usage: python scope_check.py <emulator_data_dir>
Does shrinking many pods per server complete whole GPUs more often than shrinking a few?
In place, trace placement, all pods counted (ideal sharing), 24 random hours, 10 held-out clusters, pods present in
both h-1 and h. Ceiling share = change in whole free GPUs / GPU freed (CPU ignored, as in the S4 / 29.5% ceilings)."""
import sys, numpy as np, pandas as pd
import os; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_snapshots as bs
D = sys.argv[1] if len(sys.argv) > 1 else '../emulator_data'
hrs = pd.read_csv(f'{D}/hours.csv'); tags_all = [f"d{r.day:03d}h{r.hour:02d}" for r in hrs.itertuples()]
tags = [f"d{r.day:03d}h{r.hour:02d}" for r in hrs.itertuples() if r.reason == 'random']
g0 = pd.read_parquet(f'{D}/hours/pods_{tags_all[0]}.parquet', columns=['gpu_request']).gpu_request
LADDER = np.unique(np.round(np.append(g0[(g0 > 0) & (g0 < 1)].values, 1.0), 4))
pt = pd.read_csv(os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../phase2_hourly_analysis/snowflake_outputs/08_h5_h7__pod_table.csv'),
                 usecols=['POD_ID', 'A1_SLICE']).set_index('POD_ID').A1_SLICE
rng = np.random.default_rng(3392)
acc = {}
def add(name, freed, dwhole):
    a = acc.setdefault(name, [0.0, 0.0]); a[0] += freed; a[1] += dwhole
for tag in tags:
    P = bs.snapshot_pods(f'{D}/hours', tag)
    S = pd.read_parquet(f'{D}/hours/srv_{tag}.parquet').drop_duplicates('server_id').set_index('server_id').gpu_count
    P = P[P.server_id.isin(S.index)].copy()
    vram = P.gpu_mem_request / 2 ** 30
    need = np.fmin(1.0, np.fmax(P.avg_gpu_sm_util / P.gpu_request / 100.0, np.where(vram > 0, P.avg_gpu_mem_gib / vram, np.nan)))
    ok = (P.gpu_request > 0) & (P.job_type_public == 'online_inference') & (P.priority_class == 'HP') & np.isfinite(need)
    idx = np.searchsorted(LADDER, np.where(ok, need, 1.0) - 1e-9)
    frac = np.where(ok, LADDER[np.minimum(idx, len(LADDER) - 1)], 1.0)
    g = P.gpu_request.fillna(0).values
    g_or = g * frac
    a1 = P.pod_id.map(pt).values
    cov = np.isfinite(a1) & (g > 0)
    g_a1 = np.where(cov, a1 * g, g)
    shrunk = ok.values & (frac < 1)
    # random subset of the oracle-shrunk pods, same count as A1-covered pods that actually shrink
    n_a1 = int((g_a1 < g - 1e-9).sum())
    pick = np.zeros(len(P), bool)
    cand = np.flatnonzero(shrunk)
    if n_a1 and len(cand):
        pick[rng.choice(cand, size=min(n_a1, len(cand)), replace=False)] = True
    cap = S.reindex(P.server_id).values
    base = pd.Series(g).groupby(P.server_id.values).sum()
    capS = S.reindex(base.index)
    def whole(alloc):
        return np.floor(np.clip(capS.values - alloc.values, 0, None) + 1e-6).sum()
    w0 = whole(base)
    for name, gn in [('A1 slices, A1-covered pods', g_a1),
                     ('Hourly need, random subset (A1 count)', np.where(pick, g_or, g)),
                     ('Hourly need, all HP serving GPU pods', g_or)]:
        new = pd.Series(gn).groupby(P.server_id.values).sum().reindex(base.index)
        add(name, float((g - gn).sum()), whole(new) - w0)
    add('_capacity', float(S.sum()), 0)
    print(tag, 'A1 shrunk', n_a1, 'oracle shrunk', int(shrunk.sum()), flush=True)
cap = acc.pop('_capacity')[0]
print('\nscenario | GPU freed (% of capacity) | whole GPUs completed per GPU freed')
for k, (f, d) in acc.items():
    print(f'{k} | {100*f/cap:.2f}% | {100*d/f:.1f}%')
