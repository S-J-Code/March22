"""Summarize paired S3 LAN traces after analyze.py. Usage: python summarize.py RESULTS_DIR"""
import collections
import json
import math
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
analysis = json.loads((root / "analysis.json").read_text(encoding="utf-8"))


def quant(values):
    values = sorted(values)
    if not values:
        return {}
    return {name: round(values[max(0, math.ceil(q * len(values)) - 1)], 3)
            for name, q in (("p50", .5), ("p95", .95), ("p99", .99), ("max", 1))}


out = {}
for name, base in analysis.items():
    path = root / name
    with path.open(encoding="utf-8-sig") as f:
        header = json.loads(next(f))
        rows = [json.loads(line) for line in f if line.strip()]
    role = 1 if "-host" in name else 2
    events = [r for r in rows if r[5] == role and r[6] == 1]
    miss = base.get("first_physical_miss")
    if not miss:
        continue
    lo, hi = miss["us"] + 1_000_000, miss["us"] + 14_000_000
    stress = [r for r in events if lo <= r[1] and r[2] <= hi]

    def event_stats(items):
        result = {}
        for event in ("build_chunk", "wall_shape", "rebuild", "snapshot_send",
                      "snapshot_receive", "snapshot_data_ready", "snapshot_world",
                      "brush_commit_apply", "host_brush_request"):
            matches = [r for r in items if r[0] == event]
            durations = [(r[2] - r[1]) / 1000 for r in matches]
            result[event] = {"count": len(matches)}
            if event in ("build_chunk", "wall_shape", "rebuild"):
                result[event].update(total_ms=round(sum(durations), 3), ms=quant(durations))
            if event in ("snapshot_send", "snapshot_receive"):
                result[event].update(variant_bytes=sum(r[8].get("variant_bytes", 0) for r in matches),
                                     changes=sum(r[8].get("changes", 0) for r in matches))
            if event == "snapshot_data_ready":
                flags = collections.Counter(r[8].get("changes", 0) for r in matches)
                result[event]["change_flags"] = dict(flags)
        world = [r for r in items if r[0] == "world_frame"]
        result["max_heavy_per_world_frame"] = max(
            (r[8].get("loaded", 0) + r[8].get("wall_rebuilt", 0) for r in world), default=0)
        return result

    first = next((r for r in events if r[0] == "brush_commit_apply"), None)
    last = next((r for r in reversed(events) if r[0] == "brush_commit_apply"), None)
    before_miss = [r for r in events if r[0] == "frame" and r[2] <= miss["us"]]
    out[name] = {
        "revision": header.get("revision"), "overwritten": header.get("overwritten"),
        "seed": sorted({r[7] for r in events if r[7]}),
        "finish": base.get("finish"), "initial_hit": base.get("initial_hit"),
        "first_physical_miss": miss, "publication_match": base.get("publication_match"),
        "stress_frames": base.get("stress_1_to_14s"), "entry_first_30s": base.get("entry_first_30s"),
        "max_frame_before_first_miss_ms": round(max(((r[2]-r[1])/1000 for r in before_miss), default=0), 3),
        "all_level_events": event_stats(events), "stress_events": event_stats(stress),
        "first_brush": first[8] if first else None, "last_brush": last[8] if last else None,
    }

(root / "summary.json").write_text(json.dumps(out, ensure_ascii=False, indent=2), encoding="utf-8")

def read_rows(name):
    with (root / name).open(encoding="utf-8-sig") as f:
        next(f)
        return [json.loads(line) for line in f if line.strip()]


def keys(rows, event, fields):
    return {tuple(r[8].get(k) for k in fields) for r in rows if r[0] == event}


audit = {}
for run in ("01-off", "01-on", "02-on", "02-off", "03-off", "03-on"):
    h = read_rows(f"s3-{run}-host.jsonl")
    c = read_rows(f"s3-{run}-client.jsonl")
    hc = keys(h, "brush_commit_apply", ("peer", "request_id", "op_id"))
    cc = keys(c, "brush_commit_apply", ("peer", "request_id", "op_id"))
    ss = keys(h, "snapshot_send", ("x", "z", "version"))
    sr = keys(c, "snapshot_receive", ("x", "z", "version"))
    audit[run] = {"host_commits": len(hc), "client_commits": len(cc),
                  "commits_missing_at_client": sorted(hc - cc),
                  "commits_only_at_client": sorted(cc - hc),
                  "unique_snapshots_sent": len(ss), "unique_snapshots_received": len(sr),
                  "snapshots_missing_at_client": sorted(ss - sr),
                  "snapshots_only_at_client": sorted(sr - ss)}
(root / "pair_audit.json").write_text(json.dumps(audit, ensure_ascii=False, indent=2), encoding="utf-8")
