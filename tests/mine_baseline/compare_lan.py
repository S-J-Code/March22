import json,pathlib
root=pathlib.Path(__file__).parent/'results'
out=[]
for run in ('01','02','03'):
 d=json.loads((root/('lan'+run)/'analysis.json').read_text(encoding='utf-8'))
 row={'run':run,'seed':d['client']['segments'][-1]['key'][2]}
 for role in ('host','client'):
  w=d[role]['whole']
  row[role]={'seconds':w['seconds'],'frames':w['frames'],'frame_ms':w['frame_ms'],
   'over_ms':w['over_ms'],'over_50_per_min':round(w['over_ms']['50']*60/w['seconds'],2)}
 row['snapshots']=d['client_detail']['snapshot_accepted']
 row['snapshot_rebuilds']=d['client_detail']['snapshot_nested_rebuilds']
 row['request_commit_ms']=d['matching']['client_request_commit_ms']
 out.append(row)
(root/'lan_comparison.json').write_text(json.dumps(out,ensure_ascii=False,indent=2),encoding='utf-8')
for r in out:print(r['run'],r['host']['over_50_per_min'],r['client']['over_50_per_min'])
