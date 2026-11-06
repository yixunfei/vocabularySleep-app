"""Verify the complete queue and durable state after the native run exits."""
import hashlib
import json
from pathlib import Path
import sqlite3
import sys

root = Path(sys.argv[1])
source = Path(sys.argv[2])
report = json.loads((root/'full-queue-profile.json').read_text(encoding='utf-8'))
assert report['failure'] is None
sql = sqlite3.connect((root/'support/vocabulary.db').as_uri()+'?mode=ro', uri=True)
try:
    ids = [r[0] for r in sql.execute('SELECT id FROM words ORDER BY sort_index,id')]
    queue = [r[0] for r in sql.execute('SELECT word_id FROM practice_session_queue ORDER BY question_index')]
    assert len(ids) == 50000 and queue == ids
    sessions = sql.execute('SELECT session_id,cursor,total FROM practice_sessions').fetchall()
    assert sessions == [(report['sessionId'], 2, 50000)]
    definitions = sql.execute('SELECT definition_json,status FROM practice_session_recovery').fetchall()
    assert len(definitions) == 1
    definition, status = definitions[0]
    assert [w['id'] for w in json.loads(definition)['queue']] == ids
    assert status == 'paused'
    count = lambda t: sql.execute(f'SELECT COUNT(*) FROM {t}').fetchone()[0]
    assert count('practice_answer_receipts') == count('word_memory_events') == 2
    assert count('practice_writer_lease') == 0
    assert sql.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
finally:
    sql.close()
sha = hashlib.sha256(source.read_bytes()).hexdigest()
assert sha == '33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d'
result = dict(root=str(root), words=50000, queueAndDefinitionIds=50000,
    cursor=2, status=status, receipts=2, events=2, leaseCount=0,
    integrity='ok', sourceUnchanged=True, sourceSha256=sha)
(root/'full-queue-independent.json').write_text(json.dumps(result, indent=2)+'\n',
    encoding='utf-8', newline='\n')
print(json.dumps(result, indent=2))
