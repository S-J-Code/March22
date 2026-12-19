"""Read CPU clocks for the two launched Godot processes on Windows."""
import asyncio
import ctypes as c
from ctypes import wintypes as w
import json
import time

k = c.WinDLL("kernel32", use_last_error=True)
HANDLE = w.HANDLE
INVALID = c.c_void_p(-1).value


class ThreadEntry(c.Structure):
    _fields_ = [("size", w.DWORD), ("usage", w.DWORD), ("tid", w.DWORD),
                ("pid", w.DWORD), ("base", w.LONG), ("delta", w.LONG), ("flags", w.DWORD)]


def bind(name, result, *args):
    f = getattr(k, name)
    f.restype, f.argtypes = result, list(args)
    return f


snapshot = bind("CreateToolhelp32Snapshot", HANDLE, w.DWORD, w.DWORD)
first = bind("Thread32First", w.BOOL, HANDLE, c.POINTER(ThreadEntry))
next_thread = bind("Thread32Next", w.BOOL, HANDLE, c.POINTER(ThreadEntry))
open_thread = bind("OpenThread", HANDLE, w.DWORD, w.BOOL, w.DWORD)
close = bind("CloseHandle", w.BOOL, HANDLE)
thread_times = bind("GetThreadTimes", w.BOOL, HANDLE, *([c.POINTER(w.FILETIME)] * 4))
description = bind("GetThreadDescription", c.c_long, HANDLE, c.POINTER(c.c_void_p))
local_free = bind("LocalFree", HANDLE, HANDLE)


def ticks(t):
    return (t.dwHighDateTime << 32) | t.dwLowDateTime


def sample(pids, handles):
    snap = snapshot(4, 0)  # TH32CS_SNAPTHREAD
    if snap == INVALID:
        return {}
    seen = set()
    result = {pid: [] for pid in pids}
    entry = ThreadEntry()
    entry.size = c.sizeof(entry)
    try:
        ok = first(snap, c.byref(entry))
        while ok:
            if entry.pid in pids:
                key = (entry.pid, entry.tid)
                seen.add(key)
                if key not in handles:
                    h = open_thread(0x0800, False, entry.tid)
                    if h:
                        ptr = c.c_void_p()
                        name = ""
                        if description(h, c.byref(ptr)) == 0 and ptr.value:
                            name = c.wstring_at(ptr.value)
                            local_free(ptr)
                        handles[key] = (h, name)
                if key in handles:
                    h, name = handles[key]
                    ts = [w.FILETIME() for _ in range(4)]
                    if thread_times(h, *(c.byref(t) for t in ts)):
                        result[entry.pid].append({"tid": entry.tid, "name": name,
                            "created": ticks(ts[0]), "cpu_ms": (ticks(ts[2]) + ticks(ts[3])) / 10000})
            ok = next_thread(snap, c.byref(entry))
    finally:
        close(snap)
    for key in list(handles):
        if key not in seen:
            close(handles.pop(key)[0])
    return result


async def sample_threads(processes, path, stop):
    handles = {}
    try:
        with path.open("w", encoding="utf8") as log:
            while not stop.is_set():
                roles = {role: p.pid for role, p in processes.items() if p.poll() is None}
                before = time.time_ns()
                data = sample(set(roles.values()), handles)
                after = time.time_ns()
                log.write(json.dumps({"epoch_ns": (before + after) // 2,
                    "sample_us": (after - before) // 1000,
                    **{role: data.get(pid, []) for role, pid in roles.items()}}) + "\n")
                await asyncio.sleep(.02)
    finally:
        for h, _ in handles.values():
            close(h)
