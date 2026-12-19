"""Analyze a graphical S1 LAN trace. Usage: python analyze_s1.py FILE [FILE ...]"""
import json,sys,pathlib,math,collections
def quant(values):
 values=sorted(values)
 return {k:round(values[max(0,math.ceil(q*len(values))-1)],3) for k,q in [('p50',.5),('p95',.95),('p99',.99),('max',1)]} if values else {}
def analyze(path):
 with path.open(encoding='utf-8-sig') as f:
  header=json.loads(next(f)); rows=[json.loads(l) for l in f if l.strip()]
 role=1 if 'host' in path.stem.lower() else 2
 frames=sorted((r for r in rows if r[0]=='frame'),key=lambda r:r[1])
 segments=[]
 for r in frames:
  k=tuple(r[5:8])
  if not segments or segments[-1][0]!=k:segments.append((k,[]))
  segments[-1][1].append(r)
 candidates=[(k,v) for k,v in segments if k[0]==role and k[1]==1]
 if not candidates:return {'file':str(path),'header':header,'error':'No level 1 LAN frames'}
 key,fs=max(candidates,key=lambda item:len(item[1]))
 start,end=fs[0][1],fs[-1][2]
 rs=[r for r in rows if tuple(r[5:8])==key and start<=r[1]<=end]
 def window(lo,hi):
  frames=[r for r in fs if r[1]>=lo and r[2]<=hi]
  events=[r for r in rs if lo<=r[1]<hi]
  by=collections.defaultdict(list)
  for r in events:by[r[0]].append(r)
  ms=[(r[2]-r[1])/1000 for r in frames]
  names=('snapshot_world','snapshot_data_ready','snapshot_receive','rebuild','rebuild_liquid','wall_shape','floor_shape','apply_brush','brush_commit_apply','load')
  stats={}
  for n in names:
   items=by[n]
   stats[n]={'n':len(items),'ms':quant([(r[2]-r[1])/1000 for r in items]),'total_ms':round(sum(r[2]-r[1] for r in items)/1000,3)}
  return {'frames':len(frames),'seconds':round(sum(r[2]-r[1] for r in frames)/1e6,3),'frame_ms':quant(ms),
   'over_ms':{str(t):sum(v>t for v in ms) for t in (16.667,33.333,50,100)},'events':stats,
   'snapshot_changes':dict(collections.Counter(str(r[8].get('changes')) for r in by['snapshot_data_ready']))}
 return {'file':str(path),'header':header,'key':key,'entry_30s':window(start,min(end+1,start+30_000_000)),
  'play_90s':window(start+30_000_000,min(end+1,start+120_000_000)),'whole':window(start,end+1)}
if __name__=='__main__':
 for arg in sys.argv[1:]:
  p=pathlib.Path(arg); result=analyze(p)
  print(json.dumps(result,ensure_ascii=False,indent=2))
