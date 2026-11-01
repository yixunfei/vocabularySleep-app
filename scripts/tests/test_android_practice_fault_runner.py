"""Reject stale or incomplete VM hit evidence before terminating an app."""
import sys
from pathlib import Path
import unittest
import sqlite3
from contextlib import closing
import tempfile
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from android_practice_fault_runner import validate_fault_hit, verify_export
from run_android_practice_process_recovery import AndroidRun, device_vm_uri


class FaultEvidenceTest(unittest.TestCase):
    def test_valid_hit(self):
        validate_fault_hit({'pid': 123}, {'pid': 123, 'point': 'transaction',
                           'breakpoint': 'bp/1', 'isolate': 'i/1', 'line': 42,
                           'script': 'package:vocabulary_sleep_app/src/repositories/native_practice_session_ledger.dart'}, 'transaction')

    def test_stale_or_incomplete_hit_is_rejected(self):
        valid = {'pid': 123, 'point': 'transaction', 'breakpoint': 'bp/1',
                 'isolate': 'i/1', 'line': 42,
                 'script': 'package:vocabulary_sleep_app/src/repositories/native_practice_session_ledger.dart'}
        for key, value in [('pid', 456), ('point', 'ack'), ('breakpoint', None),
                           ('isolate', None), ('line', '42'), ('line', 0), ('line', True),
                           ('script', 'unrelated.dart')]:
            with self.subTest(key=key), self.assertRaises(RuntimeError):
                validate_fault_hit({'pid': 123}, {**valid, key: value}, 'transaction')


class FaultDefinitionTest(unittest.TestCase):
    def test_fault_disables_quality_workflow_and_retains_point_on_restart(self):
        run = AndroidRun.__new__(AndroidRun)
        run.remote_root = '/isolated/test'
        run.fault = 'transaction'
        for phase in ['fault', 'fault-verify']:
            definitions = run.definitions(phase)
            self.assertIn('--dart-define=PRACTICE_PROCESS_TEST_QUALITY=0', definitions)
            self.assertIn('--dart-define=PRACTICE_PROCESS_TEST_WORKFLOW=0', definitions)
            self.assertIn('--dart-define=PRACTICE_PROCESS_TEST_BREAK=transaction', definitions)
            self.assertIn(f'--dart-define=PRACTICE_PROCESS_TEST_PHASE={phase}', definitions)

    def test_default_quality_workflow_remains_enabled(self):
        run = AndroidRun.__new__(AndroidRun)
        run.remote_root = '/isolated/test'
        run.fault = None
        definitions = run.definitions('first')
        self.assertIn('--dart-define=PRACTICE_PROCESS_TEST_QUALITY=1', definitions)
        self.assertFalse(any('TEST_BREAK=' in value for value in definitions))


class DeviceVmEndpointTest(unittest.TestCase):
    def test_raw_vm_auth_is_retained(self):
        self.assertEqual(device_vm_uri('I flutter: The Dart VM service is listening on http://127.0.0.1:43305/token=/'),
                         'ws://127.0.0.1:43305/token=/ws')

    def test_missing_ambiguous_or_remote_log_is_rejected(self):
        prefix = 'The Dart VM service is listening on '
        for log in ['', prefix + 'http://remote:123/token/',
                    prefix + 'http://127.0.0.1:123/a/\n' + prefix + 'http://127.0.0.1:124/b/']:
            with self.subTest(log=log), self.assertRaises(ValueError):
                device_vm_uri(log)


class ExportVerificationTest(unittest.TestCase):
    def test_export_accepts_complete_state_and_rejects_extra_receipt(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            support = root / 'device' / 'support'
            support.mkdir(parents=True)
            with closing(sqlite3.connect(support / 'vocabulary.db')) as db:
                db.execute('PRAGMA journal_mode=WAL')
                for table in ['practice_answer_receipts', 'word_memory_events', 'practice_task_outbox']:
                    db.execute(f'CREATE TABLE {table}(id INTEGER)')
                db.execute('CREATE TABLE settings(key TEXT,value TEXT)')
                db.execute("INSERT INTO settings VALUES('practiceDashboard', ?)", ('{"history":[{}]}',))
                db.execute('CREATE TABLE practice_sessions(cursor INTEGER,total INTEGER)')
                db.execute('INSERT INTO practice_sessions VALUES(2,2)')
                for table in ['practice_answer_receipts', 'word_memory_events']:
                    db.executemany(f'INSERT INTO {table} VALUES(?)', [(1,), (2,)])
                db.commit()
                self.assertEqual(verify_export(root)['integrity'], 'ok')
                db.execute('INSERT INTO practice_answer_receipts VALUES(3)')
                db.commit()
                with self.assertRaises(RuntimeError):
                    verify_export(root)
                db.execute('DELETE FROM practice_answer_receipts WHERE id=3')
                db.execute("UPDATE settings SET value=? WHERE key='practiceDashboard'", ('{"history":[{},{}]}',))
                db.commit()
                with self.assertRaises(RuntimeError):
                    verify_export(root)

    def test_missing_export_is_not_created(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            with self.assertRaises(RuntimeError):
                verify_export(root)
            self.assertEqual(list(root.iterdir()), [])


class ForwardPidGuardTest(unittest.TestCase):
    def test_changed_pid_prevents_log_read_and_forward_creation(self):
        from types import SimpleNamespace
        run = AndroidRun.__new__(AndroidRun)
        calls = []
        def adb(*args):
            calls.append(args)
            return SimpleNamespace(stdout='456')
        run.adb = adb
        with self.assertRaises(RuntimeError):
            run.forward_fault_service({'pid': 123})
        self.assertEqual(calls, [('shell', 'pidof', 'group.zn.xianyushengxi')])
        self.assertFalse(hasattr(run, 'fault_forward'))
