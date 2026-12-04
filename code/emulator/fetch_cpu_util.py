"""Fetch each pod's measured CPU use for the snapshot hours, which fetch_hours.py did not pull.

usage: python fetch_cpu_util.py <out_dir> <hours.csv> [--reason random] [--procs 8]

Writes cpu_d{day}h{hour}.parquet with pod_id, cluster_id, cpu_request_cores and avg_cpu_request_util (the pod's
average CPU use in that hour as a share of its CPU request) for the held-out clusters. Parquet is read by column over
HTTP range requests, so this pulls only these columns from the public ZIP.
"""
import argparse
import os
from multiprocessing import Pool

import pandas as pd

from fetch_hours import POD_Z, read

COLS = ["pod_id", "cluster_id", "cpu_request_cores", "avg_cpu_request_util"]


def one(args):
    out, d, h = args
    tag = f"d{d:03d}h{h:02d}"
    f = f"{out}/cpu_{tag}.parquet"
    if not os.path.exists(f):
        t = read(POD_Z, "asi_opensource_pod_hourly", d, h, COLS).to_pandas()
        t.to_parquet(f + ".tmp")
        os.rename(f + ".tmp", f)
        print(tag, len(t), flush=True)
    return tag


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("hours_csv")
    ap.add_argument("--reason", default=None, help="keep only hours.csv rows whose reason starts with this")
    ap.add_argument("--procs", type=int, default=8)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    hrs = pd.read_csv(a.hours_csv)
    if a.reason:
        hrs = hrs[hrs.reason.str.startswith(a.reason)]
    with Pool(a.procs) as pool:
        done = pool.map(one, [(a.out, int(r.day), int(r.hour)) for r in hrs.itertuples()], chunksize=1)
    print(f"{len(done)} hours fetched")


if __name__ == "__main__":
    main()
