"""Alternate normal and delayed mine rendering using one PCK."""
import argparse
import asyncio
import hashlib
import json
from pathlib import Path

from run import fingerprint, HERE
from run_cold import case


async def main():
    p = argparse.ArgumentParser()
    for name in ("exe", "console", "pack", "out"):
        p.add_argument("--"+name, type=Path, required=True)
    a = p.parse_args()
    a.out.mkdir(parents=True, exist_ok=True)
    manifest = {"source_fingerprint": fingerprint(), "pck_sha256": hashlib.sha256(a.pack.read_bytes()).hexdigest(),
        "pack": str(a.pack), "save_sha256": hashlib.sha256((HERE/"slot_1.json").read_bytes()).hexdigest(),
        "protocol": 42, "seed": 424242, "flags": ["--mine-s3"], "delay_ms_each_way": 30,
        "renderer": "forward_plus", "rendering_driver": "vulkan", "resolution": "800x600", "max_fps": 60,
        "order": ["A","B","B","A","A","B"], "delay_draws_after_ready": 30,
        "timeout": "stock ENet", "cache": "fresh processes and APPDATA; OS/GPU caches not cleared",
        "instrumentation": "identical visual tracking and phase markers, thread CPU sampler; no remote debugger",
        "B": "mine subtree VisualInstance3D layers set to zero before draw, restored after 30 post-draws"}
    (a.out/"manifest.json").write_text(json.dumps(manifest,indent=2),encoding="utf8")
    for i, mode in enumerate(manifest["order"], 1):
        print("Starting",i,mode,flush=True)
        await case(str(a.exe),str(a.console),a.pack,a.out/f"{i:02d}-{mode}",False,True,
                   visibility_mode=mode)
        print("Finished",i,mode,flush=True)


if __name__ == "__main__":
    asyncio.run(main())
