"""Summarize S0 intervals without double-counting; keep profiler timings separate."""
import argparse
import collections
import json
from pathlib import Path
import statistics


def read(path):
    return [json.loads(s) for s in path.read_text(encoding="utf8").splitlines()] if path.exists() else []


def category(name):
    if name == "generate": return "generation"
    if name == "replay_deltas": return "delta_replay"
    if name in ("load", "cache_miss"): return "load_other"
    if name in ("wall_shape", "floor_shape"): return "shape_publication"
    if name.startswith("array_mesh_build"): return "mesh_resource_upload"
    if name in ("build_chunk", "build_floor_mesh", "build_liquid_mesh"): return "mesh_build"
    if name in ("rebuild", "rebuild_liquid", "liquid_fx", "wall_liquid_map",
                "multimesh", "lights", "spawn_enemies"): return "scene_publication_other"
    if name.startswith("snapshot_") or name.startswith("brush_rpc"): return "snapshot_network_work"
    return None


def split(frame, spans):
    lo, hi = frame[1:3]
    intervals = [(max(lo, r[1]), min(hi, r[2]), r) for r in spans
                 if category(r[0]) and r[2] > lo and r[1] < hi and r[2] > r[1]]
    edges = sorted({lo, hi, *(x for a, b, _ in intervals for x in (a, b))})
    result = collections.Counter()
    for a, b in zip(edges, edges[1:]):
        active = [r for l, h, r in intervals if l <= a and h >= b]
        chosen = min(active, key=lambda r: r[2] - r[1]) if active else None
        result[category(chosen[0]) if chosen else "unattributed"] += b - a
    return {k: round(v / 1000, 3) for k, v in result.items()}


def profiled(rows, frame_number):
    signatures = {r["data"][1]: r["data"][0] for r in rows if r["kind"] == "servers:function_signature"}
    frames = [r["data"] for r in rows if r["kind"] == "servers:profile_frame" and r["data"][0] == frame_number]
    if not frames: return None
    d = frames[0]
    idx = 7
    for _ in range(d[6]):
        idx += 2 + d[idx + 1]
    funcs = [{"name": signatures.get(d[j], str(d[j])), "calls": d[j+1],
              "self_ms": round(d[j+2]*1000, 3), "total_ms": round(d[j+3]*1000, 3)}
             for j in range(idx+1, idx+1+d[idx], 5)]
    return {"frame_ms": round(d[1]*1000, 3), "process_ms": round(d[2]*1000, 3),
            "physics_ms": round(d[3]*1000, 3), "script_ms": round(d[5]*1000, 3),
            "top_self": sorted(funcs, key=lambda f: -f["self_ms"])[:15],
            "node_add_child": [f for f in funcs if "Node.add_child" in f["name"]],
            "network_calls": sorted([f for f in funcs if "/networking/" in f["name"] or
                any(n in f["name"] for n in ("MultiplayerAPI.poll", "ENetMultiplayerPeer", "ENetConnection"))],
                key=lambda f: -f["self_ms"])[:15],
            "network_self_ms_above_threshold": round(sum(f["self_ms"] for f in funcs
                if "/networking/" in f["name"]), 3)}


def thread_window(rows, boot, frame, role):
    offset = boot["epoch_us"] - boot["ticks_us"]
    lo, hi = (offset + frame[1])*1000, (offset + frame[2])*1000
    points = [r for r in rows if lo <= r["epoch_ns"] <= hi and r.get(role)]
    if len(points) < 2: return None
    # The initial OS thread has the earliest creation timestamp.
    tid = min(points[0][role], key=lambda t: t["created"])["tid"]
    def clocks(r):
        ts = r[role]
        main = next((t["cpu_ms"] for t in ts if t["tid"] == tid), None)
        return main, sum(t["cpu_ms"] for t in ts)
    first, last = clocks(points[0]), clocks(points[-1])
    return {"sampled_wall_ms": round((points[-1]["epoch_ns"]-points[0]["epoch_ns"])/1e6, 2),
            "main_cpu_ms": round(last[0]-first[0], 2) if first[0] is not None and last[0] is not None else None,
            "all_threads_cpu_ms": round(last[1]-first[1], 2), "main_tid": tid,
            "coverage_ms": round(((points[0]["epoch_ns"]-lo)+(hi-points[-1]["epoch_ns"]))/1e6, 2)}


