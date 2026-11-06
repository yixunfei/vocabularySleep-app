"""Reuse frame validation and independently verify each explicit search scope."""
import hashlib
import importlib.util
import json
from pathlib import Path
import sqlite3
import sys

spec=importlib.util.spec_from_file_location('prefix_frames',
    Path(__file__).resolve().parents[1]/'performance_606/summarize_prefix.py')
frames=importlib.util.module_from_spec(spec);spec.loader.exec_module(frames)


def scope_sql(data):
    scope=data['scope'];book=data['wordbookId']
    expected_query='的' if scope=='meaning' else '' if scope in ('loaded','deferred') else 'a'
    assert data['query']==expected_query
    assert data['mode']==('word' if scope in ('loaded','deferred') else scope)
    clauses={
        'loaded':('wordbook_id=?',[book]),
        'deferred':('wordbook_id=?',[book]),
        'word':('wordbook_id=? AND search_word LIKE ?',[book,'%a%']),
        'meaning':("wordbook_id=? AND (COALESCE(search_meaning,'') LIKE ? OR COALESCE(search_details,'') LIKE ?)",[book,'%的%','%的%']),
        'fuzzy':("wordbook_id=? AND (search_word_compact LIKE ? OR COALESCE(search_details_compact,'') LIKE ?)",[book,'%a%','%a%']),
        'all':("wordbook_id=? AND (search_word LIKE ? OR COALESCE(search_meaning,'') LIKE ? OR COALESCE(search_details,'') LIKE ?)",[book,'%a%','%a%','%a%']),
    }
    assert scope in clauses
    return clauses[scope]


def summarize(data):
    scope_sql(data)
    deferred=data['scope']=='deferred'
    assert type(data['scopeCount']) is int and 100<data['scopeCount']<=50000
    for sample in data['samples']:
        assert sample['referenceOffset']==min(sample['offset'],data['scopeCount']-1)
        assert sample['bookLoaded'] is (not deferred)
        assert sample['mainWordCount']==(0 if deferred else 50000)
    result=frames.summarize(data,unindexed=deferred)
    result.update(scope=data['scope'],query=data['query'],mode=data['mode'],
        scopeCount=data['scopeCount'],deferredStayedUnloaded=deferred)
    return result


if __name__=='__main__':
    root,source=Path(sys.argv[1]),Path(sys.argv[2])
    data=json.loads((root/'prefix-jump-profile.json').read_text(encoding='utf-8'))
    result=summarize(data)
    where,params=scope_sql(data)
    db=sqlite3.connect((root/'support/vocabulary.db').as_uri()+'?mode=ro',uri=True)
    try:
        assert db.execute('SELECT COUNT(*) FROM words WHERE wordbook_id=?',(data['wordbookId'],)).fetchone()==(50000,)
        assert db.execute(f'SELECT COUNT(*) FROM words WHERE {where}',params).fetchone()==(data['scopeCount'],)
        for sample in data['samples']:
            prefix=db.execute(f'SELECT search_word_compact FROM words WHERE {where} '
                'ORDER BY sort_index,id LIMIT 1 OFFSET ?',[*params,sample['referenceOffset']]).fetchone()[0]
            assert prefix==sample['prefix']
            target=db.execute(f'SELECT id FROM words WHERE {where} AND search_word_compact LIKE ? '
                'ORDER BY sort_index,id LIMIT 1',[*params,prefix+'%']).fetchone()[0]
            assert target==sample['id']
        assert db.execute('PRAGMA integrity_check').fetchall()==[('ok',)]
    finally:db.close()
    sha=hashlib.sha256(source.read_bytes()).hexdigest()
    assert sha=='33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d'
    result.update(words=50000,sqlTargetsVerified=40,integrity='ok',sourceSha256=sha)
    (root/'scoped-prefix-summary.json').write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8',newline='\n')
    print(json.dumps(result,indent=2))
