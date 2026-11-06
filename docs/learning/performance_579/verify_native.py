"""Read-only independent checks after the dense native process exits."""
import hashlib
import json
from pathlib import Path
import sqlite3
import sys

root = Path(sys.argv[1])
source = Path(sys.argv[2])
page = json.loads((root / 'dense-today-profile.json').read_text(encoding='utf-8'))
assert page['failure'] is None
expected = page['fixture']['expectedQueueIds']
assert len(expected) == len(set(expected)) == 100
sql = sqlite3.connect((root / 'support/vocabulary.db').as_uri() + '?mode=ro', uri=True)
try:
    count = lambda table: sql.execute(f'SELECT COUNT(*) FROM {table}').fetchone()[0]
    assert count('words') == count('progress') == 50000
    at = page['fixture']['lastPlayedAndNextReviewUtc']
    unchanged = sql.execute('SELECT COUNT(*) FROM progress WHERE times_played=2 '
        'AND times_correct=2 AND consecutive_correct=2 AND last_played=? AND next_review=?',
        [at, at]).fetchone()[0]
    assert unchanged == 50000
    queue = [r[0] for r in sql.execute('SELECT word_id FROM practice_session_queue ORDER BY question_index')]
    assert queue == expected
    sessions = sql.execute('SELECT cursor,total FROM practice_sessions').fetchall()
    assert sessions == [(0, 100)]
    definitions = sql.execute('SELECT definition_json,status FROM practice_session_recovery').fetchall()
    assert len(definitions) == 1
    definition, status = definitions[0]
    assert [w['id'] for w in json.loads(definition)['queue']] == expected
    assert status == 'paused'
    for table in ['practice_answer_receipts', 'word_memory_events', 'practice_writer_lease']:
        assert count(table) == 0
    assert sql.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
finally:
    sql.close()
source_hash = hashlib.sha256(source.read_bytes()).hexdigest()
assert source_hash == '33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d'
result = dict(root=str(root), words=50000, unchangedSyntheticProgress=unchanged,
    queueAndDefinitionIds=100, cursor=0, status=status, receipts=0, events=0,
    leaseCount=0, integrity='ok', sourceUnchanged=True, sourceSha256=source_hash)
(root / 'dense-today-independent.json').write_text(json.dumps(result, indent=2) + '\n',
    encoding='utf-8', newline='\n')
print(json.dumps(result, indent=2))