def phase_window(rows, frame):
    lo, hi = frame[1:3]
    totals = collections.Counter()
    for a, b in zip(rows, rows[1:]):
        start, end = max(lo, a[1]), min(hi, b[1])
        if end > start:
            totals[a[0] + "_to_next"] += end - start
    covered = sum(totals.values())
    totals["outside_markers"] += max(0, hi-lo-covered)
    return {k: round(v/1000, 3) for k,v in totals.items()}


def draw_window(rows, frame, threads, boot, role):
    candidates = [(max(frame[1], a[1]), min(frame[2], b[1]))
                  for a,b in zip(rows, rows[1:]) if a[0] == "pre_draw" and b[0] == "post_draw"
                  and b[1] > frame[1] and a[1] < frame[2]]
    if not candidates: return None
    lo, hi = max(candidates, key=lambda x: x[1]-x[0])
    return {"wall_ms": round((hi-lo)/1000, 3),
            "thread_cpu": thread_window(threads, boot, ["draw", lo, hi], role) if threads else None}


def analyze(folder):
    result = {"case": folder.name, "result": json.loads((folder/"result.json").read_text()),
              "rtt_median_ms": None, "roles": {}}
    rtt = [r["rtt_ms"] for r in read(folder/"rtt.jsonl")]
    if rtt: result["rtt_median_ms"] = round(statistics.median(rtt), 2)
    threads = read(folder/"threads.jsonl")
    for role in ("host", "client"):
        trace = read(folder/(role+".s0.jsonl"))
        if not trace: continue
        header, spans = trace[0], trace[1:]
        events = read(folder/(role+".events.jsonl"))
        boot = json.loads((folder/(role+".boot.json")).read_text(encoding="utf8"))
        prof = read(folder/(role+".profile.jsonl"))
        phases = read(folder/(role+".phases.jsonl"))
        frames = [r for r in spans if r[0] == "frame"]
        start_event = next((e for e in events if e["event"] == "host_load_start" or
                            (e["event"] == "network_status" and e.get("status") == "handshake_ok")), None)
        ready = next((e for e in events if e["event"] == "ready"), None)
        end = ready["us"] if ready else (events[-1]["us"] if events else float("inf"))
        entry = [r for r in frames if start_event and r[2] >= start_event["us"] and r[1] <= end]
        def detail(f):
            return {"s0_frame": f[3], "start_us": f[1], "end_us": f[2],
                "wall_ms": round((f[2]-f[1])/1000, 3), "physics_steps": f[8].get("physics_steps"),
                "exclusive_s0_ms": split(f, spans), "profiler": profiled(prof, f[3]-1),
                "phase_ms": phase_window(phases, f) if phases else None,
                "largest_draw": draw_window(phases, f, threads, boot, role) if phases else None,
                "thread_cpu": thread_window(threads, boot, f, role) if threads else None}
        maximum = lambda fs: max(fs, key=lambda r: r[2]-r[1]) if fs else None
        all_max, entry_max = maximum(frames), maximum(entry)
        result["roles"][role] = {"overwritten": header["overwritten"],
            "boot_scene_ms": {"load": round((boot["loaded_us"]-boot["load_start_us"])/1000, 2),
             "instantiate": round((boot["instantiated_us"]-boot["loaded_us"])/1000, 2),
             "add_child_ready": round((boot["added_us"]-boot["instantiated_us"])/1000, 2)},
            "ready": bool(ready), "entry_start_us": start_event["us"] if start_event else None,
            "ready_us": ready["us"] if ready else None,
            "all_max": detail(all_max) if all_max else None,
            "entry_max": detail(entry_max) if entry_max else None,
            "pre_ready_max": detail(maximum([r for r in entry if r[2] <= end]))
                if any(r[2] <= end for r in entry) else None,
            "event_counts": dict(collections.Counter(r[0] for r in spans))}
    return result


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("roots", nargs="+", type=Path)
    p.add_argument("--out", required=True, type=Path)
    a = p.parse_args()
    results = [analyze(d) for root in a.roots for d in sorted(root.glob("*-*")) if (d/"result.json").exists()]
    a.out.write_text(json.dumps(results, ensure_ascii=False, indent=2), encoding="utf8")
