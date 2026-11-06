"""Verify 40 actual dialog stages and independently recheck target SQL."""
import hashlib
import json
from pathlib import Path
import sqlite3
import sys


def validate_stages(data, expected, *, unindexed=False):
    assert data['failure'] is None
    samples, intervals = data['samples'], data['stageIntervals']
    assert len(samples) == len(intervals) == len(expected)
    assert [s['stage'] for s in samples] == expected
    assert [s['name'] for s in intervals] == expected
    seen=set()
    for f in data['frames']:
        t=f['timestampsMicros']
        assert t['buildFinish']-t['buildStart']==f['buildMicros']
        assert t['rasterFinish']-t['rasterStart']==f['rasterMicros']
        assert f['deliveredAtMicros']>=t['rasterFinish']
        assert f['frameNumber'] not in seen
        seen.add(f['frameNumber'])
    stages=[]
    previous=data['captureStartMicros']
    for sample,stage in zip(samples,intervals):
        start,end=stage['startMicros'],stage['endMicros']
        assert previous<=start<end
        previous=end
        assert sample['id']==sample['observedId']
        assert 0<sample['readyMicros']<=end-start
        if unindexed:
            assert sample['retainedWords'] is None
        else:
            assert 0<=sample['retainedWords']<=240
        frames=[f for f in data['frames'] if start<=f['timestampsMicros']['buildStart']<end]
        assert frames
        stages.append(dict(name=stage['name'],frames=len(frames),
            slowBuilds=sum(f['buildMicros']>16667 for f in frames),
            slowRasters=sum(f['rasterMicros']>16667 for f in frames),
            maxBuildMicros=max(f['buildMicros'] for f in frames),
            maxRasterMicros=max(f['rasterMicros'] for f in frames)))
    return stages


def summarize(data, *, unindexed=False):
    expected=[f'jump_{r}_{o}' for r in range(20) for o in [0,49000]]
    stages=validate_stages(data, expected, unindexed=unindexed)
    samples=data['samples']
    ready={}
    for offset in [0,49000]:
        values=sorted(s['readyMicros'] for s in samples if s['offset']==offset)
        assert len(values)==20
        ready[str(offset)]=dict(n=20,p50=values[9],p95=values[18],maximum=values[-1])
    return dict(stages=stages,readyMicros=ready,
        maxRetainedWords=None if unindexed else max(s['retainedWords'] for s in samples),
        limits=data['limits'])


if __name__=='__main__':
    root,source=Path(sys.argv[1]),Path(sys.argv[2])
    data=json.loads((root/'prefix-jump-profile.json').read_text(encoding='utf-8'))
    result=summarize(data)
    db=sqlite3.connect((root/'support/vocabulary.db').as_uri()+'?mode=ro',uri=True)
    try:
        book=data['wordbookId']
        assert db.execute('SELECT COUNT(*) FROM words WHERE wordbook_id=?',(book,)).fetchone()==(50000,)
        for sample in data['samples']:
            pattern=db.execute('SELECT search_word_compact FROM words WHERE wordbook_id=? '
                'ORDER BY sort_index,id LIMIT 1 OFFSET ?',(book,sample['offset'])).fetchone()[0]
            assert sample['prefix']==pattern
            target=db.execute('SELECT id FROM words WHERE wordbook_id=? AND search_word_compact LIKE ? '
                'ORDER BY sort_index,id LIMIT 1',(book,pattern+'%')).fetchone()[0]
            assert sample['id']==target
        assert db.execute('PRAGMA integrity_check').fetchall()==[('ok',)]
    finally: db.close()
    sha=hashlib.sha256(source.read_bytes()).hexdigest()
    assert sha=='33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d'
    result.update(sourceSha256=sha,words=50000,integrity='ok',sqlTargetsVerified=40)
    (root/'prefix-jump-summary.json').write_text(json.dumps(result,indent=2)+'\n',
        encoding='utf-8',newline='\n')
    print(json.dumps(result,indent=2))
