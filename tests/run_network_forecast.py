"""Run the resource forecast check after a real ENet descent, with disposable profiles."""
import os
from pathlib import Path
import socket
import subprocess
import sys
from tempfile import TemporaryDirectory
import time


def run(executable, directory):
    root = Path(__file__).resolve().parents[1]
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", 0))
        port = str(sock.getsockname()[1])
    processes = []
    try:
        for role in ("host", "guest"):
            profile = directory / role
            profile.mkdir()
            log = directory / (role + ".log")
            env = dict(os.environ, APPDATA=str(profile), XDG_DATA_HOME=str(profile))
            with log.open("wb") as output:
                proc = subprocess.Popen(
                    [executable, "--headless", "--path", str(root), "--max-fps", "60",
                     "--script", "res://tests/network_forecast_check.gd", "--", role, port],
                    env=env, stdout=output, stderr=subprocess.STDOUT)
            processes.append((role, proc, log))
            if role == "host":
                time.sleep(1)
        for role, proc, log in processes:
            code = proc.wait(timeout=85)
            content = log.read_text(encoding="utf-8", errors="replace")
            if code or f"FORECAST {role} PASS" not in content or "SCRIPT ERROR:" in content:
                raise RuntimeError(content[-12000:])
            print(role, *(line for line in content.splitlines() if "FORECAST" in line), sep="\n")
    finally:
        for _, proc, _ in processes:
            if proc.poll() is None:
                proc.kill()
                proc.wait()


if __name__ == "__main__":
    with TemporaryDirectory(prefix="march22-network-forecast-") as folder:
        run(sys.argv[1] if len(sys.argv) > 1 else "godot", Path(folder))
