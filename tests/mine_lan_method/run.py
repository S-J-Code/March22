"""Visible two-process LAN experiments. Windows, Godot 4.7.2, Python 3."""
import argparse
import asyncio
import ctypes
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import time

from relay import Relay, rtt_probe

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SCENARIOS = [("L0", 0), ("L0", 30), ("L3", 0), ("L3", 30),
             ("correction", 0), ("correction", 30), ("correction", 75)]
ALLOWED = SCENARIOS + [("physical", 30), ("L3different", 0), ("L3different", 30), ("NPC", 0)]


def write(path, value):
    temp = path.with_suffix(path.suffix + ".tmp")
    temp.write_text(json.dumps(value), encoding="utf8")
    temp.replace(path)


def fingerprint():
    digest = hashlib.sha256()
    for file in sorted([ROOT / "project.godot", *ROOT.glob("scripts/**/*.gd"), *ROOT.glob("data/**/*.json")]):
        digest.update(file.relative_to(ROOT).as_posix().encode())
        digest.update(file.read_bytes())
    return digest.hexdigest()


def cpu_ms(process):
    # Windows process user + kernel time, across all threads.
    from ctypes import wintypes
    fn = ctypes.windll.kernel32.GetProcessTimes
    fn.argtypes = [wintypes.HANDLE] + [ctypes.POINTER(wintypes.FILETIME)] * 4
    times = [wintypes.FILETIME() for _ in range(4)]
    if not fn(int(process._handle), *(ctypes.byref(t) for t in times)):
        return None
    ticks = lambda t: (t.dwHighDateTime << 32) | t.dwLowDateTime
    return (ticks(times[2]) + ticks(times[3])) / 10000


async def wait_file(path, processes, timeout=120):
    deadline = time.monotonic() + timeout
    while not path.exists():
        for p in processes:
            if p.poll() is not None:
                raise RuntimeError(f"Process exited {p.returncode} before {path.name}")
        if time.monotonic() > deadline:
            raise TimeoutError(str(path))
        await asyncio.sleep(.1)


async def sample_cpu(processes, log, stop):
    while not stop.is_set():
        log.write(json.dumps({"monotonic_ns": time.monotonic_ns(),
            **{role: cpu_ms(p) if p.poll() is None else None for role, p in processes.items()}}) + "\n")
        log.flush()
        await asyncio.sleep(.1)


