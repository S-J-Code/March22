"""Summarize loopback S0 events using each process's local clock."""
import collections
import json
import math
import sys
from pathlib import Path

def stats(values):
    values = sorted(values)
    q = lambda p: values[max(0, math.ceil(len(values)*p)-1)] if values else None
    return {"n":len(values),"p50_ms":q(.5),"p95_ms":q(.95),"max_ms":max(values,default=None)}

def read(path):
    with open(path, encoding="utf-8-sig") as f:
        header = json.loads(next(f))
        return header, sorted((json.loads(line) for line in f if line.strip()),key=lambda r:r[1])

def analyze(path):
    header, rows = read(path)
    counts = collections.Counter(r[0] for r in rows)
    requests = collections.defaultdict(collections.deque)
    snapshot_latencies = []
    brush_requests = {}
    brush_latencies = []
    snapshots = []
    for r in rows:
        name, start, end, _, _, _, _, _, fields = r
        coord = (fields.get("x"), fields.get("z"))
        if name == "snapshot_request":
            requests[coord].append(start)
        elif name == "snapshot_receive":
            snapshots.append(fields)
            if requests[coord]:
                snapshot_latencies.append((start-requests[coord].popleft())/1000)
        elif name == "brush_request_send":
            brush_requests[fields.get("request_id")] = start
        elif name in ("brush_commit_apply","brush_reject_receive") and fields.get("request_id") in brush_requests:
            brush_latencies.append((end-brush_requests.pop(fields["request_id"]))/1000)
    return {"header":header,"event_counts":{k:v for k,v in counts.items() if any(s in k for s in ("snapshot","brush","checksum"))},
            "snapshot_request_to_receive_fifo":stats(snapshot_latencies),
            "request_to_commit_or_reject":stats(brush_latencies),
            "snapshot_array_bytes":sum(s.get("array_bytes",0) for s in snapshots),
            "snapshot_variant_bytes":sum(s.get("variant_bytes",0) for s in snapshots),
            "snapshot_versions":dict(collections.Counter(str(s.get("version")) for s in snapshots)),
            "snapshot_world_ms":stats([(r[2]-r[1])/1000 for r in rows if r[0]=="snapshot_world"])}

if __name__ == "__main__":
    result = {role:analyze(Path(sys.argv[1])/("s0-driver3-"+role+".jsonl")) for role in ("host","client")}
    Path(sys.argv[2]).write_text(json.dumps(result,indent=2),encoding="utf8")
    print(json.dumps(result,indent=2))
