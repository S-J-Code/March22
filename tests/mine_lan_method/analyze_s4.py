"""Analyze S4 traces and approximate thread CPU over locally synchronized spans."""
import argparse
import bisect
import collections
import json
from pathlib import Path
import statistics

from analyze import lines, stats


def interp(times, values, t):
    i = bisect.bisect_left(times, t)
    if i == 0:
        return values[0]
    if i == len(times):
        return values[-1]
    if times[i] == times[i - 1]:
        return values[i]
    f = (t - times[i - 1]) / (times[i] - times[i - 1])
    return values[i - 1] + f * (values[i] - values[i - 1])


class Clocks:
    def __init__(self, samples, role, events):
        self.offset = statistics.median(e["epoch_us"] - e["us"] for e in events
                                        if e["event"] == "clock")
        threads = collections.defaultdict(list)
        created = {}
        for sample in samples:
            for t in sample.get(role, []):
                key = (t["tid"], t["created"])
                created[key] = t["created"]
                threads[key].append((sample["epoch_ns"] / 1000, t["cpu_ms"]))
        self.main = min(created, key=lambda k: created[k])
        self.data = {k: ([p[0] for p in v], [p[1] for p in v]) for k, v in threads.items()}
        start = next((e for e in events if e["event"] == "calibration_start"), None)
        end = next((e for e in events if e["event"] == "calibration_end"), None)
        self.workers = set()
        self.calibration = {}
        if start and end:
            scores = sorted(((self.thread_cpu(k, start["epoch_us"], end["epoch_us"]), k)
                             for k in self.data if k != self.main), reverse=True)
            count = start["expected_workers"]
            self.workers = {k for score, k in scores[:count] if score >= 30}
            self.calibration = {"expected": count, "identified": len(self.workers),
                "lowest_selected_ms": round(min((s for s, k in scores if k in self.workers), default=0), 2),
                "next_ms": round(max((s for s, k in scores if k not in self.workers), default=0), 2)}

    def thread_cpu(self, key, lo, hi):
        times, values = self.data[key]
        if hi <= lo or hi < times[0] or lo > times[-1]:
            return 0.0
        return max(0, interp(times, values, hi) - interp(times, values, lo))

    def pool_cpu(self, lo, hi):
        return sum(self.thread_cpu(k, lo + self.offset, hi + self.offset) for k in self.workers)

    def cpu(self, lo, hi, main=True):
        if hi <= lo:
            return 0.0
        lo, hi = lo + self.offset, hi + self.offset
        total = 0.0
        for key, (times, values) in self.data.items():
            if (key == self.main) != main or hi < times[0] or lo > times[-1]:
                continue
            total += max(0, interp(times, values, hi) - interp(times, values, lo))
        if main:
            total = min(total, (hi - lo) / 1000)
        return total


