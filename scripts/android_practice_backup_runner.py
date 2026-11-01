"""Android production backup/restore followed by two independent restarts."""
from contextlib import closing
import hashlib
import json
import sqlite3

from android_practice_fault_runner import verify_export
from run_android_practice_process_recovery import PACKAGE


def validate_processes(rows):
    if len(rows) != 3 or len({row['pid'] for row in rows}) != 3:
        raise RuntimeError('Expected three distinct backup/recovery processes')
    if len({row['session_id'] for row in rows}) != 1:
        raise RuntimeError('Backup recovery changed session identity')
    for row, count in zip(rows, [1, 2, 2]):
        if any(row.get(key) != count for key in ['cursor', 'receipts', 'events']):
            raise RuntimeError('Backup recovery has unexpected committed counters')
        if row.get('outbox') != 0 or row.get('tasks') != 1 or row.get('journal_mode') != 'wal':
            raise RuntimeError('Backup recovery has unexpected task or journal state')


def inspect_backup(path, expected_cursor):
    if not path.is_file():
        raise RuntimeError('Backup evidence database is missing')
    with closing(sqlite3.connect(path.as_uri() + '?mode=ro', uri=True)) as db:
        integrity = db.execute('PRAGMA integrity_check').fetchone()[0]
        goal_row = db.execute("SELECT value FROM settings WHERE key='learning_goal_v1'").fetchone()
        goal = json.loads(goal_row[0]) if goal_row else {}
        sessions = db.execute('SELECT cursor,total FROM practice_sessions').fetchall()
        receipts = db.execute('SELECT COUNT(*) FROM practice_answer_receipts').fetchone()[0]
        events = db.execute('SELECT COUNT(*) FROM word_memory_events').fetchone()[0]
        outbox = db.execute('SELECT COUNT(*) FROM practice_task_outbox').fetchone()[0]
        if (integrity != 'ok' or goal.get('targetWordCount') != 7
                or sessions != [(expected_cursor, 2)] or receipts != expected_cursor
                or events != expected_cursor or outbox != 0):
            raise RuntimeError('Export does not preserve the expected restored snapshot')
        return {'integrity': integrity, 'goal': goal, 'sessions': sessions,
                'receipts': receipts, 'events': events, 'outbox': outbox}


def run_backup(run):
    first = run.run_phase('backup', True)
    # Copy only the fixture marker, after confirmed process termination. The next
    # bootstrap must open the database before any host-side SQLite inspection.
    run.adb('shell', 'run-as', PACKAGE, 'cp', f'{run.remote_root}/backup.json',
            f'{run.remote_root}/first.json')
    rows = [first, run.run_phase('second', True), run.run_phase('verify', False)]
    validate_processes(rows)
    final = verify_export(run.root)
    restored = inspect_backup(run.root / 'device' / 'support' / 'vocabulary.db', 2)
    backups = list((run.root / 'device').rglob('vocabulary_process_test_*.db'))
    if len(backups) != 1:
        raise RuntimeError('Expected exactly one dedicated process_test snapshot')
    snapshot = inspect_backup(backups[0], 1)
    if snapshot['goal'] != restored['goal']:
        raise RuntimeError('Restarts changed the complete restored goal')
    snapshot['sha256'] = hashlib.sha256(backups[0].read_bytes()).hexdigest()
    run.write_json('result.json', {'status': 'passed', 'scenario': 'backup',
                                 'processes': rows, 'snapshot': snapshot,
                                 'restored': restored, 'export': final,
                                 'environment': run.metadata})
    print('PASS: Android background snapshot, rollback and two independent restarts', flush=True)
