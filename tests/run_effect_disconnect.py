"""Kill a guest after its ration checkpoint and rejoin the same live host."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

def run(root):
    children = []
    def launch(role, *args):
        profile = root / role
        profile.mkdir(exist_ok=True)
        log = root / (role + str(len(children)) + ".log")
        process = subprocess.Popen([shutil.which("Godot_v4.7.2-stable_win64_console.exe") or "godot",
            "--headless", "--path", str(Path(__file__).resolve().parents[1]), "--log-file", str(log),
            "--max-fps", "60", "res://tests/network_effect_disconnect_check.tscn",
            "--", "--" + role, *args], env=dict(os.environ, APPDATA=str(profile), XDG_DATA_HOME=str(profile)),
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        children.append((process, log))
        return process, log
    try:
        host, host_log = launch("host")
        time.sleep(1)
        guest, log = launch("guest")
        deadline = time.monotonic() + 35
        while time.monotonic() < deadline:
            if log.exists() and "DISCONNECT READY" in log.read_text(encoding="utf-8"):
                break
            time.sleep(.05)
        else:
            raise RuntimeError("guest never completed consumption")
        guest.kill()
        guest.wait()
        restored, log = launch("guest", "--restore")
        if restored.wait(timeout=35) or "DISCONNECT PASS" not in log.read_text(encoding="utf-8") or host.poll() is not None:
            raise RuntimeError("live host reconnect failed")
    finally:
        for process, log in children:
            if process.poll() is None:
                process.kill()
            process.wait()
            if log.exists():
                print(log.read_text(encoding="utf-8")[-1500:])
if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        run(Path(directory))