async def run_case(exe, folder, scenario, delay, visible=True, pack=None, s4=False, thread_sampler=None,
                   extra_game_args=()):
    folder.mkdir(parents=True, exist_ok=False)
    processes = {}
    handles = []
    stop = asyncio.Event()
    tasks = []
    with (folder / "relay.jsonl").open("w", encoding="utf8") as relay_log, \
         (folder / "rtt.jsonl").open("w", encoding="utf8") as rtt_log, \
         (folder / "cpu.jsonl").open("w", encoding="utf8") as cpu_log:
        relay = Relay(delay, relay_log)
        await relay.start()
        try:
            tasks.append(asyncio.create_task(rtt_probe(rtt_log, stop)))
            tasks.append(asyncio.create_task(sample_cpu(processes, cpu_log, stop)))

            def launch(role):
                profile = folder / ("profile-" + role)
                save = profile / "Godot/app_userdata/March22/saves"
                save.mkdir(parents=True)
                shutil.copy2(HERE / "slot_1.json", save / "slot_1.json")
                env = os.environ.copy()
                env["APPDATA"] = str(profile)
                env["MARCH22_NETWORK_INSTANCE_ID"] = "luna-" + role
                trace = folder / (role + ".s0.jsonl")
                project_args = ["--main-pack", str(pack)] if pack else ["--path", str(ROOT)]
                args = [exe, *project_args, "--script", "res://tests/mine_lan_method/boot.gd",
                    "--rendering-method", "forward_plus", "--rendering-driver", "vulkan", "--resolution", "800x600",
                    "--disable-vsync", "--max-fps", "60", "--position",
                    "20,80" if role == "host" else "850,80"]
                if not visible:
                    args.append("--headless")
                args += ["--", f"--role={role}", f"--run-dir={folder}", f"--mine-s0={trace}",
                    "--mine-s0-revision=" + fingerprint(), "--mine-s3"]
                if s4:
                    args.append("--mine-s4")
                if thread_sampler:
                    args.append("--mine-s4-observe")
                if scenario == "NPC":
                    args.append("--mine-npc-observe")
                args.extend(extra_game_args)
                stdout = (folder / (role + ".stdout.log")).open("w", encoding="utf8")
                stderr = (folder / (role + ".stderr.log")).open("w", encoding="utf8")
                handles.extend([stdout, stderr])
                processes[role] = subprocess.Popen(args, env=env, stdout=stdout, stderr=stderr,
                                                   cwd=folder if pack else ROOT)

            launch("host")
            if thread_sampler:
                tasks.append(asyncio.create_task(thread_sampler(processes, folder / "threads.jsonl", stop)))
            # The boot event is written after host_session has bound the ENet port.
            await wait_file(folder / ("host.listening" if thread_sampler else "host.events.jsonl"),
                            processes.values())
            await asyncio.sleep(.5)
            launch("client")
            for role in processes:
                await wait_file(folder / (role + ".ready"), processes.values())

            serial = 0
            async def command(roles, action, duration=.4, **fields):
                nonlocal serial
                serial += 1
                token = str(serial)
                for role in roles:
                    role_fields = dict(fields)
                    if "role_sites" in role_fields:
                        role_fields["site_index"] = role_fields.pop("role_sites")[role]
                    write(folder / (role + ".cmd"), {"id": token, "action": action,
                        "duration": duration, **role_fields})
                for role in roles:
                    deadline = time.monotonic() + 120
                    while True:
                        await wait_file(folder / (role + ".done"), processes.values())
                        if json.loads((folder / (role + ".done")).read_text())["id"] == token:
                            break
                        if time.monotonic() > deadline:
                            raise TimeoutError(f"Command {action} timed out for {role}")
                        if any(p.poll() is not None for p in processes.values()):
                            raise RuntimeError("Process stopped during command")
                        await asyncio.sleep(.1)

            both = ("host", "client")
            if thread_sampler:
                await command(("host",), "restore_timeout")
            if scenario == "NPC":
                await command(both, "idle", 2)
                await command(("host",), "npc", 3)
                await command(both, "npc_verify", 0.2)
            elif scenario == "L0":
                await command(both, "idle", 3)
                await command(both, "rotate", 2)
                await command(both, "hash", x=0, z=0)
            else:
                await command(("host",), "site")
                await command(("client",), "site")
                await asyncio.sleep(2)
                sites = json.loads((folder / "site.json").read_text(encoding="utf8"))["sites"]
                if len(sites) < 3:
                    raise RuntimeError("Three separate wall sites were not found")
                site = sites[0]
                coord = {"x": site["x"], "z": site["z"]}
                if scenario == "physical":
                    await command(("host",), "arm_replay")
                    await command(("client",), "dig", 13, site_index=0, count=16)
                elif scenario == "stale-commit":
                    await command(("client",), "capture_stale", **coord)
                    await command(("host",), "dig", 2, site_index=0)
                    await asyncio.sleep(1)
                    await command(("client",), "deliver_stale", **coord)
                elif scenario == "L3":
                    await command(("host",), "dig", 3, site_index=0)
                    await command(("client",), "dig", 3, site_index=1)
                    await command(both, "dig", 3, site_index=2)
                elif scenario == "L3different":
                    await command(both, "dig", 3, role_sites={"host": 0, "client": 1})
                else:
                    # Isolate initial correction from brush timing in the checksum-first A/B.
                    serial += 1
                    token = str(serial)
                    action = "idle" if scenario == "initial-repair" else "dig"
                    write(folder / "host.cmd", {"id": token, "action": action, "duration": 2})
                    write(folder / "client.cmd", {"id": token, "action": "correct",
                        "duration": .4, "delay": 1.28, "unload": True,
                        "request_full": scenario != "initial-repair", **coord})
                    await asyncio.sleep(3)
                await asyncio.sleep(3)
                if scenario == "correction":
                    await command(("client",), "resnapshot", **coord)
                    await asyncio.sleep(2)
                for target in (sites if scenario in ("L3", "L3different") else [site]):
                    await command(both, "hash", x=target["x"], z=target["z"])
            await asyncio.sleep(.5)
            for role in both:
                write(folder / (role + ".cmd"), {"id": "quit", "action": "quit"})
            for _ in range(100):
                if all(p.poll() is not None for p in processes.values()):
                    break
                await asyncio.sleep(.1)
            if any(p.poll() is None for p in processes.values()):
                raise TimeoutError("Godot did not exit")
            if any(p.returncode != 0 for p in processes.values()):
                raise RuntimeError("Godot exit codes " + str({k:p.returncode for k,p in processes.items()}))
            if scenario == "NPC":
                for role in both:
                    events = [json.loads(line) for line in
                              (folder / f"{role}.events.jsonl").read_text(encoding="utf8").splitlines()]
                    if not any(event["event"] == "npc_verify" and event["count"] == 4 for event in events):
                        raise RuntimeError(f"NPC mine verification failed on {role}")
        finally:
            for p in processes.values():
                if p.poll() is None:
                    p.terminate()
                    p.wait(timeout=10)
            stop.set()
            await asyncio.gather(*tasks, return_exceptions=True)
            await asyncio.sleep(delay / 1000 + .05)
            relay.close()
            await asyncio.sleep(.1)
            for handle in handles:
                handle.close()


async def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--case", action="append", help="e.g. L0:0, L3:30, correction:75")
    parser.add_argument("--headless", action="store_true")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=False)
    cases = [tuple(x.split(":")) for x in args.case] if args.case else SCENARIOS
    cases = [(s, int(d)) for s, d in cases]
    if any(c not in ALLOWED for c in cases):
        raise ValueError("Unsupported case")
    revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    write(out / "manifest.json", {"git_head": revision, "source_sha256": fingerprint(),
        "fixture_sha256": hashlib.sha256((HERE / "slot_1.json").read_bytes()).hexdigest(),
        "godot": args.godot, "s3": True, "s4": False, "renderer": "forward_plus", "rendering_driver": "vulkan",
        "resolution": [800,600], "vsync": False, "max_fps": 60, "visible": not args.headless,
        "seed": 424242, "cases": cases})
    for scenario, delay in cases:
        folder = out / f"{scenario}-{delay}"
        print(f"Starting {folder}", flush=True)
        await run_case(args.godot, folder, scenario, delay, not args.headless)
        print(f"Completed {folder}", flush=True)


if __name__ == "__main__":
    # Improve Windows event-loop wakeups. Relay still enforces monotonic deadlines.
    winmm = ctypes.windll.winmm
    timer_active = winmm.timeBeginPeriod(1) == 0
    try:
        asyncio.run(main())
    finally:
        if timer_active:
            winmm.timeEndPeriod(1)
