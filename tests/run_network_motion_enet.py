"""Run real March22 ENet RPCs over a deterministic bidirectional UDP impairment proxy."""
import collections
import heapq
import random
import select
import socket
import subprocess
import sys
import time
from tempfile import TemporaryDirectory
from pathlib import Path


def bound_socket():
    peer = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    peer.bind(("127.0.0.1", 0))
    return peer


def run(executable, log_dir):
    with bound_socket() as port_reservation:
        host_port = port_reservation.getsockname()[1]
    with bound_socket() as front, bound_socket() as back:
        front_port = front.getsockname()[1]
        server = ("127.0.0.1", host_port)
        command = [executable, "--headless", "--path", "."]
        processes = []
        logs = []
        rng = random.Random(37)
        pending = []
        counts = [0, 0]
        lost = [0, 0]
        sizes = [collections.Counter(), collections.Counter()]
        delays = [[], []]
        address = None
        serial = 0
        try:
            for role, port in (("host", host_port), ("guest", front_port)):
                log = Path(log_dir).resolve() / f"{role}.log"
                logs.append(log)
                processes.append(subprocess.Popen(command + ["--log-file", str(log), "--script",
                    "res://tests/network_motion_enet_check.gd", "--", role, str(port)],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
                if role == "host":
                    time.sleep(0.6)
            deadline = time.monotonic() + 25
            while any(proc.poll() is None for proc in processes) and time.monotonic() < deadline:
                readable, _, _ = select.select([front, back], [], [], 0.002)
                for incoming in readable:
                    try:
                        data, source = incoming.recvfrom(65535)
                    except ConnectionResetError:
                        continue  # Windows reports ICMP when a test peer has exited.
                    direction = int(incoming is back)
                    if direction == 0:
                        address = source
                    elif source != server or address is None:
                        continue
                    sizes[direction][len(data)] += 1
                    counts[direction] += 1
                    if counts[direction] % 20 == 10:
                        lost[direction] += 1
                        continue
                    delay_ms = 50 + rng.randint(-15, 15)
                    delays[direction].append(delay_ms)
                    outgoing, target = (front, address) if direction else (back, server)
                    serial += 1
                    heapq.heappush(pending, (time.monotonic() + delay_ms / 1000, serial, outgoing, target, data))
                while pending and pending[0][0] <= time.monotonic():
                    _, _, outgoing, target, data = heapq.heappop(pending)
                    outgoing.sendto(data, target)
        finally:
            for proc in processes:
                if proc.poll() is None:
                    proc.kill()
                proc.wait()
        for log in logs:
            if log.exists():
                print(log.read_text(encoding="utf-8", errors="replace"), end="")
        for index, name in enumerate(("guest to host", "host to guest")):
            print(f"{name}: datagrams={counts[index]} lost={lost[index]} "
                  f"delay_ms={min(delays[index], default=0)}..{max(delays[index], default=0)} "
                  f"UDP payload bytes: {sorted(sizes[index].items())}")
        return int(any(proc.returncode != 0 for proc in processes))


if __name__ == "__main__":
    with TemporaryDirectory(prefix="t37-", dir=".") as log_dir:
        sys.exit(run(sys.argv[1], log_dir))
