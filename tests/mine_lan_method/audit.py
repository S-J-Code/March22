"""Compact correctness and stage audit of an analyzed graphical series."""
import collections
import json
from pathlib import Path
import sys

from analyze import lines, stats


def audit(root):
    result = {}
    for folder in sorted(root.iterdir()):
        if not folder.is_dir() or not (folder / "relay.jsonl").exists():
            continue
        roles = {}
        hashes = {}
        for role in ("host", "client"):
            events = lines(folder / (role + ".events.jsonl"))
            with (folder / (role + ".s0.jsonl")).open(encoding="utf-8-sig") as stream:
                header = json.loads(next(stream))
                rows = [json.loads(s) for s in stream if s.strip()]
            ready = next(e["us"] for e in events if e["event"] == "ready")
            starts = [e["us"] for e in events if e["event"] == "action_start" and e["action"] != "quit"]
            ends = [e["us"] for e in events if e["event"] == "action_end"]
            lo, hi = min(starts, default=ready), max(ends, default=ready)
            warm = [r for r in rows if lo <= r[1] < hi]
            commits = [e for e in events if e["event"] == "commit"]
            unique = {e["op_id"]: e for e in commits}
            hashes[role] = [(e["x"], e["z"], e.get("version"), e.get("checksum"))
                            for e in events if e["event"] == "final_hash"]
            stages = {}
            for name in ("generate", "build_chunk", "apply_brush", "snapshot_hash", "snapshot_copy",
                         "snapshot_validate", "snapshot_verify_hash", "snapshot_apply_data",
                         "snapshot_measure_serialize", "brush_rpc_serialize"):
                spans = [r for r in warm if r[0] == name]
                stages[name] = stats([(r[2] - r[1]) / 1000 for r in spans])
            counts = collections.Counter(r[0] for r in warm)
            request_times = {}
            host_service = []
            for r in sorted(rows, key=lambda item: item[1]):
                fields = r[8]
                key = (fields.get("peer"), fields.get("request_id"))
                if r[0] == "host_brush_request":
                    request_times[key] = r[1]
                elif r[0] == "brush_commit_send" and key in request_times:
                    host_service.append((r[1] - request_times.pop(key)) / 1000)
            peaks = []
            for frame in sorted((r for r in warm if r[0] == "frame"),
                                key=lambda r: r[2] - r[1], reverse=True)[:5]:
                overlap = collections.Counter(r[0] for r in warm if r[0] not in ("frame", "world_frame")
                    and r[1] < frame[2] and r[2] >= frame[1])
                peaks.append({"start_us": frame[1], "duration_ms": (frame[2] - frame[1]) / 1000,
                              "events": dict(overlap)})
            rpc = collections.defaultdict(lambda: {"messages": 0, "variant_bytes": 0})
            for r in warm:
                if r[0] == "brush_rpc_serialize":
                    item = rpc[r[8].get("type", "unknown")]
                    item["messages"] += 1
                    item["variant_bytes"] += r[8].get("variant_bytes", 0)
            roles[role] = {
                "trace_overwritten": header.get("overwritten"),
                "pending_at_quit": events[-1].get("pending"),
                "input_presses": sum(e["event"] == "input_press" for e in events),
                "commit_signals": len(commits), "unique_ops": len(unique),
                "unique_rock": sum(e.get("rock") or 0 for e in unique.values()),
                "rejects": dict(collections.Counter(e.get("reason") for e in events if e["event"] == "reject")),
                "host_request_to_commit_send_ms": stats(host_service),
                "peer_left_us": [e["us"] for e in events if e["event"] == "peer_left"],
                "warm_stages_wall_ms": stages, "warm_brush_rpc": dict(rpc),
                "warm_frame_peaks": peaks,
                "warm_counts": {k: counts[k] for k in ("brush_request_send", "host_brush_request",
                    "brush_commit_send", "brush_commit_apply", "snapshot_send", "snapshot_receive",
                    "snapshot_apply_data", "wall_mesh", "wall_shape", "wall_discard", "unload")},
                "snapshot_change_flags": dict(collections.Counter(str(r[8].get("changes"))
                    for r in warm if r[0] == "snapshot_apply_data")),
                "hashes": hashes[role],
            }
        result[folder.name] = {"hashes_equal": hashes["host"] == hashes["client"],
                               "hash_comparison_count": len(hashes["host"]), **roles}
    return result


if __name__ == "__main__":
    Path(sys.argv[2]).write_text(json.dumps(audit(Path(sys.argv[1])), ensure_ascii=False, indent=2),
                                 encoding="utf8")
