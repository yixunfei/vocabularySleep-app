"""Attribute answer latency to selected paired spans; never sum nested commits."""
import json
from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'performance_581'))
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'performance_617'))
from summarize_trace import learning_spans
from verify_answers import stats

NAMES = {'learning.writer.acquire','learning.submit.roundtrip',
         'learning.worker.commit_transaction','learning.publish.practice'}

def summarize(page, events):
    spans = learning_spans([e for e in events if e.get('name') in NAMES])
    assert len(spans)==400
    rows=[]
    for sample in page['samples']:
        stage=next(s for s in page['stageIntervals'] if s['name']==f"answer-{sample['index']}")
        selected=[s for s in spans if stage['startMicros']<=s['start']<stage['endMicros']]
        assert len(selected)==4 and {s['name'] for s in selected}==NAMES
        assert all(s['end']<=stage['endMicros'] for s in selected)
        by={s['name'].removeprefix('learning.'):s for s in selected}
        acquire,trip,commit,publish=[by[k] for k in ['writer.acquire','submit.roundtrip','worker.commit_transaction','publish.practice']]
        assert acquire['end']<=trip['start']<=commit['start']<=commit['end']<=trip['end']<=publish['start']
        ready=sample['startMicros']+sample['readyMicros']
        assert publish['end']<=ready
        rows.append(dict(index=sample['index'],readyMicros=sample['readyMicros'],
            acquireMicros=acquire['end']-acquire['start'],
            acquireToSubmitMicros=trip['start']-acquire['end'],
            roundtripMicros=trip['end']-trip['start'],commitMicros=commit['end']-commit['start'],
            publishToReadyMicros=ready-publish['end']))
    assert len(rows)==100
    keys=['readyMicros','acquireMicros','acquireToSubmitMicros','roundtripMicros','commitMicros','publishToReadyMicros']
    return dict(selectedPairedSpans=400,stats={k:stats([r[k] for r in rows]) for k in keys},
        slowSamples=[r for r in rows if r['readyMicros']>=100000],samples=rows,
        limits='Selected four names only, strict 100 complete groups. Worker commit is nested inside roundtrip; do not sum. Gaps include scheduling and uninstrumented work; not CPU attribution or disk root-cause proof.')

if __name__=='__main__':
    root=Path(sys.argv[1]);page=json.loads((root/'answer-repeat-profile.json').read_text(encoding='utf-8'))
    events=json.loads((root/'timeline.json').read_text(encoding='utf-8'))['traceEvents']
    result=summarize(page,events)
    (root/'answer-trace-summary.json').write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8',newline='\n')
    print(json.dumps({k:v for k,v in result.items() if k!='samples'},indent=2))
