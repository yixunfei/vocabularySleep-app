"""Validate observed milestones without inventing exact SQL/build timestamps."""
import json
from pathlib import Path
import sys


def summarize(data):
    assert data['failure'] is None and len(data['samples'])==25
    rows=[]
    for s in data['samples']:
        ready=s['readyMicros'];tap=s['tapReturnedMicros']
        selected=s['selectedObservedMicros'];mounted=s['rowMountedObservedMicros']
        gone=s['dialogGoneObservedMicros'];present=s['dialogPresentAtReady']
        assert type(present) is bool and type(s['polls']) is int and s['polls']>=1
        assert all(type(v) is int for v in [ready,tap,selected,mounted])
        assert 0<=tap<=mounted<=ready and 0<=selected<=ready
        if gone is None:
            assert present
        else:
            assert type(gone) is int and tap<=gone<=ready and not present
        rows.append(dict(stage=s['stage'],readyMicros=ready,tapReturnedMicros=tap,
            selectedObservedMicros=selected,rowMountedObservedMicros=mounted,
            mountedToHitObservedMicros=ready-mounted,dialogGoneObservedMicros=gone,
            dialogPresentAtReady=present,polls=s['polls']))
    return dict(samples=rows,limits='Listener/poll observations include scheduling and finder cost; not exact SQL/build time. No production behavior changed.')


if __name__=='__main__':
    root=Path(sys.argv[1])
    result=summarize(json.loads((root/'prefix-jump-profile.json').read_text(encoding='utf-8')))
    (root/'prefix-readiness.json').write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8',newline='\n')
    print(json.dumps(result,indent=2))
