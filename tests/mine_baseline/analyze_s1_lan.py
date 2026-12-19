"""Summarize S1 LAN captures, including equal-duration windows and nested work."""
import pathlib,json,collections,math,re
ROOT=pathlib.Path(__file__).parent/'results'/'s1_lan'
SHA='2162e8b19b929d016d167f45916e76b2c3326aa6083bc92da37124a460ed4450'
def quant(a):
 a=sorted(a)
 return {n:round(a[max(0,math.ceil(q*len(a))-1)],3) for n,q in [('p50',.5),('p95',.95),('p99',.99),('max',1)]} if a else {}
def analyze(p):
 with p.open(encoding='utf-8-sig') as f:
  h=json.loads(next(f));rs=[json.loads(l) for l in f if l.strip()]
 if h.get('revision')!=SHA:raise ValueError('Revision mismatch '+p.name)
 role=1 if '-host' in p.name else 2
 frames=sorted((r for r in rs if r[0]=='frame'),key=lambda r:r[1]);segs=[]
 for r in frames:
  k=tuple(r[5:8])
  if not segs or segs[-1][0]!=k:segs.append((k,[]))
  segs[-1][1].append(r)
 candidates=[(k,v) for k,v in segs if k[0]==role and k[1]==1]
 if not candidates: return {'error':'No LAN level 1 frames','header':h}
 key,fs=max(candidates,key=lambda kv:len(kv[1]))
 start,end=fs[0][1],fs[-1][2]
 events=[r for r in rs if tuple(r[5:8])==key and r[0]!='frame']
 def window(lo,hi):
  frames=[r for r in fs if r[1]>=lo and r[2]<=hi]
  ev=[r for r in events if lo<=r[1] and r[2]<=hi]
  by=collections.defaultdict(list)
  for r in ev:by[r[0]].append(r)
  snap=by['snapshot_world']
  ready=by['snapshot_data_ready']
  def nested(name):
   return [r for r in by[name] if any(s[1]<=r[1] and r[2]<=s[2] for s in snap)]
  def stat(v):
   return {'n':len(v),'ms':quant([(r[2]-r[1])/1000 for r in v]),'total_ms':round(sum(r[2]-r[1] for r in v)/1000,3)}
  ms=[(r[2]-r[1])/1000 for r in frames]
  names=['rebuild','rebuild_liquid','wall_shape','floor_shape','apply_brush','brush_commit_apply','host_brush_request']
  return {'seconds':round(sum(r[2]-r[1] for r in frames)/1e6,3),'frames':len(frames),'frame_ms':quant(ms),
   'over_ms':{str(t):sum(v>t for v in ms) for t in (16.667,33.333,50,100)},
   'snapshot':stat(snap),'changes':dict(collections.Counter(str(r[8].get('changes')) for r in ready)),
   'work':{n:stat(by[n]) for n in names},'inside_snapshot':{n:stat(nested(n)) for n in ['rebuild','rebuild_liquid','wall_shape','floor_shape']},
   'worst_frames':[{'frame':r[3],'ms':round((r[2]-r[1])/1000,3)} for r in sorted(frames,key=lambda r:r[2]-r[1],reverse=True)[:5]]}
 return {'header':h,'key':key,'lan_seconds':round((end-start)/1e6,3),'whole':window(start,end+1),'entry_30s':window(start,min(end,start+30_000_000)),
  'common_37s':window(start+30_000_000,min(end,start+67_000_000)),
  'available_play':window(start+30_000_000,min(end,start+120_000_000))}
out={p.name:analyze(p) for p in sorted(ROOT.glob('measure-*.jsonl'))}
(ROOT/'analysis.json').write_text(json.dumps(out,ensure_ascii=False,indent=2),encoding='utf-8')
for name,d in out.items():
 w=d['common_37s']
 print(name,'LAN',d['lan_seconds'],'p95/p99/max',*[w['frame_ms'].get(k) for k in ['p95','p99','max']],
  'snap',w['snapshot']['n'],'changes',w['changes'],'nested',*[w['inside_snapshot'][n]['n'] for n in ['rebuild','wall_shape','floor_shape']],
  'snap_ms',w['snapshot']['ms'].get('p50'),'entry_max',d['entry_30s']['frame_ms'].get('max'))
