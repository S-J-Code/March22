"""Compare initial chunk sync using the existing 30 ms relay fixture."""
import argparse
import asyncio
from pathlib import Path

from run import run_case, write
from run_s4 import check, events, sha
from winthreads import sample_threads


async def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", required=True)
    parser.add_argument("--pack", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--pairs", type=int, default=1)
    parser.add_argument("--scenario", action="append", choices=("L0", "correction", "initial-repair", "stale-commit"))
    parser.add_argument("--include-conditional", action="store_true")
    args = parser.parse_args()
    root = args.out.resolve()
    root.mkdir(parents=True, exist_ok=False)
    pack = args.pack.resolve()
    write(root / "manifest.json", {"pack_sha256": sha(pack), "delay_ms_each_way": 30,
                                  "s3": True, "s4": False, "pairs": args.pairs})
    validation = {}
    for pair in range(1, args.pairs + 1):
        for scenario in args.scenario or ("L0", "initial-repair"):
            modes = [("off", ()), ("on", ("--mine-s5",))]
            if args.include_conditional:
                modes.append(("conditional", ("--mine-conditional-chunk",)))
            if scenario == "stale-commit":
                modes = [("conditional", ("--mine-conditional-chunk",))]
            for mode, flags in (modes if pair % 2 else reversed(modes)):
                name = f"{scenario}-{pair:02d}-{mode}"
                print("Starting", name, flush=True)
                folder = root / name
                await run_case(args.godot, folder, scenario, 30, pack=pack,
                               thread_sampler=sample_threads,
                               extra_game_args=flags)
                validation[name] = check(folder, False)
                for role in ("host", "client"):
                    boot = next(e for e in events(folder / f"{role}.events.jsonl") if e["event"] == "boot")
                    if boot["s5"] != (mode == "on") or boot["conditional"] != (mode == "conditional"):
                        validation[name].append(f"{role}: wrong chunk mode")
                if scenario == "stale-commit":
                    result = next((e for e in events(folder / "client.events.jsonl")
                                   if e["event"] == "stale_result"), {})
                    if not (result.get("accepted") is False and result.get("preserved")
                            and result.get("changed_since_snapshot") and result.get("commit_advanced")):
                        validation[name].append(f"Stale reply regression: {result}")
                write(root / "validation.json", validation)
                print("Completed", name, validation[name], flush=True)
    if any(validation.values()):
        raise RuntimeError("A/B validation failed")


if __name__ == "__main__":
    asyncio.run(main())