def role_report(folder, role, samples):
    events = lines(folder / (role + ".events.jsonl"))
    with (folder / (role + ".s0.jsonl")).open(encoding="utf-8-sig") as stream:
        header = json.loads(next(stream))
        rows = [json.loads(s) for s in stream if s.strip()]
    clocks = Clocks(samples, role, events)
    lo = min(e["us"] for e in events if e["event"] == "action_start" and e["action"] == "site")
    hi = max(e["us"] for e in events if e["event"] == "action_end")
    warm = [r for r in rows if lo <= r[1] and r[2] <= hi]
    builds = [r for r in warm if r[0] == "build_chunk"]
    meshes = [r for r in warm if r[0] == "array_mesh_build_chunk"]
    rebuilds = [r for r in warm if r[0] == "rebuild"]
    jobs = [e for e in events if e["event"] == "observed_job"
            and lo <= e["start_us"] < e["end_us"] <= hi]
    build_wall = sum((r[2] - r[1]) / 1000 for r in builds)
    build_cpu = sum(clocks.cpu(r[1], r[2]) for r in builds)
    sync_meshes = [m for m in meshes if any(b[1] <= m[1] and m[2] <= b[2] for b in builds)]
    mesh_wall = sum((r[2] - r[1]) / 1000 for r in sync_meshes)
    mesh_cpu = sum(clocks.cpu(r[1], r[2]) for r in sync_meshes)
    rebuild_wall = sum((r[2] - r[1]) / 1000 for r in rebuilds)
    rebuild_cpu = sum(clocks.cpu(r[1], r[2]) for r in rebuilds)
    # build_chunk includes publish_mesh on the synchronous path.
    job_wall = sum((e["end_us"] - e["start_us"]) / 1000 for e in jobs)
    job_pool = sum(clocks.pool_cpu(e["start_us"], e["end_us"]) for e in jobs)
    commits = [e for e in events if e["event"] == "commit"]
    unique = {e["op_id"]: e for e in commits}
    miss = next((e for e in events if e["event"] == "first_physical_miss"), None)
    press = next((e for e in events if e["event"] == "input_press"), None)
    commit = commits[0] if commits else None
    prior_commits = [e for e in commits if miss and e["us"] <= miss["us"]]
    prior_presses = [e for e in events if e["event"] == "input_press" and miss and e["us"] <= miss["us"]]
    last_commit = prior_commits[-1] if prior_commits else None
    initial_ray = next((e for e in events if e["event"] == "ray_transition"), None)
    return {
        "trace_overwritten": header.get("overwritten"),
        "unique_ops": len(unique), "commit_signals": len(commits),
        "rock": sum(e.get("rock") or 0 for e in unique.values()),
        "presses": sum(e["event"] == "input_press" for e in events),
        "hashes": [(e["x"], e["z"], e.get("version"), e.get("checksum"))
                   for e in events if e["event"] == "final_hash"],
        "initial_ray": initial_ray, "first_miss": miss,
        "press_to_miss_ms": (miss["us"] - press["us"]) / 1000
            if miss and press and miss["us"] >= press["us"] else None,
        "commit_to_miss_ms": (miss["us"] - commit["us"]) / 1000 if miss and commit else None,
        "commit_to_miss_ticks": miss["tick"] - commit["tick"] if miss and commit else None,
        "last_commit_to_miss_ms": (miss["us"] - last_commit["us"]) / 1000 if last_commit else None,
        "last_commit_to_miss_ticks": miss["tick"] - last_commit["tick"] if last_commit else None,
        "commits_before_miss": len(prior_commits),
        "presses_before_miss": len(prior_presses),
        "sync_builds": len(builds), "worker_jobs_observed": len(jobs),
        "worker_jobs_complete": sum(r[0] == "wall_job_complete" for r in warm),
        "worker_discard": sum(r[0] == "wall_job_discard" for r in warm),
        "worker_fallback": sum(r[0] == "wall_job_fallback" for r in warm),
        "sync_build_wall_ms": round(build_wall, 3),
        "sync_compute_wall_ms_est": round(build_wall - mesh_wall, 3),
        "sync_compute_main_cpu_ms_est": round(max(0, build_cpu - mesh_cpu), 3),
        "worker_compute_wall_ms": round(job_wall, 3),
        "worker_window_pool_cpu_ms_est": round(job_pool, 3),
        "pool_calibration": clocks.calibration,
        "publication_wall_ms_est": round(rebuild_wall - build_wall + mesh_wall, 3),
        "publication_main_cpu_ms_est": round(max(0, rebuild_cpu - build_cpu + mesh_cpu), 3),
        "rebuilds": len(rebuilds),
        "wall_discard": sum(r[0] == "wall_discard" for r in warm),
        "queue_max": max((r[8].get("wall_queue", 0) for r in warm if r[0] == "world_frame"), default=0),
        "main_cpu_warm_ms_est": round(clocks.cpu(lo, hi), 3),
        "nonmain_cpu_warm_ms_est": round(clocks.cpu(lo, hi, False), 3),
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    result = {}
    for folder in sorted(args.root.iterdir()):
        if not folder.is_dir() or not (folder / "threads.jsonl").exists():
            continue
        samples = lines(folder / "threads.jsonl")
        rtt = lines(folder / "rtt.jsonl")
        relay = lines(folder / "relay.jsonl")
        cpu = lines(folder / "cpu.jsonl")
        roles = {r: role_report(folder, r, samples) for r in ("host", "client")}
        result[folder.name] = {
            "rtt_echo_ms": stats([r["rtt_ms"] for r in rtt]),
            "enet_delay_ms": stats([r["delay_ms"] for r in relay if r["kind"] == "enet"]),
            "process_cpu_ms": {role: max((s[role] for s in cpu if s.get(role) is not None), default=0)
                               for role in ("host", "client")},
            "hashes_match": roles["host"]["hashes"] == roles["client"]["hashes"],
            **roles,
        }
    args.out.write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf8")


if __name__ == "__main__":
    main()
