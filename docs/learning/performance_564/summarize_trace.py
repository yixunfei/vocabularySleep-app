"""Validate complete full-queue timeline coverage; inclusive spans are not additive."""
import sys
import json,hashlib
from pathlib import Path
from collections import defaultdict
root=Path(sys.argv[1])
data=json.loads((root/'timeline.json').read_text())
events=sorted(data['traceEvents'],key=lambda e:e.get('ts',0))
stacks=defaultdict(list);asyncs=defaultdict(list);spans=[];unmatched=0;unmatched_learning=[]
for e in events:
 ph=e.get('ph');thread=(e.get('pid'),e.get('tid'))
 if ph=='X': spans.append(dict(name=e['name'],start=e['ts'],end=e['ts']+e['dur'],thread=thread))
 elif ph=='B': stacks[thread].append(e)
 elif ph in ('E','e'):
  pending=stacks[thread] if ph=='E' else asyncs[(e.get('pid'),e.get('cat'),e.get('id'))]
  if pending:
   start=pending.pop();spans.append(dict(name=start['name'],start=start['ts'],end=e['ts'],thread=thread))
  else:
   unmatched+=1
   if e.get('name','').startswith('learning.'):unmatched_learning.append(e.get('name'))
 elif ph=='b': asyncs[(e.get('pid'),e.get('cat'),e.get('id'))].append(e)
unfinished=[e['name'] for pending in [*stacks.values(),*asyncs.values()] for e in pending if e.get('name','').startswith('learning.')]
assert not unfinished and not unmatched_learning,(unfinished,unmatched_learning)
learning=[s for s in spans if s['name'].startswith('learning.')]
group=defaultdict(list)
for s in learning:group[s['name']].append(s['end']-s['start'])
page=json.loads((root/'full-queue-profile.json').read_text());assert page['failure'] is None
expected={'learning.page.'+name:1 for name in page['stagesMicros']}
expected.update({'learning.recovery.read_request':1,'learning.worker.read_recovery':1,'learning.recovery.register_request':2,'learning.worker.register_recovery':2,'learning.worker.commit_transaction':2,'learning.cold.backup':2,'learning.cold.worker_open':2,'learning.cold.backup_check':2})
for name,count in expected.items():assert len(group[name])==count,(name,len(group[name]),count)
summary={'events':len(events),'traceSha256':hashlib.sha256((root/'timeline.json').read_bytes()).hexdigest(),'coverage':{n:len(group[n]) for n in expected},'unfinishedLearning':unfinished,'unmatchedLearning':unmatched_learning,'unmatchedEngineEnds':unmatched,'durationsMicros':dict(group),'learningSpans':learning,'limitations':'Single traced Windows run. Nested spans overlap. Request includes scheduling, queueing and message copying, not pure transfer. Absolute trace timestamps share the VM monotonic clock. Full raw trace retained in marked diagnostic root.'}
d=root
(d/'full-queue-trace-summary.json').write_text(json.dumps(summary,indent=2)+'\n',encoding='utf-8',newline='\n')
print(json.dumps({'events':len(events),'durationsMicros':dict(group)},indent=2))
