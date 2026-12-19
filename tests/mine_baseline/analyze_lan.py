import json, pathlib, collections, math, argparse
parser=argparse.ArgumentParser()
parser.add_argument('--run',default='01',choices=['01','02','03'])
parser.add_argument('--seed',type=int,default=674363467)
args=parser.parse_args()
ROOT=pathlib.Path(__file__).parent/'results'/('lan'+args.run)
SEED=args.seed
def quant(a):
 a=sorted(a)
 if not a:return {}
 return {k:round(a[max(0,math.ceil(q*len(a))-1)],3) for k,q in [('p50',.5),('p95',.95),('p99',.99),('max',1)]}
def load(path,mode):
 with path.open(encoding='utf-8-sig') as f:
  header=json.loads(next(f)); rows=[json.loads(l) for l in f if l.strip()]
 frames=sorted((r for r in rows if r[0]=='frame'),key=lambda r:r[1])
 segments=[]
 for r in frames:
  key=tuple(r[5:8])
  if not segments or segments[-1][0]!=key:segments.append((key,[]))
  segments[-1][1].append(r)
 seg=max((v for k,v in segments if k==(mode,1,SEED)),key=len)
 start,end=seg[0][1],seg[-1][2]
 selected=[r for r in rows if r[5:8]==[mode,1,SEED] and start<=r[1]<=end]
 return header,segments,seg,selected
def report(path,mode):
 h,segments,frames,rows=load(path,mode)
 def window(lo,hi):
  fs=[r for r in frames if r[1]>=lo and r[2]<=hi]
  rs=[r for r in rows if lo<=r[1]<hi]
  times=[(r[2]-r[1])/1000 for r in fs]
  ev=collections.defaultdict(list)
  for r in rs:ev[r[0]].append(r)
  events={}
  for name,items in ev.items():
   events[name]={'n':len(items),'ms':quant([(r[2]-r[1])/1000 for r in items]),'total_ms':round(sum(r[2]-r[1] for r in items)/1000,3)}
  worst=[]
  for f in sorted(fs,key=lambda r:r[2]-r[1],reverse=True)[:10]:
   # Events tagged with the frame in which they executed; frame interval precedes process callbacks.
   same=[r for r in rs if r[3]==f[3] and r[0]!='frame']
   worst.append({'frame':f[3],'ms':round((f[2]-f[1])/1000,3),'start_us':f[1], 'events':dict(collections.Counter(r[0] for r in same if r[0] in ('snapshot_world','snapshot_receive','rebuild','apply_brush','brush_commit_apply','liquid_step','liquid_receive','build_chunk','load','host_brush_request'))),'longest_spans_ms':sorted([(r[0],round((r[2]-r[1])/1000,3)) for r in same if r[2]>r[1]],key=lambda x:x[1],reverse=True)[:5]})
  return {'frames':len(fs),'seconds':round(sum(r[2]-r[1] for r in fs)/1e6,3),'frame_ms':quant(times),'over_ms':{str(t):sum(x>t for x in times) for t in (16.667,33.333,50,100)},'events':events,'worst_frames':worst}
 start,end=frames[0][1],frames[-1][2]
 return {'header':h,'segments':[{'key':k,'frames':len(v),'seconds':round((v[-1][2]-v[0][1])/1e6,3)} for k,v in segments], 'whole':window(start,end+1),'warm_90':window(start+30_000_000,min(end+1,start+120_000_000))},rows
a,ar=report(ROOT/('A-host-'+args.run+'.jsonl'),1)
b,br=report(ROOT/('B-client-'+args.run+'.jsonl'),2)
def key(r):
 f=r[8];return (f.get('peer'),f.get('request_id'),f.get('op_id'))
sent={key(r) for r in ar if r[0]=='brush_commit_send'}
applied=[key(r) for r in br if r[0]=='brush_commit_apply']
requests={r[8].get('request_id'):r[1] for r in br if r[0]=='brush_request_send'}
lat=[(r[1]-requests[r[8].get('request_id')])/1000 for r in br if r[0]=='brush_commit_apply' and key(r) in sent and r[8].get('peer')!=1 and r[8].get('request_id') in requests and r[1]>=requests[r[8].get('request_id')]]
def snapkey(r):
 f=r[8];return (f.get('x'),f.get('z'),f.get('version'))
ss=collections.Counter(snapkey(r) for r in ar if r[0]=='snapshot_send')
sr=collections.Counter(snapkey(r) for r in br if r[0]=='snapshot_receive')
matches={'brush_commits_host':len(sent),'client_commits':len(applied),'matched_client_commits':sum(k in sent for k in applied),'client_request_commit_ms':quant(lat),'client_request_commit_samples':len(lat),'snapshot_send':sum(ss.values()),'snapshot_receive':sum(sr.values()),'matched_snapshot_keys':len(ss.keys() & sr.keys()),'matched_snapshot_occurrences':sum((ss & sr).values())}
snapshots=[r for r in br if r[0]=='snapshot_world']
rebuilds=[r for r in br if r[0]=='rebuild']
rebuild_by_frame=collections.defaultdict(list)
for r in rebuilds:rebuild_by_frame[r[3]].append(r)
nested=[t for s in snapshots for t in rebuild_by_frame[s[3]] if s[1]<=t[1] and t[2]<=s[2]]
byframe=collections.defaultdict(set)
for r in br:byframe[r[3]].add(r[0])
frames=[r for r in br if r[0]=='frame']
detail={'snapshot_accepted':sum(r[8].get('accepted') is True for r in snapshots),
 'snapshot_versions':dict(collections.Counter(r[8].get('version') for r in snapshots)),
 'snapshot_nested_rebuilds':len(nested),
 'snapshot_nested_rebuild_ms':round(sum(r[2]-r[1] for r in nested)/1000,3),
 'snapshot_variant_bytes':sum(r[8].get('variant_bytes',0) for r in br if r[0]=='snapshot_receive'),
 'slow_frames':{}}
for threshold in (33.333,50,100):
 slow=[r for r in frames if (r[2]-r[1])/1000>threshold]
 detail['slow_frames'][str(threshold)]={'n':len(slow),**{event:sum(event in byframe[r[3]] for r in slow) for event in ('snapshot_world','apply_brush','rebuild')}}
out={'host':a,'client':b,'matching':matches,'client_detail':detail}
(ROOT/'analysis.json').write_text(json.dumps(out,ensure_ascii=False,indent=2),encoding='utf-8')
print('segments',a['segments'],b['segments'])
for role,d in [('host',a),('client',b)]:
 for w in ['whole','warm_90']:
  v=d[w];print(role,w,v['frames'],v['seconds'],v['frame_ms'],v['over_ms'])
  for n in ['snapshot_receive','snapshot_world','snapshot_send','rebuild','build_chunk','apply_brush','host_brush_request','brush_commit_apply','brush_request_send','liquid_step']:
   if n in v['events']:print(n,v['events'][n])
 print('worst',d['whole']['worst_frames'][:4])
print('matching',matches)
