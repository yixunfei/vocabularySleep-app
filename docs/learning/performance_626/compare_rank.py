"""Read-only rank-query alternative; no cache/schema mutation."""
import hashlib
import json
import math
import re
import sqlite3
import statistics
import sys
import time
from pathlib import Path


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def main(database, output):
    before = digest(database)
    source = Path('lib/src/services/database_service_wordbook_query.dart').read_text(encoding='utf-8')
    columns = re.search(r"_wordEntryLiteSelectColumns = '''(.*?)'''", source, re.S).group(1)
    fields = [column.strip() for column in columns.split(',')]
    plain = f'SELECT {columns} FROM words WHERE wordbook_id=? ORDER BY sort_index,id LIMIT ? OFFSET ?'
    deferred = f'''SELECT {','.join('w.' + field for field in fields)}
        FROM (SELECT id,sort_index FROM words WHERE wordbook_id=?
              ORDER BY sort_index,id LIMIT ? OFFSET ?) AS page
        JOIN words AS w ON w.id=page.id ORDER BY page.sort_index,page.id'''
    connection = sqlite3.connect(database.resolve().as_uri() + '?mode=ro', uri=True)
    connection.execute('PRAGMA query_only=ON')
    book, count = connection.execute('SELECT wordbook_id,count(*) FROM words GROUP BY wordbook_id ORDER BY count(*) DESC').fetchone()
    assert count == 50000
    pages = 0
    for offset in range(0, count, 60):
        args = (book, 60, offset)
        assert connection.execute(plain, args).fetchall() == connection.execute(deferred, args).fetchall(), offset
        pages += 1
    groups = []
    for offset in (0, 24000, 48000, 49980):
        args = (book, 60, offset)
        samples = {'plain': [], 'deferred': []}
        queries = {'plain': plain, 'deferred': deferred}
        for _ in range(5):
            for sql in queries.values():
                connection.execute(sql, args).fetchall()
        for iteration in range(25):
            order = ('plain', 'deferred') if iteration % 2 == 0 else ('deferred', 'plain')
            for name in order:
                start = time.perf_counter_ns()
                connection.execute(queries[name], args).fetchall()
                samples[name].append((time.perf_counter_ns() - start) / 1000)
        results = {}
        for name, sql in queries.items():
            steps = [0]
            def tick():
                steps[0] += 1
                return 0
            connection.set_progress_handler(tick, 1)
            connection.execute(sql, args).fetchall()
            connection.set_progress_handler(None, 0)
            values = samples[name]
            results[name] = {'samplesMicros': values, 'p50Micros': statistics.median(values),
                             'p95Micros': sorted(values)[math.ceil(len(values) * .95) - 1],
                             'vmSteps': steps[0], 'queryPlan': connection.execute('EXPLAIN QUERY PLAN ' + sql, args).fetchall(),
                             'opcodes': connection.execute('EXPLAIN ' + sql, args).fetchall()}
        groups.append({'offset': offset, 'queries': results})
    assert connection.execute('PRAGMA integrity_check').fetchone() == ('ok',)
    connection.close()
    assert digest(database) == before
    result = {'database': str(database), 'sha256': before, 'sqliteVersion': sqlite3.sqlite_version,
              'pagesCompared': pages, 'wordCount': count, 'fields': fields, 'groups': groups,
              'limits': 'Warm host Python SQLite; timings exclude progress handler. No native/mobile performance or removal of rank scanning is implied.'}
    output.write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n', encoding='utf-8', newline='\n')
    print(json.dumps([{'offset': group['offset'], **{name: {key: values[key] for key in ('p50Micros', 'p95Micros', 'vmSteps')} for name, values in group['queries'].items()}} for group in groups], indent=2))


if __name__ == '__main__':
    main(Path(sys.argv[1]), Path(sys.argv[2]))
