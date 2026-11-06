"""Locate synchronous today-plan work inside measured study home builds."""
import json,sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'performance_581'))
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'performance_617'))
from summarize_trace import learning_spans
from verify_answers import stats


def summarize(page,events):
    names={'learning.today.plan','learning.today.counts'}
    spans=learning_spans([e for e in events if e.get('name') in names]);rows=[]
    stages=[s for s in page['stageIntervals'] if s['name'].startswith('repeat-') and s['name'].endswith('-study')]
    assert len(stages)==25
    for stage in stages:
        frames=[f for f in page['frames'] if stage['startMicros']<=f['timestampsMicros']['buildStart']<stage['endMicros']]
        selected=[s for s in spans if stage['startMicros']<=s['start']<stage['endMicros']]
        assert len(selected)==2 and {s['name'] for s in selected}==names
        assert all(s['end']<=stage['endMicros'] for s in selected)
        rows.append(dict(stage=stage['name'],frames=len(frames),slowBuild=sum(f['buildMicros']>16667 for f in frames),spans=[dict(name=s['name'],durationMicros=s['end']-s['start'],insideBuild=any(f['timestampsMicros']['buildStart']<=s['start']<=s['end']<=f['timestampsMicros']['buildFinish'] for f in frames)) for s in selected]))
    return dict(rows=rows,planStats=stats([s['durationMicros'] for r in rows for s in r['spans'] if s['name']=='learning.today.plan']),allInsideBuild=all(s['insideBuild'] for r in rows for s in r['spans']),limits='Only paired today.plan/counts. Containment proves synchronous work occurred during build, not that it explains every microsecond.')

if __name__=='__main__':
    root=Path(sys.argv[1]);page=json.loads((root/'home-ready-profile.json').read_text(encoding='utf-8'))
    events=json.loads((root/'timeline.json').read_text(encoding='utf-8'))['traceEvents'];result=summarize(page,events)
    (root/'study-home-trace-summary.json').write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8',newline='\n')
    print(json.dumps({k:v for k,v in result.items() if k!='rows'},indent=2))
