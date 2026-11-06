"""Verify first visits to 25 distinct distant regions, not cold disk caches."""
import hashlib
import importlib.util
import json
from pathlib import Path
import sqlite3
import sys

spec=importlib.util.spec_from_file_location('frames',Path(__file__).resolve().parents[1]/'performance_606/summarize_prefix.py')
frames=importlib.util.module_from_spec(spec);spec.loader.exec_module(frames)
OFFSETS=[1500+1900*((i*7)%25) for i in range(25)]


def summarize(data):
    assert data['targetSet']=='scattered' and data['scope']=='deferred'
    assert data['query']=='' and data['mode']=='word' and data['scopeCount']==50000
    samples=data['samples']
    stages=frames.validate_stages(data,[f'jump_0_{o}' for o in OFFSETS],unindexed=True)
    for sample,offset in zip(samples,OFFSETS):
        assert sample['offset']==offset and sample['round']==0
        assert offset<=sample['referenceOffset']<offset+64
        assert abs(sample['actualOffset']-sample['referenceOffset'])<=64
        assert sample['prefix'] and sample['bookLoaded'] is False and sample['mainWordCount']==0
    assert len({s['id'] for s in samples})==25
    positions=sorted(s['actualOffset'] for s in samples)
    assert all(b-a>=1500 for a,b in zip(positions,positions[1:]))
    values=sorted(s['readyMicros'] for s in samples)
    return dict(stages=stages,readyMicros=dict(n=25,p50=values[12],p95=values[23],maximum=values[-1]),
        deferredStayedUnloaded=True,limits=data['limits'])


if __name__=='__main__':
    root,source=Path(sys.argv[1]),Path(sys.argv[2])
    data=json.loads((root/'prefix-jump-profile.json').read_text(encoding='utf-8'))
    result=summarize(data)
    db=sqlite3.connect((root/'support/vocabulary.db').as_uri()+'?mode=ro',uri=True)
    try:
        book=data['wordbookId']
        assert db.execute('SELECT COUNT(*) FROM words WHERE wordbook_id=?',(book,)).fetchone()==(50000,)
        for s in data['samples']:
            prefix=db.execute('SELECT search_word_compact FROM words WHERE wordbook_id=? ORDER BY sort_index,id LIMIT 1 OFFSET ?',
                (book,s['referenceOffset'])).fetchone()[0]
            assert prefix==s['prefix']
            target=db.execute('SELECT id,sort_index FROM words WHERE wordbook_id=? AND search_word_compact LIKE ? ORDER BY sort_index,id LIMIT 1',
                (book,prefix+'%')).fetchone()
            assert target[0]==s['id']
            rank=db.execute('SELECT COUNT(*) FROM words WHERE wordbook_id=? AND (sort_index,id)<(?,?)',
                (book,target[1],target[0])).fetchone()[0]
            assert rank==s['actualOffset']
        assert db.execute('PRAGMA integrity_check').fetchall()==[('ok',)]
    finally:db.close()
    sha=hashlib.sha256(source.read_bytes()).hexdigest()
    assert sha=='33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d'
    result.update(words=50000,sqlTargetsVerified=25,integrity='ok',sourceSha256=sha)
    (root/'prefix-jump-summary.json').write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8',newline='\n')
    print(json.dumps(result,indent=2))
