"""Analyze visibility A/B traces with main-thread CPU estimates."""
import argparse
import json
from pathlib import Path
import statistics
from analyze_cold import read


def cpu_window(samples, boot, role, lo, hi):
    if hi <= lo: return None
    offset = boot["epoch_us"]-boot["ticks_us"]
    lo,hi = (lo+offset)*1000,(hi+offset)*1000
    pts = [r for r in samples if r.get(role)]
    if len(pts)<2: return None
    tid = min(pts[0][role],key=lambda t:t["created"])["tid"]
    clock = [(r["epoch_ns"], next((t["cpu_ms"] for t in r[role] if t["tid"]==tid),None))
             for r in pts]
    def at(t):
        for (a,x),(b,y) in zip(clock,clock[1:]):
            if a<=t<=b and x is not None and y is not None and b>a:
                return x+(y-x)*(t-a)/(b-a)
        return None
    a,b=at(lo),at(hi)
    return round(b-a,2) if a is not None and b is not None else None


def analyze(folder):
    result = {"case":folder.name,"result":json.loads((folder/"result.json").read_text()),
              "roles":{}}
    rtt=[r["rtt_ms"] for r in read(folder/"rtt.jsonl")]
    result["rtt_median_ms"]=round(statistics.median(rtt),2) if rtt else None
    threads=read(folder/"threads.jsonl")
    for role in ("host","client"):
        vis=read(folder/(role+".visibility.jsonl"))
        trace=read(folder/(role+".s0.jsonl"))
        if not vis or not trace: continue
        boot=json.loads((folder/(role+".boot.json")).read_text(encoding="utf8"))
        event=lambda name:next((x for x in vis if x["event"]==name),None)
        ready,pre,post=event("ready"),event("first_visible_pre"),event("first_visible_post")
        switch=event("visibility_switch")
        if not ready or not pre or not post: 
            result["roles"][role]={"valid":False}
            continue
        draws=[(a,b) for a,b in zip(vis,vis[1:]) if a["event"]=="pre_draw" and b["event"]=="post_draw"]
        frames=[r for r in trace[1:] if r[0]=="frame" and r[2]>=ready["us"]]
        def frame_info(f):
            ds=[(a,b) for a,b in draws if b["us"]>f[1] and a["us"]<f[2]]
            d=max(ds,key=lambda x:x[1]["us"]-x[0]["us"]) if ds else None
            return {"wall_ms":round((f[2]-f[1])/1000,2),"frame":f[3],
                "main_cpu_ms_est":cpu_window(threads,boot,role,f[1],f[2]),
                "draw_ms":round((d[1]["us"]-d[0]["us"])/1000,2) if d else None,
                "draw_visible":d[0]["visible"] if d else None,
                "draw_frame":d[0]["frame"] if d else None}
        first=next((f for f in frames if f[1]<=pre["us"] and f[2]>=post["us"]),None)
        peak=max(frames,key=lambda r:r[2]-r[1]) if frames else None
        hidden=[x for x in vis if x["event"]=="pre_draw" and not x["visible"]]
        result["roles"][role]={"valid":True,"ready_us":ready["us"],
            "switch_after_ready_ms":round((switch["us"]-ready["us"])/1000,2) if switch else None,
            "first_visible_pre_after_ready_ms":round((pre["us"]-ready["us"])/1000,2),
            "first_visible_draw_ms":round((post["us"]-pre["us"])/1000,2),
            "first_visible_frame":frame_info(first) if first else None,
            "first_visible_draw_cpu_ms_est":cpu_window(threads,boot,role,pre["us"],post["us"]),
            "peak_after_ready":frame_info(peak) if peak else None,
            "peak_contains_ready":bool(peak and peak[1]<=ready["us"]<=peak[2]),
            "peak_is_first_visible_frame":bool(peak and peak[1]<=pre["us"] and peak[2]>=post["us"]),
            "peak_start_after_ready_ms":round((peak[1]-ready["us"])/1000,2) if peak else None,
            "hidden_draws":len(hidden),"hidden_nonzero_layer_max":max((x["nonzero_layers"] for x in hidden),default=None),
            "draw_count":len(draws),"overwritten":trace[0]["overwritten"]}
    return result


if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("root",type=Path)
    p.add_argument("--out",required=True,type=Path)
    a=p.parse_args()
    a.out.write_text(json.dumps([analyze(d) for d in sorted(a.root.glob("*-*"))
        if (d/"result.json").exists()],ensure_ascii=False,indent=2),encoding="utf8")
