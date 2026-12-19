"""Approximate main-thread CPU attribution using sampled Windows thread clocks."""
import argparse
import collections
import json
from pathlib import Path
from analyze_cold import read, category


def analyze(folder, role):
    spans = read(folder/(role+".s0.jsonl"))[1:]
    frame = max((r for r in spans if r[0] == "frame"), key=lambda r: r[2]-r[1])
    lo, hi = frame[1:3]
    boot = json.loads((folder/(role+".boot.json")).read_text(encoding="utf8"))
    offset = boot["epoch_us"] - boot["ticks_us"]
    phases = read(folder/(role+".phases.jsonl"))
    intervals = [(max(lo,r[1]),min(hi,r[2]),category(r[0]),r[2]-r[1])
                 for r in spans if category(r[0]) and r[1]<hi and r[2]>lo]
    intervals += [(max(lo,a[1]),min(hi,b[1]),"viewport_draw",0)
                  for a,b in zip(phases,phases[1:]) if a[0]=="pre_draw" and b[0]=="post_draw"
                  and a[1]<hi and b[1]>lo]
    edges = sorted({lo,hi,*(v for a,b,_,_ in intervals for v in (a,b))})
    segments = []
    for a,b in zip(edges,edges[1:]):
        active = [r for r in intervals if r[0]<=a and r[1]>=b]
        label = min(active,key=lambda r:r[3])[2] if active else "other"
        segments.append(((a+offset)*1000,(b+offset)*1000,label))
    samples = [r for r in read(folder/"threads.jsonl") if r.get(role)]
    if not samples: return {}
    tid = min(samples[0][role],key=lambda t:t["created"])["tid"]
    points = [(r["epoch_ns"],next((t["cpu_ms"] for t in r[role] if t["tid"]==tid),None))
              for r in samples]
    result = collections.Counter()
    for (t0,c0),(t1,c1) in zip(points,points[1:]):
        if c0 is None or c1 is None or t1<=t0 or c1<c0: continue
        for a,b,label in segments:
            overlap = min(t1,b)-max(t0,a)
            if overlap > 0:
                result[label] += (c1-c0)*overlap/(t1-t0)
    return {k:round(v,2) for k,v in result.items()}


if __name__ == "__main__":
    p=argparse.ArgumentParser()
    p.add_argument("folder",type=Path)
    a=p.parse_args()
    print(json.dumps({role:analyze(a.folder,role) for role in ("host","client")},indent=2))
