"""Measure Windows process CPU around isolated direct-call batches."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import time

from run import ROOT, cpu_ms, fingerprint

STAGES = {"empty": 200000, "hash": 100000, "snapshot": 50000, "validate": 100000,
          "apply_equal": 200000, "apply_copy": 200000, "serialize": 100000, "mesh": 300,
          "generate": 300, "brush": 3000}


def wait(path, process, timeout=120):
    end = time.monotonic() + timeout
    while not path.exists():
        error_log = path.parent / "stderr.log"
        if error_log.exists() and "SCRIPT ERROR:" in error_log.read_text(errors="replace"):
            raise RuntimeError(f"Godot script error: {error_log}")
        if process.poll() is not None:
            raise RuntimeError(f"Godot exited {process.returncode} before {path}")
        if time.monotonic() > end:
            raise TimeoutError(path)
        time.sleep(.02)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", required=True)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--stage", action="append", choices=STAGES)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=False)
    results = {}
    for stage, count in STAGES.items():
        if args.stage and stage not in args.stage:
            continue
        directory = (args.out / stage).resolve()
        directory.mkdir()
        env = os.environ.copy()
        env["APPDATA"] = str(directory / "profile")
        with (directory / "stdout.log").open("w") as stdout, (directory / "stderr.log").open("w") as stderr:
            process = subprocess.Popen([args.godot, "--headless", "--path", str(ROOT),
                "--script", "res://tests/mine_lan_method/micro.gd", "--", f"--dir={directory}",
                f"--stage={stage}", f"--iterations={count}"], env=env, stdout=stdout, stderr=stderr)
            try:
                wait(directory / "ready", process)
                start_cpu = cpu_ms(process)
                (directory / "start").touch()
                wait(directory / "done.json", process)
                end_cpu = cpu_ms(process)
                result = json.loads((directory / "done.json").read_text())
                result.update(process_cpu_ms=end_cpu-start_cpu,
                    cpu_us_per_call=(end_cpu-start_cpu)*1000/count)
                results[stage] = result
                (directory / "release").touch()
                process.wait(timeout=15)
            finally:
                if process.poll() is None:
                    process.terminate()
                    process.wait(timeout=10)
        print(stage, results[stage], flush=True)
    (args.out / "micro.json").write_text(json.dumps({"source_sha256": fingerprint(),
        "note": "Direct headless calls; CPU includes all process threads and barrier overhead.",
        "stages": results}, indent=2), encoding="utf8")


if __name__ == "__main__":
    main()
