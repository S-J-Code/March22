"""Summarize S0 frame intervals and overlapping local events."""
import argparse
import bisect
import collections
import json
import math
from pathlib import Path

def percentile(values, q):
    return sorted(values)[max(0, math.ceil(len(values)*q)-1)] if values else None

def summarize(path, out):
    with path.open(encoding="utf-8-sig") as f:
        header = json.loads(next(f))
        rows = [json.loads(line) for line in f if line.strip()]
    frames = sorted((r for r in rows if r[0] == "frame" and r[6] == 1), key=lambda r:r[1])
    if not frames:
        raise ValueError("No level 1 frames")
    start = frames[0][1]
    selected = [r for r in frames if r[1] >= start+30_000_000 and r[1] < start+120_000_000]
    if not selected:
        raise ValueError("No frames after 30s warmup")
    end = selected[-1][2]
    begin = selected[0][1]
    duration = (end-begin)/1e6
    ms = [(r[2]-r[1])/1000 for r in selected]
    events = [r for r in rows if r[0] != "frame" and r[2] >= begin and r[1] <= end]
    counts = collections.Counter(r[0] for r in events)
    shapes = collections.defaultdict(list)
    for row in rows:
        if row[0] == "wall_shape":
            fields = row[8]
            shapes[(fields.get("x"), fields.get("z"))].append((row[2], fields.get("version", -1)))
    for values in shapes.values():
        values.sort()
    latencies = []
    unmatched = 0
    for row in events:
        if row[0] != "apply_brush":
            continue
        for coord, version in row[8].get("versions", {}).items():
            try:
                x, z = map(int, coord.split(","))
                candidates = shapes[(x, z)]
                index = bisect.bisect_left(candidates, (row[2], -1))
                match = next((t for t, v in candidates[index:] if v >= int(version)), None)
            except (ValueError, TypeError):
                match = None
            if match is None:
                unmatched += 1
            else:
                latencies.append((match-row[2])/1000)
    queues = {}
    for row in events:
        if row[0] == "world_frame":
            for key in ("load_queue","wall_queue","liquid_queue","brush_queue"):
                queues[key] = max(queues.get(key, 0), row[8].get(key, 0))
    spans = {}
    for name in counts:
        vals = [(r[2]-r[1])/1000 for r in events if r[0] == name]
        spans[name] = {"n":len(vals),"p50_ms":percentile(vals,.5),"p95_ms":percentile(vals,.95),"max_ms":max(vals)}
    worst = []
    for frame in sorted(selected, key=lambda r:r[2]-r[1], reverse=True)[:10]:
        i = frames.index(frame)
        lo = frames[max(i-1,0)][1]
        hi = frames[min(i+1,len(frames)-1)][2]
        nearby = [r for r in rows if r[0] != "frame" and r[2] >= lo and r[1] <= hi]
        worst.append({"frame":frame[3],"ms":(frame[2]-frame[1])/1000,"physics_steps":frame[8].get("physics_steps"),"neighbors_ms":[(r[2]-r[1])/1000 for r in frames[max(i-1,0):i+2]],"events":[{"name":r[0],"start_us":r[1],"end_us":r[2],"frame":r[3],"fields":r[8]} for r in nearby]})
    result = {"header":header,"file":path.name,"role":"offline","level":1,"seeds":sorted(set(r[7] for r in selected)),"warmup_s":30,"requested_s":90,"actual_s":duration,"frames":len(ms),"p50_ms":percentile(ms,.5),"p95_ms":percentile(ms,.95),"p99_ms":percentile(ms,.99),"max_ms":max(ms),"thresholds_per_min":{str(t):sum(v>t for v in ms)*60/duration for t in (16.67,33.3,50,100)},"physics_steps":dict(collections.Counter(r[8].get("physics_steps",0) for r in selected)),"events":spans,"all_event_counts":dict(collections.Counter(r[0] for r in rows)),"worst_frames":worst}
    result["queue_max"] = queues
    result["brush_to_shape_proxy_ms"] = {
        "matched_chunk_updates": len(latencies), "unmatched": unmatched,
        "p50": percentile(latencies,.5), "p95": percentile(latencies,.95),
        "max": max(latencies, default=None),
        "note": "Local brush end to wall_shape end, matching coordinate and same or later version. Coalesced updates may share a shape."
    }
    out.write_text(json.dumps(result,ensure_ascii=False,indent=2),encoding="utf-8")
    print(json.dumps({k:result[k] for k in ("seeds","actual_s","frames","p50_ms","p95_ms","p99_ms","max_ms","thresholds_per_min")},ensure_ascii=False))
if __name__ == "__main__":
    p=argparse.ArgumentParser()
    p.add_argument("trace",type=Path)
    p.add_argument("output",type=Path)
    a=p.parse_args()
    summarize(a.trace,a.output)
