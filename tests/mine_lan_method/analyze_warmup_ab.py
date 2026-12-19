"""Read the Vulkan warmup A/B traces, preserving per-role timestamps."""
import argparse
import json
from pathlib import Path

from analyze_cold import read


def analyze(folder, role):
    stdout=(folder/(role+".stdout.log")).read_text(encoding="utf8")
    fx=[json.loads(l.split("MINE_FX_TRACE ",1)[1]) for l in stdout.splitlines()
        if "MINE_FX_TRACE " in l]
    renderer=next((l for l in stdout.splitlines() if l.startswith("Vulkan ")),None)
    events=read(folder/(role+".events.jsonl"))
    entry=next(x["us"] for x in fx if x["event"]=="entry")
    ready=next(x["us"] for x in events if x["event"]=="ready")
    phases=read(folder/(role+".phases.jsonl"))
    draws=[(a,b) for a,b in zip(phases,phases[1:]) if a[0]=="pre_draw" and b[0]=="post_draw"]
    first=next((a,b) for a,b in draws if a[1]>=ready)
    frames=[r for r in read(folder/(role+".s0.jsonl"))[1:] if r[0]=="frame" and r[2]>=entry]
    peak=max(frames,key=lambda r:r[2]-r[1])
    peak_draw=max(((a,b) for a,b in draws if a[1]<peak[2] and b[1]>peak[1]),
                  key=lambda x:x[1][1]-x[0][1],default=None)
    ms=lambda x: round(x/1000,3)
    return {"renderer":renderer,"entry_us":entry,"ready_us":ready,
        "entry_to_ready_ms":ms(ready-entry),
        "entry_to_first_post_ms":ms(first[1][1]-entry),
        "first_draw_ms":ms(first[1][1]-first[0][1]),
        "peak_frame":peak[3],"peak_frame_ms":ms(peak[2]-peak[1]),
        "peak_draw_ms":ms(peak_draw[1][1]-peak_draw[0][1]) if peak_draw else None,
        "warmups":[{"event":x["event"],"skipped":x["skipped"],
                    "wall_ms":ms(x["end_us"]-x["start_us"])} for x in fx if "skipped" in x],
        "peer_left_us":[x["us"] for x in events if x["event"]=="peer_left"],
        "session_ended_after_ready":[x["us"] for x in events if x["event"]=="session_ended" and x["us"]>ready],
        "cold_end_us":next((x["us"] for x in events if x["event"]=="cold_end"),None)}


if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("root",type=Path)
    p.add_argument("--out",required=True,type=Path)
    a=p.parse_args()
    result={mode:{r:analyze(a.root/mode,r) for r in ("host","client")} for mode in ("A","B")}
    a.out.write_text(json.dumps(result,ensure_ascii=False,indent=2),encoding="utf8")
