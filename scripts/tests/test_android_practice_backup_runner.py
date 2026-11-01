"""Backup evidence must establish rollback, stable identity and exact replay."""
from contextlib import closing
import copy
import json
from pathlib import Path
import sqlite3
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from android_practice_backup_runner import inspect_backup, validate_processes
from run_android_practice_process_recovery import AndroidRun


class BackupEvidenceTest(unittest.TestCase):
    def test_three_process_identity_and_counters_are_required(self):
        rows = [dict(pid=i, session_id='same', cursor=n, receipts=n, events=n,
                     outbox=0, tasks=1, journal_mode='wal')
                for i, n in enumerate([1, 2, 2], 1)]
        validate_processes(rows)
        for key, value in [('pid', 1), ('session_id', 'other'), ('cursor', 1),
                           ('receipts', 3), ('events', 3), ('outbox', 1),
                           ('tasks', 0), ('journal_mode', 'delete')]:
            bad = copy.deepcopy(rows)
            bad[-1][key] = value
            with self.subTest(key=key), self.assertRaises(RuntimeError):
                validate_processes(bad)

    def test_backup_definitions_survive_each_restart(self):
        run = AndroidRun.__new__(AndroidRun)
        run.remote_root = '/isolated/test'
        run.fault = None
        run.scenario = 'backup'
        for phase in ['backup', 'second', 'verify']:
            values = run.definitions(phase)
            for key, value in [('PHASE', phase), ('SCENARIO', 'backup'),
                               ('QUALITY', '0'), ('WORKFLOW', '0')]:
                self.assertIn(f'--dart-define=PRACTICE_PROCESS_TEST_{key}={value}', values)

    def test_snapshot_goal_and_committed_position_cannot_drift(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory).resolve() / 'snapshot.db'
            with closing(sqlite3.connect(path)) as db:
                db.execute('CREATE TABLE settings(key TEXT,value TEXT)')
                db.execute("INSERT INTO settings VALUES('learning_goal_v1', ?)",
                           (json.dumps({'targetWordCount': 7}),))
                db.execute('CREATE TABLE practice_sessions(cursor INTEGER,total INTEGER)')
                db.execute('INSERT INTO practice_sessions VALUES(1,2)')
                for table in ['practice_answer_receipts', 'word_memory_events', 'practice_task_outbox']:
                    db.execute(f'CREATE TABLE {table}(id INTEGER)')
                for table in ['practice_answer_receipts', 'word_memory_events']:
                    db.execute(f'INSERT INTO {table} VALUES(1)')
                db.commit()
                self.assertEqual(inspect_backup(path, 1)['receipts'], 1)
                with self.assertRaises(RuntimeError):
                    inspect_backup(path, 2)
                db.execute("UPDATE settings SET value=?", (json.dumps({'targetWordCount': 12}),))
                db.commit()
                with self.assertRaises(RuntimeError):
                    inspect_backup(path, 1)

    def test_missing_snapshot_is_not_created(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory).resolve() / 'missing.db'
            with self.assertRaises(RuntimeError):
                inspect_backup(path, 1)
            self.assertFalse(path.exists())
