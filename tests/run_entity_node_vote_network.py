"""Run the Node vote regression with disposable ENet profiles."""
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time


def run(godot):
    root = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory() as temp:
        directory = Path(temp)
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.bind(("127.0.0.1", 0))
            port = str(sock.getsockname()[1])
        processes = {}
        try:
            for role in ("host", "guest"):
                profile = directory / role
                profile.mkdir()
                env = dict(os.environ, APPDATA=str(profile), XDG_DATA_HOME=str(profile))
                processes[role] = subprocess.Popen(
                    [godot, "--headless", "--path", str(root), "--max-fps", "60",
                     "--log-file", str(directory / (role + ".log")),
                     "--script", "res://tests/network_entity_node_vote_check.gd", "--", role, port],
                    env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                if role == "host":
                    time.sleep(1)
            codes = {role: process.wait(timeout=70) for role, process in processes.items()}
            errors = []
            for role, code in codes.items():
                log = (directory / (role + ".log")).read_text(encoding="utf-8")
                print(role, *[line for line in log.splitlines() if "ENTITY_NODE_VOTE_NET" in line])
                if code or "pass=true" not in log or "SCRIPT ERROR:" in log:
                    errors.append(role + ": " + log[-6000:])
            if errors:
                raise RuntimeError("\n".join(errors))
        finally:
            for process in processes.values():
                if process.poll() is None:
                    process.kill()
                    process.wait()


if __name__ == "__main__":
    run(sys.argv[1] if len(sys.argv) > 1 else "godot")
