"""Loopback UDP relay. All ENet datagrams pass unchanged through one delayed path."""
import asyncio
from collections import deque
import json
import time

MAGIC = b"MARCH22-LATENCY-PROBE:"


class Endpoint(asyncio.DatagramProtocol):
    def __init__(self, callback):
        self.callback = callback

    def connection_made(self, transport):
        self.transport = transport

    def datagram_received(self, data, address):
        self.callback(data, address)


class Relay:
    def __init__(self, delay_ms, log):
        self.delay = delay_ms / 1000
        self.log = log
        self.client = None
        self.probe = None
        self.depth = {"up": 0, "down": 0}
        self.queues = {"up": deque(), "down": deque()}

    async def start(self):
        loop = asyncio.get_running_loop()
        make = loop.create_datagram_endpoint
        self.front, _ = await make(lambda: Endpoint(self.from_client), local_addr=("127.0.0.1", 24672))
        self.back, _ = await make(lambda: Endpoint(self.from_host), remote_addr=("127.0.0.1", 24671))
        self.echo, _ = await make(lambda: Endpoint(lambda data, addr: self.echo.sendto(data, addr)),
                                  local_addr=("127.0.0.1", 0))
        self.echo_back, _ = await make(lambda: Endpoint(self.from_echo),
                                       remote_addr=self.echo.get_extra_info("sockname"))

    def schedule(self, direction, data, send, kind):
        self.depth[direction] += 1
        entered = time.monotonic_ns()
        deadline = entered + round(self.delay * 1e9)
        loop = asyncio.get_running_loop()
        queue = self.queues[direction]
        queue.append((deadline, entered, data, send, kind))
        if len(queue) == 1:
            self.drain(direction, loop)

    def drain(self, direction, loop):
        queue = self.queues[direction]
        while queue:
            deadline, entered, data, send, kind = queue[0]
            remaining = deadline - time.monotonic_ns()
            if remaining > 0:
                # One timer per direction preserves arrival order, including equal deadlines.
                loop.call_later(max(remaining / 1e9, .001), self.drain, direction, loop)
                return
            depth = self.depth[direction]
            queue.popleft()
            self.depth[direction] -= 1
            elapsed = (time.monotonic_ns() - entered) / 1e6
            send(data)
            self.log.write(json.dumps({"direction": direction, "kind": kind, "bytes": len(data),
                "entered_ns": entered, "delay_ms": elapsed, "depth": depth}) + "\n")
            self.log.flush()

    def from_client(self, data, address):
        if data.startswith(MAGIC):
            self.probe = address
            self.schedule("up", data, self.echo_back.sendto, "probe")
        else:
            self.client = address
            self.schedule("up", data, self.back.sendto, "enet")

    def from_host(self, data, _address):
        if self.client:
            address = self.client
            self.schedule("down", data, lambda packet: self.front.sendto(packet, address), "enet")

    def from_echo(self, data, _address):
        if self.probe:
            address = self.probe
            self.schedule("down", data, lambda packet: self.front.sendto(packet, address), "probe")

    def close(self):
        for transport in (self.front, self.back, self.echo, self.echo_back):
            transport.close()


async def rtt_probe(log, stop):
    loop = asyncio.get_running_loop()
    pending = {}

    def received(data, _addr):
        if data in pending:
            ms = (time.monotonic_ns() - pending.pop(data)) / 1e6
            log.write(json.dumps({"rtt_ms": ms}) + "\n")
            log.flush()

    transport, _ = await loop.create_datagram_endpoint(lambda: Endpoint(received),
        remote_addr=("127.0.0.1", 24672))
    try:
        while not stop.is_set():
            packet = MAGIC + str(time.monotonic_ns()).encode()
            pending[packet] = time.monotonic_ns()
            transport.sendto(packet)
            await asyncio.sleep(.5)
    finally:
        transport.close()
