"""Verify loaded-wordbook home transitions without calling them cold startup."""
import hashlib,json,sqlite3,sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'performance_617'))
from verify_answers import stats,validate_frames


def validate(page):
    assert page['failure'] is None and page['wordCount']==50000
    stages={s['name']:s for s in page['stageIntervals']}
    expected=['warmup-study','warmup-practice']+[f'repeat-{i}-{kind}' for i in range(25) for kind in ['study','practice']]
    samples=page['warmup']+page['samples']
    assert len(stages)==len(page['stageIntervals'])==len(samples)==52
    assert [s['name'] for s in samples]==expected and set(stages)==set(expected)
    previous_end=0
    for s in samples:
        stage=stages[s['name']];start,end=stage['startMicros'],stage['endMicros']
        assert start>=previous_end;previous_end=end
        assert s['bookId']==page['bookId'] and s['wordsVersion']==page['wordsVersion']
        assert s['sameLoadedScope'] is True
        assert start<=s['startMicros']<=end
        assert type(s['tapReturnedMicros']) is int and type(s['readyMicros']) is int
        assert 0<=s['tapReturnedMicros']<=s['readyMicros']<=end-start
        assert page['stagesMicros'][s['name']]==end-start
    result={}
    for kind in ['study','practice']:
        selected=[s for s in page['samples'] if s['name'].endswith('-'+kind)]
        timing=stats([s['readyMicros'] for s in selected]);assert timing['count']==25
        frame_page=dict(page,stageIntervals=[dict(stages[s['name']],name='answer-'+str(i)) for i,s in enumerate(selected)])
        result[kind]=dict(timing=timing,allUnder300ms=timing['maxMicros']<300000,
                         p95Under300ms=timing['p95Micros']<300000,frames=validate_frames(frame_page))
    return dict(groups=result,warmup=page['warmup'],thresholdMicros=300000,
                allSamplesPass=all(v['allUnder300ms'] for v in result.values()))


def verify(root,source):
    page=json.loads((root/'home-ready-profile.json').read_text(encoding='utf-8'))
    result=validate(page)
    db=sqlite3.connect((root/'support/vocabulary.db').as_uri()+'?mode=ro',uri=True)
    try:
        assert db.execute('select count(*) from words where wordbook_id=?',(page['bookId'],)).fetchone()==(50000,)
        path=db.execute('select path from wordbooks where id=?',(page['bookId'],)).fetchone()[0]
        assert Path(path).resolve()==source.resolve()
        assert db.execute('select count(*) from word_memory_events').fetchone()==(0,)
        for table in ['practice_answer_receipts','practice_writer_lease']:
            if db.execute('select 1 from sqlite_master where type=? and name=?',('table',table)).fetchone():
                assert db.execute(f'select count(*) from {table}').fetchone()==(0,)
        assert db.execute('pragma integrity_check').fetchall()==[('ok',)]
    finally:db.close()
    sha=hashlib.sha256(source.read_bytes()).hexdigest()
    assert sha==page['sourceSha256']=='33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d'
    result.update(bookId=page['bookId'],wordCount=50000,sourceSha256=sha,integrity='ok',
        summaryText=page['summaryText'],viewport=page['viewport'],
        initialRetainedWords=page['initialRetainedWords'],finalRetainedWords=page['finalRetainedWords'],
        limits='Loaded same AppState wordbook and one warmup pair, not a cached plan object or cold startup. Actual taps, no scrolling. 16ms readiness polling. Desktop only; no physical device/IME or peak memory claim.')
    return result

if __name__=='__main__':
    root=Path(sys.argv[1]);result=verify(root,Path(sys.argv[2]))
    (root/'home-ready-summary.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n',encoding='utf-8',newline='\n')
    print(json.dumps(result,ensure_ascii=False,indent=2))
