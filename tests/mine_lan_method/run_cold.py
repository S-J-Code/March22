"""Cold-process L0, one pack and independent profiles. Windows / Godot 4.7."""
import argparse
import asyncio
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import time

from relay import Relay, rtt_probe
from run import HERE, cpu_ms, sample_cpu, fingerprint


def rows(path):
    if not path.exists():
        return []
    result = []
    for line in path.read_text(encoding="utf8").splitlines():
        try:
            result.append(json.loads(line))
        except json.JSONDecodeError:
            pass
    return result


async def case(exe, console, pack, folder, profile, threads=False, native=False, visibility_mode=None, staged=False):
    folder.mkdir(parents=True)
    processes, handles, tasks = {}, [], []
    stop = asyncio.Event()
    with (folder / "relay.jsonl").open("w", encoding="utf8") as rl, \
         (folder / "rtt.jsonl").open("w", encoding="utf8") as rt, \
         (folder / "cpu.jsonl").open("w", encoding="utf8") as cl:
        relay = Relay(30, rl)
        await relay.start()
        try:
            tasks.extend([asyncio.create_task(rtt_probe(rt, stop)),
                          asyncio.create_task(sample_cpu(processes, cl, stop))])
            if threads:
                from winthreads import sample_threads
                tasks.append(asyncio.create_task(sample_threads(processes, folder / "threads.jsonl", stop)))
            def launch(role, args, env):
                out = (folder / (role + ".stdout.log")).open("w", encoding="utf8")
                err = (folder / (role + ".stderr.log")).open("w", encoding="utf8")
                handles.extend([out, err])
                processes[role] = subprocess.Popen(args, cwd=folder, env=env,
                                                    stdout=out, stderr=err)

            if profile:
                minimal = folder / "receiver-project"
                minimal.mkdir()
                (minimal / "project.godot").write_text("config_version=5\n", encoding="utf8")
                env = os.environ.copy()
                env["APPDATA"] = str(folder / "receiver-appdata")
                launch("receiver", [console, "--headless", "--path", str(minimal),
                    "--script", str(HERE / "cold_profiler.gd"), "--", str(folder),
                    "native" if native else "script"], env)
                deadline = time.monotonic() + 15
                while not (folder / "profiler.ready").exists():
                    if processes["receiver"].poll() is not None or time.monotonic() > deadline:
                        raise RuntimeError("Profiler receiver failed to start")
                    await asyncio.sleep(.1)

            def game(role):
                app = folder / ("profile-" + role)
                saves = app / "Godot/app_userdata/March22/saves"
                saves.mkdir(parents=True)
                shutil.copy2(HERE / "slot_1.json", saves / "slot_1.json")
                env = os.environ.copy()
                env["APPDATA"] = str(app)
                env["MARCH22_NETWORK_INSTANCE_ID"] = "luna-cold-" + role
                boot = "visibility_boot.gd" if visibility_mode else "cold_boot.gd"
                args = [exe, "--main-pack", str(pack), "--script",
                    "res://tests/mine_lan_method/" + boot,
                    "--rendering-method", "forward_plus", "--rendering-driver", "vulkan", "--resolution", "800x600",
                    "--disable-vsync", "--max-fps", "60", "--position",
                    "20,80" if role == "host" else "850,80"]
                if profile:
                    args += ["--remote-debug", "tcp://127.0.0.1:" +
                             ("26021" if role == "host" else "26022")]
                args += ["--", "--role=" + role, "--run-dir=" + str(folder),
                    "--mine-s0=" + str(folder / (role + ".s0.jsonl")),
                    "--mine-s0-revision=" + fingerprint(), "--mine-s0-seconds=120", "--mine-s3"]
                if visibility_mode == "B":
                    args.append("--mine-delay-show")
                if staged:
                    args.append("--mine-stage-show")
                launch(role, args, env)

            game("host")
            deadline = time.monotonic() + 20
            while not any(r.get("event") == "boot" for r in rows(folder / "host.events.jsonl")):
                if processes["host"].poll() is not None or time.monotonic() > deadline:
                    raise RuntimeError("Host failed before listen")
                await asyncio.sleep(.1)
            await asyncio.sleep(.5)
            game("client")
            started = time.monotonic()
            ready_at = None
            reason = "entry_timeout"
            while time.monotonic() - started < (90 if visibility_mode else 50):
                if any(processes[r].poll() is not None for r in ("host", "client")):
                    reason = "process_exit"
                    break
                events = [rows(folder / (r + ".events.jsonl")) for r in ("host", "client")]
                complete = (all((folder / (r + ".visible.post")).exists() for r in ("host", "client"))
                            if visibility_mode else
                            all(any(e.get("event") == "ready" for e in es) for es in events))
                if complete:
                    if ready_at is None:
                        ready_at = time.monotonic()
                    if time.monotonic() - ready_at > 3:
                        reason = "visible_plus_3s" if visibility_mode else "ready_plus_3s"
                        break
                if any(any(e.get("event") == "peer_left" for e in es) or
                       (any(e.get("event") == "cold_observer" for e in es) and
                        any(e.get("event") == "session_ended" and
                            e.get("us", 0) > next(x["us"] for x in es if x.get("event") == "cold_observer")
                            for e in es)) for es in events):
                    reason = "disconnected"
                    break
                await asyncio.sleep(.2)
            (folder / "stop").touch()
            for _ in range(200):
                if all(processes[r].poll() is not None for r in ("host", "client")):
                    break
                await asyncio.sleep(.1)
            (folder / "result.json").write_text(json.dumps({"stop_reason": reason,
                "profile": profile, "visibility_mode": visibility_mode, "exit_codes": {r: processes[r].poll()
                 for r in ("host", "client")}}), encoding="utf8")
        finally:
            (folder / "stop").touch()
            if profile:
                await asyncio.sleep(.5)
                (folder / "profiler.stop").touch()
            for p in processes.values():
                try:
                    p.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    p.terminate()
                    p.wait(timeout=10)
            stop.set()
            await asyncio.gather(*tasks, return_exceptions=True)
            relay.close()
            await asyncio.sleep(.1)
            for h in handles:
                h.close()


