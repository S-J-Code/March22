"""Run a host and client on localhost and retain per-frame NPC measurements."""

import argparse
from collections import defaultdict
import json
import math
import os
from pathlib import Path
import subprocess
import time


ROOT = Path(__file__).resolve().parents[1]


def summarize(trace):
    groups = defaultdict(list)
    for row in trace["rows"]:
        record = dict(zip(trace["columns"], row, strict=True))
        # ENet and the two frame loops can straddle the nominal 2 s boundary.
        # Attribute every frame that created NPCs to activation on that peer.
        if record["spawn_calls"] > 0:
            record["phase"] = "spawn"
        groups[record["phase"]].append(record)
    summary = {}
    for phase, records in groups.items():
        report = {"frames": len(records)}
        for key in trace["columns"][2:]:
            values = sorted(record[key] for record in records)
            report[key] = {
                "p50": values[math.ceil(len(values) * 0.50) - 1],
                "p95": values[math.ceil(len(values) * 0.95) - 1],
                "p99": values[math.ceil(len(values) * 0.99) - 1],
                "max": values[-1],
                "sum": sum(values),
            }
        report["long_frames"] = sum(row["frame_us"] >= 25_000 for row in records)
        report["worst_frame"] = max(records, key=lambda row: row["frame_us"])
        summary[phase] = report
    return summary


def run_pair(args, folder, count, port):
    folder.mkdir()
    processes = []
    logs = []
    roles = ("host", "client")
    try:
        for role in roles:
            profile = folder / role
            profile.mkdir()
            env = {**os.environ, "APPDATA": str(profile), "LOCALAPPDATA": str(profile)}
            log = (folder / f"{role}.log").open("wb")
            logs.append(log)
            launch = [args.godot, "--path", str(ROOT)]
            if args.visible:
                launch += ["--resolution", "640x360", "--position",
                           "30,50" if role == "host" else "700,50", "--disable-vsync"]
            else:
                launch += ["--headless"]
            launch += ["res://tests/npc_lan_perf.tscn", "--", role, str(port), str(count),
                       str(folder / f"{role}.json"), args.spawn_mode,
                       f"--mine-s0={folder / (role + '-trace.jsonl')}"]
            processes.append(subprocess.Popen(launch, cwd=ROOT, env=env, stdout=log,
                                              stderr=subprocess.STDOUT))
            if role == "host":
                time.sleep(0.8)
        statuses = [process.wait(timeout=40) for process in processes]
        failing = [role for role, status in zip(roles, statuses, strict=True) if status != 0]
        for role in roles:
            log = (folder / f"{role}.log").read_text(encoding="utf-8", errors="replace")
            if "SCRIPT ERROR:" in log or "ERROR:" in log:
                failing.append(role)
        if failing:
            raise RuntimeError(f"NPC probe failed for {', '.join(sorted(set(failing)))}. See {folder}")
        result = {}
        for role in roles:
            trace = json.loads((folder / f"{role}.json").read_text(encoding="utf-8"))
            result[role] = {
                "transitions": trace["transitions"],
                "client_noise_received": trace["client_noise_received"],
                "phases": summarize(trace),
            }
        return result
    finally:
        for process in processes:
            if process.poll() is None:
                process.kill()
                process.wait()
        for log in logs:
            log.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True, help="Path to Godot's console executable")
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--counts", nargs="+", type=int, default=[0, 8, 24])
    parser.add_argument("--repeats", type=int, default=3)
    parser.add_argument("--port", type=int, default=38920)
    parser.add_argument("--visible", action="store_true")
    parser.add_argument("--spawn-mode",
                        choices=("burst", "stagger", "hidden", "warm", "warm-stagger"), default="burst")
    args = parser.parse_args()
    output = args.out.resolve()
    output.mkdir(parents=True)
    summary = {"visible": args.visible, "runs": []}
    for repeat in range(1, args.repeats + 1):
        for count in args.counts:
            label = f"n{count}-r{repeat}"
            print(label, flush=True)
            roles = run_pair(args, output / label, count, args.port)
            summary["runs"].append({"count": count, "repeat": repeat, "roles": roles})
            (output / "summary.json").write_text(json.dumps(summary, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
