"""Run the solo and two-peer death/loot regressions with disposable Godot profiles."""
import os
from pathlib import Path
import socket
import subprocess
import sys
from tempfile import TemporaryDirectory
import time


def run(executable, directory):
    root = Path(__file__).resolve().parents[1]
    children = []
    def start(role, *args):
        profile = directory / role
        profile.mkdir()
        env = dict(os.environ, APPDATA=str(profile), XDG_DATA_HOME=str(profile))
        proc = subprocess.Popen(
            [executable, "--headless", "--path", str(root), "--max-fps", "60",
             "--log-file", str(directory / (role + ".log")), *args],
            env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        children.append(proc)
        return proc

    def check(role, proc, marker):
        code = proc.wait(timeout=200)
        log = (directory / (role + ".log")).read_text(encoding="utf-8")
        lines = [line for line in log.splitlines() if marker in line or "recovering flares=" in line]
        print(role, *lines, sep="\n")
        if code or marker not in log or "SCRIPT ERROR:" in log:
            raise RuntimeError(log[-12000:])

    try:
        check("solo", start("solo", "res://tests/doppelganger_check.tscn"), "fails=0")
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.bind(("127.0.0.1", 0))
            port = str(sock.getsockname()[1])
        args = ["--script", "res://tests/network_doppelganger_check.gd", "--"]
        host = start("host", *args, "host", port)
        time.sleep(1)
        guest = start("guest", *args, "guest", port)
        check("host", host, "pass=true")
        check("guest", guest, "pass=true")
    finally:
        for proc in children:
            if proc.poll() is None:
                proc.kill()
                proc.wait()


if __name__ == "__main__":
    with TemporaryDirectory() as path:
        run(sys.argv[1] if len(sys.argv) > 1 else "godot", Path(path))