async def main():
    p = argparse.ArgumentParser()
    for name in ("exe", "console", "pack", "out"):
        p.add_argument("--" + name, required=True, type=Path)
    p.add_argument("--modes", default="control,profile,profile,control,profile")
    p.add_argument("--threads", action="store_true")
    p.add_argument("--native", action="store_true")
    p.add_argument("--staged-ab", action="store_true")
    a = p.parse_args()
    a.out.mkdir(parents=True, exist_ok=True)
    manifest = {"source_fingerprint": fingerprint(), "pck_sha256": hashlib.sha256(a.pack.read_bytes()).hexdigest(),
        "pack": str(a.pack), "save_sha256": hashlib.sha256((HERE / "slot_1.json").read_bytes()).hexdigest(),
        "protocol": 42, "seed": 424242, "flags": ["--mine-s3"], "delay_ms_each_way": 30,
        "renderer": "forward_plus", "rendering_driver": "vulkan", "resolution": "800x600", "max_fps": 60,
        "timeout": "stock ENet", "cache": "fresh processes and user profiles; OS/GPU caches not cleared",
        "scenario": "L0, load then idle 3s, no input", "native_call_profiler": a.native,
        "thread_sampler": a.threads}
    (a.out / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf8")
    for i, mode in enumerate(a.modes.split(","), 1):
        print("Starting", i, mode, flush=True)
        await case(str(a.exe), str(a.console), a.pack, a.out / f"{i:02d}-{mode}", mode == "profile", a.threads, a.native,
                   staged=a.staged_ab and i == 2)
        print("Finished", i, flush=True)


if __name__ == "__main__":
    asyncio.run(main())
