"""Analyze local clocks independently. Usage: python analyze.py CASES_DIR OUTPUT.json"""
import collections
import json
import math
from pathlib import Path
import sys


def lines(path):
    return [json.loads(s) for s in path.read_text(encoding="utf-8-sig").splitlines() if s.strip()]


def stats(values):
    values = sorted(values)
    if not values:
        return {"n": 0}
    return {"n": len(values), "total": round(sum(values), 3), **{
        k: round(values[max(0, math.ceil(q * len(values)) - 1)], 3)
        for k, q in (("p50", .5), ("p95", .95), ("p99", .99), ("max", 1))}}


def role_report(folder, role):
    with (folder / (role + ".s0.jsonl")).open(encoding="utf-8-sig") as f:
        header = json.loads(next(f))
        rows = [json.loads(s) for s in f if s.strip()]
    rows.sort(key=lambda r: (r[1], r[2]))
    driver = lines(folder / (role + ".events.jsonl"))
    ready = next(e["us"] for e in driver if e["event"] == "ready")
    starts = [e["us"] for e in driver if e["event"] == "action_start" and e["action"] != "quit"]
    ends = [e["us"] for e in driver if e["event"] == "action_end"]
    first = min(starts, default=ready)
    last = max(ends, default=ready)
    stop = next(e["us"] for e in driver if e["event"] == "quit")
    windows = {"cold": (0, ready), "warm": (first, last), "drain": (last, stop)}
    phases = {}
    stage_names = ("load", "generate", "build_chunk", "rebuild", "wall_shape", "apply_brush",
        "host_brush_request", "brush_commit_apply", "snapshot_world", "snapshot_hash",
        "snapshot_copy", "snapshot_validate", "snapshot_verify_hash", "snapshot_apply_data",
        "snapshot_measure_serialize", "brush_rpc_serialize", "checksum_build")
    for phase, (lo, hi) in windows.items():
        selected = [r for r in rows if lo <= r[1] < hi]
        events = collections.defaultdict(list)
        for r in selected:
            events[r[0]].append(r)
        queue = {}
        for name in ("wall", "load", "liquid"):
            pending = {}
            ages = []
            for r in selected:
                coord = (r[8].get("x"), r[8].get("z"))
                if r[0] == name + "_enqueue":
                    pending.setdefault(coord, r[1])
                elif r[0] in (name + "_dequeue", name + "_discard", "unload"):
                    if coord in pending:
                        ages.append((r[1] - pending.pop(coord)) / 1000)
            queue[name] = {"residence_ms": stats(ages), "unmatched_enqueues": len(pending)}
        frames = [(r[2]-r[1])/1000 for r in events["frame"]]
        world = events["world_frame"]
        phases[phase] = {
            "stages_wall_ms": {n: stats([(r[2]-r[1])/1000 for r in events[n]]) for n in stage_names},
            "counts": {n: len(v) for n, v in events.items() if n not in ("frame", "world_frame")},
            "frame_ms_secondary": stats(frames), "queue": queue,
            "queue_max": {k: max((r[8].get(k, 0) for r in world), default=0)
                          for k in ("load_queue", "wall_queue", "liquid_queue", "brush_queue")},
            "snapshot_variant_bytes": {n: sum(r[8].get("variant_bytes", 0) for r in events[n])
                                       for n in ("snapshot_send", "snapshot_receive")},
            "brush_payload_variant_bytes": sum(r[8].get("variant_bytes", 0) for r in events["brush_rpc_serialize"]),
            "copies": sum(r[8].get("copies", 0) for n in ("snapshot_copy", "snapshot_apply_data") for r in events[n]),
            "copied_bytes": sum(r[8].get("copied_bytes", 0) for n in ("snapshot_copy", "snapshot_apply_data") for r in events[n]),
            "hashed_bytes": sum(r[8].get("hashed_bytes", 0) for n in ("snapshot_hash", "snapshot_verify_hash") for r in events[n]),
            "snapshot_change_flags": dict(collections.Counter(str(r[8].get("changes")) for r in events["snapshot_apply_data"]))
        }

    requests = {r[8].get("request_id"): r[1] for r in rows if r[0] == "brush_request_send"}
    commits = [r for r in rows if r[0] == "brush_commit_apply"]
    own = [r for r in commits if (r[8].get("peer") == 1 if role == "host" else r[8].get("peer") != 1)]
    request_ms = [(r[1] - requests[r[8]["request_id"]])/1000 for r in own
                  if r[8].get("request_id") in requests and r[1] >= requests[r[8]["request_id"]]]
    shape_index = collections.defaultdict(list)
    mesh_index = collections.defaultdict(list)
    for r in rows:
        key = (r[8].get("x"), r[8].get("z"), r[8].get("version"))
        if r[0] == "wall_shape":
            shape_index[key].append(r)
        elif r[0] == "wall_mesh":
            mesh_index[key].append(r)
    latencies = {"mesh_ms": [], "shape_ms": []}
    unmatched = collections.Counter()
    for r in commits:
        for coord, version in (r[8].get("versions") or {}).items():
            try:
                x, z = map(int, coord.split(","))
            except (ValueError, AttributeError):
                continue
            for label, index in (("mesh_ms", mesh_index), ("shape_ms", shape_index)):
                matches = [v for v in index[(x, z, version)] if v[2] >= r[1]]
                if matches:
                    latencies[label].append((min(v[2] for v in matches)-r[1])/1000)
                else:
                    unmatched[label] += 1
    ids = collections.Counter(str(e.get("op_id")) for e in driver if e["event"] == "commit")
    return {"header": header, "boot": driver[0], "phases": phases, "request_to_commit_ms": stats(request_ms),
        "commit_to_publication_ms": {k: stats(v) for k,v in latencies.items()},
        "publication_unmatched": dict(unmatched), "repeated_commit_signals": {k:v for k,v in ids.items() if v > 1},
        "driver_events": dict(collections.Counter(e["event"] for e in driver)),
        "reject_reasons": dict(collections.Counter(e.get("reason") for e in driver if e["event"] == "reject")),
        "hashes": [e for e in driver if e["event"] == "final_hash"],
        "physical_misses": [e for e in driver if e["event"] == "first_physical_miss"],
        "state": [e for e in driver if e["event"] in ("input_press", "post_commit_state", "action_end")]}


def analyze(folder):
    relay = lines(folder / "relay.jsonl")
    rtt = lines(folder / "rtt.jsonl")
    cpu = lines(folder / "cpu.jsonl")
    result = {"rtt_echo_ms": stats([r["rtt_ms"] for r in rtt]), "relay": {}, "cpu_process_ms": {}}
    for kind in ("enet", "probe"):
        for direction in ("up", "down"):
            values = [r for r in relay if r["kind"] == kind and r["direction"] == direction]
            result["relay"][kind + "_" + direction] = {"packets": len(values),
                "bytes": sum(r["bytes"] for r in values), "delay_ms": stats([r["delay_ms"] for r in values]),
                "max_depth": max((r["depth"] for r in values), default=0)}
    for role in ("host", "client"):
        values = [r[role] for r in cpu if r.get(role) is not None]
        result["cpu_process_ms"][role] = round(max(values)-min(values), 3) if values else None
        result[role] = role_report(folder, role)
    return result


if __name__ == "__main__":
    root = Path(sys.argv[1])
    result = {d.name: analyze(d) for d in sorted(root.iterdir()) if d.is_dir() and (d / "relay.jsonl").exists()}
    Path(sys.argv[2]).write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf8")
