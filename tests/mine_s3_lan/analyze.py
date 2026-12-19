"""Analyze paired S3 LAN captures. Usage: python analyze.py RESULTS_DIR"""
import pathlib,sys,json,math,collections,re
root=pathlib.Path(sys.argv[1])
def quant(v):
 v=sorted(v)
 return {k:round(v[max(0,math.ceil(q*len(v))-1)],3) for k,q in [('p50',.5),('p95',.95),('p99',.99),('max',1)]} if v else {}
def read(p):
 with p.open(encoding='utf-8-sig') as f:return [json.loads(l) for l in f if l.strip()]
def analyze(p):
 with p.open(encoding='utf-8-sig') as f:
  header=json.loads(next(f)); rows=[json.loads(l) for l in f if l.strip()]
 ph=read(p.with_name(p.stem+'-physics.jsonl'))
 events=collections.defaultdict(list)
 for r in ph:events[r['event']].append(r)
 miss=next(iter(events['first_physical_miss']),None)
 finish=next(iter(events['finish']),{})
 rays=events['ray']
 role=1 if '-host' in p.stem else 2
 frames=[r for r in rows if r[0]=='frame' and r[5]==role and r[6]==1]
 def window(lo,hi):
  fs=[r for r in frames if lo<=r[1] and r[2]<=hi]
  ms=[(r[2]-r[1])/1000 for r in fs]
  wf=[r for r in rows if r[0]=='world_frame' and lo<=r[1]<hi and r[5]==role and r[6]==1]
  return {'n':len(fs),'seconds':round(sum(ms)/1000,3),'ms':quant(ms),
   'over_ms':{str(t):sum(m>t for m in ms) for t in (16.667,33.333,50,100)},
   'max_loaded_plus_wall_rebuilt':max((r[8].get('loaded',0)+r[8].get('wall_rebuilt',0) for r in wf),default=0)}
 result={'file':p.name,'header':header,'finish':finish,'initial_hit':events['initial_hit'][:1],
  'site':(events['site_selected'] or events['site_received'])[:1],
  'occluded_ticks':len(events['ray_occluded']),'requests':len(events['request']),'commits':len(events['commit']),
  'rejects':len(events['reject']),'first_physical_miss':miss}
 if not miss or not rays or not frames:return result
 coord=(rays[0].get('chunk_x'),rays[0].get('chunk_z'))
 shapes=[r for r in rows if r[0]=='wall_shape' and (r[8].get('x'),r[8].get('z'))==coord and r[2]<=miss['us']]
 shape=max(shapes,key=lambda r:r[2],default=None)
 commit=None
 if shape:
  version=shape[8].get('version')
  key=f'{coord[0]},{coord[1]}'
  commit=max((c for c in events['commit'] if c['us']<=shape[2] and c.get('versions',{}).get(key)==version),key=lambda c:c['us'],default=None)
 result['watched_chunk']=coord
 result['publication_match']=None if not shape else {'version':shape[8].get('version'),
  'shape_end_us':shape[2],'matched_commit_us':commit['us'] if commit else None,
  'commit_to_shape_ms':round((shape[2]-commit['us'])/1000,3) if commit else None,
  'commit_to_physics_ms':round((miss['us']-commit['us'])/1000,3) if commit else None,
  'shape_to_physics_ms':round((miss['us']-shape[2])/1000,3)}
 result['last_commit_to_physics_ms']=round((miss['us']-miss['last_commit_us'])/1000,3)
 result['stress_1_to_14s']=window(miss['us']+1_000_000,miss['us']+14_000_000)
 start=min(r[1] for r in frames)
 result['entry_first_30s']=window(start,start+30_000_000)
 return result
out={}
for p in sorted(root.glob('s3-*.jsonl')):
 if p.name.endswith('-physics.jsonl'):continue
 try:out[p.name]=analyze(p)
 except (OSError,ValueError) as exc:out[p.name]={'error':str(exc)}
(root/'analysis.json').write_text(json.dumps(out,ensure_ascii=False,indent=2),encoding='utf-8')
for n,r in out.items():
 print(n, r.get('finish',{}).get('reason'), 'physics_ms',r.get('last_commit_to_physics_ms'),
  'stress',r.get('stress_1_to_14s',{}).get('ms'),r.get('error',''))
