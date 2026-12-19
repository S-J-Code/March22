"""Run counterbalanced S4 pairs from one PCK."""
import argparse
import asyncio
import ctypes
import hashlib
import json
from pathlib import Path
import subprocess

from run import fingerprint, run_case, write, HERE, ROOT
from winthreads import sample_threads


def sha(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def events(path):
    return [json.loads(line) for line in path.read_text(encoding="utf8").splitlines() if line]


def check(folder, enabled):
    roles = {r: events(folder / (r + ".events.jsonl")) for r in ("host", "client")}
    hashes = {}
    warnings = []
    for role, rows in roles.items():
        boot = next(e for e in rows if e["event"] == "boot")
        if not boot["s3"] or boot["s4"] != enabled:
            warnings.append(role + ": wrong flags")
        hashes[role] = [(e["x"], e["z"], e.get("version"), e.get("checksum"))
                        for e in rows if e["event"] == "final_hash"]
        if rows[-1].get("pending"):
            warnings.append(role + ": pending request")
        last_action = max((e["us"] for e in rows if e["event"] == "action_end"), default=0)
        if any(e["event"] == "peer_left" and e["us"] < last_action - 500000
               for e in rows):
            warnings.append(role + ": peer left during scenario")
        errors = (folder / (role + ".stderr.log")).read_text(encoding="utf8", errors="replace")
        if "SCRIPT ERROR:" in errors or "\nERROR:" in errors:
            warnings.append(role + ": Godot errors")
    if not hashes["host"] or hashes["host"] != hashes["client"]:
        warnings.append("target hashes differ or missing")
    thread_file = folder / "threads.jsonl"
    if not thread_file.exists() or thread_file.stat().st_size == 0:
        warnings.append("missing thread samples")
    return warnings


async def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", required=True)
    parser.add_argument("--pack", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--pairs", type=int, default=3, choices=(1, 2, 3))
    parser.add_argument("--scenario", action="append", choices=("L3", "physical"))
    args = parser.parse_args()
    out, pack = args.out.resolve(), args.pack.resolve()
    out.mkdir(parents=True, exist_ok=False)
    scenarios = args.scenario or ["L3", "physical"]
    write(out / "manifest.json", {"git_head": subprocess.check_output(
        ["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
        "source_sha256": fingerprint(), "fixture_sha256": sha(HERE / "slot_1.json"),
        "pack_sha256": sha(pack), "pack": str(pack), "godot": args.godot, "seed": 424242,
        "s3": True, "delay_ms_each_way": 30, "pairs": args.pairs, "scenarios": scenarios,
        "renderer": "forward_plus", "rendering_driver": "vulkan", "resolution": [800, 600], "max_fps": 60,
        "vsync": False, "thread_sample_interval_ms": 20,
        "startup_timeout": "host temporarily extended, restored before input"})
    results = {}
    for pair in range(1, args.pairs + 1):
        for scenario in scenarios:
            for enabled in ((False, True) if pair % 2 else (True, False)):
                name = f"{scenario}-{pair:02d}-{'on' if enabled else 'off'}"
                folder = out / name
                print("Starting", name, flush=True)
                await run_case(args.godot, folder, scenario, 30, pack=pack,
                               s4=enabled, thread_sampler=sample_threads)
                results[name] = check(folder, enabled)
                write(out / "validation.json", results)
                print("Completed", name, results[name], flush=True)


if __name__ == "__main__":
    winmm = ctypes.windll.winmm
    active = winmm.timeBeginPeriod(1) == 0
    try:
        asyncio.run(main())
    finally:
        if active:
            winmm.timeEndPeriod(1)
