from pathlib import Path
import json
import sqlite3
import statistics
import time
import shutil
import uuid
import argparse

parser = argparse.ArgumentParser(description='Read a closed real50k database; benchmark only a unique copy.')
parser.add_argument('source', type=Path)
parser.add_argument('output', type=Path)
args = parser.parse_args()
ROOT = args.output.resolve()
ROOT.mkdir(parents=True, exist_ok=False)
source = args.source.resolve()
copy = ROOT / ('evaluation-' + uuid.uuid4().hex + '.db')
shutil.copy2(source, copy)
c = sqlite3.connect(copy)
c.execute('PRAGMA foreign_keys=ON')
BOOK, SIZE = c.execute('SELECT wordbook_id, COUNT(*) FROM words GROUP BY wordbook_id ORDER BY COUNT(*) DESC LIMIT 1').fetchone()
assert SIZE == 50000
DAY = c.execute('SELECT MAX(created_at) FROM word_memory_events').fetchone()[0][:10]
ARGS = (BOOK, DAY + 'T00:00:00', '2026-11-03T00:00:00')
Q = "SELECT e.word_id, COUNT(*) AS answer_count FROM words w JOIN word_memory_events e ON e.word_id=w.id WHERE w.wordbook_id=? AND e.created_at>=? AND e.created_at<? AND e.event_kind IN ('remembered','weak') GROUP BY e.word_id"
EVENT = Q.replace('FROM words w JOIN word_memory_events e ON e.word_id=w.id', 'FROM word_memory_events e CROSS JOIN words w ON e.word_id=w.id')
PROBE = 'SELECT COUNT(*) FROM (SELECT 1 FROM word_memory_events WHERE created_at>=? AND created_at<? LIMIT 4096)'


def measure(action, expected):
    samples = []
    for i in range(30):
        start = time.perf_counter_ns()
        actual = action()
        elapsed = (time.perf_counter_ns() - start) / 1000
        assert actual == expected
        if i >= 5:
            samples.append(elapsed)
    return {'p50Micros': statistics.median(samples), 'p95Micros': sorted(samples)[23]}


def adaptive(args):
    count = c.execute(PROBE, args[1:]).fetchone()[0]
    return c.execute(EVENT if count < 4096 else Q, args).fetchall()


def scenario(name):
    cases = {'bookToday': ARGS, 'emptyBookToday': (1, *ARGS[1:]),
             'bookEmptyDay': (BOOK, '2030-01-01T00:00:00', '2030-01-02T00:00:00')}
    result = {'name': name, 'events': c.execute('SELECT COUNT(*) FROM word_memory_events').fetchone()[0], 'cases': {}}
    c.execute('DROP INDEX IF EXISTS idx_test_event_date_word_kind')
    c.commit()
    for label, args in cases.items():
        expected = c.execute(Q, args).fetchall()
        result['cases'][label] = {'rows': len(expected), 'original': measure(lambda: c.execute(Q, args).fetchall(), expected),
                                  'unindexedEventFirst': measure(lambda: c.execute(EVENT, args).fetchall(), expected)}
    used_before = c.execute('PRAGMA page_count').fetchone()[0] - c.execute('PRAGMA freelist_count').fetchone()[0]
    start = time.perf_counter_ns()
    c.execute('CREATE INDEX idx_test_event_date_word_kind ON word_memory_events(created_at,word_id,event_kind)')
    c.commit()
    result['createIndexMicros'] = (time.perf_counter_ns() - start) / 1000
    used_after = c.execute('PRAGMA page_count').fetchone()[0] - c.execute('PRAGMA freelist_count').fetchone()[0]
    result['indexBytes'] = (used_after - used_before) * c.execute('PRAGMA page_size').fetchone()[0]
    for label, args in cases.items():
        expected = c.execute(Q, args).fetchall()
        result['cases'][label].update({
            'indexedOriginal': measure(lambda: c.execute(Q, args).fetchall(), expected),
            'indexedEventFirst': measure(lambda: c.execute(EVENT, args).fetchall(), expected),
            'indexedAdaptive': measure(lambda: adaptive(args), expected),
            'eventPlan': [r[3] for r in c.execute('EXPLAIN QUERY PLAN ' + EVENT, args)],
        })
    return result


out = {'source': str(source), 'copy': str(copy), 'sqlite': sqlite3.sqlite_version, 'wordbookId': BOOK, 'wordCount': SIZE,
       'note': 'Python diagnostic only, 5 warmups/25 samples; later scenarios contain synthetic events, not additional real words.', 'scenarios': []}
out['scenarios'].append(scenario('real50k_1560_events'))
ids = [r[0] for r in c.execute('SELECT id FROM words WHERE wordbook_id=? ORDER BY id', [BOOK])]
c.executemany('INSERT INTO word_memory_events(word_id,event_kind,created_at) VALUES (?,?,?)',
              ((ids[i % len(ids)], 'remembered', '2025-01-01T12:00:00') for i in range(100000)))
c.commit()
out['scenarios'].append(scenario('synthetic_100k_old_events'))
c.execute("INSERT INTO words(wordbook_id,word,search_word,search_word_compact) VALUES (1,'diagnostic_only_other_book','diagnostic_only_other_book','diagnostic_only_other_book')")
other = c.execute('SELECT last_insert_rowid()').fetchone()[0]
c.executemany('INSERT INTO word_memory_events(word_id,event_kind,created_at) VALUES (?,?,?)',
              ((other, 'remembered', DAY + 'T12:00:00') for _ in range(100000)))
c.commit()
out['scenarios'].append(scenario('synthetic_100k_other_book_today'))
# Both write measurements roll back exactly the same 10k insert workload.
out['insert10kTransactionMicros'] = {}
for indexed in [True, False]:
    if not indexed:
        c.execute('DROP INDEX idx_test_event_date_word_kind')
        c.commit()
    samples = []
    for _ in range(5):
        c.execute('BEGIN')
        start = time.perf_counter_ns()
        c.executemany('INSERT INTO word_memory_events(word_id,event_kind,created_at) VALUES (?,?,?)',
                      ((ids[i % len(ids)], 'weak', DAY + 'T13:00:00') for i in range(10000)))
        samples.append((time.perf_counter_ns() - start) / 1000)
        c.rollback()
    out['insert10kTransactionMicros']['indexed' if indexed else 'original'] = {'samples': samples, 'median': statistics.median(samples), 'excludesCommit': True}
out['integrity'] = c.execute('PRAGMA integrity_check').fetchone()[0]
assert out['integrity'] == 'ok'
(ROOT / 'evaluation.json').write_text(json.dumps(out, indent=2) + '\n', encoding='utf-8')
print(json.dumps(out, indent=2))
c.close()
