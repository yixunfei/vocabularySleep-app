"""Do not accept same-process or mutated-state ownership evidence."""
import copy
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from android_practice_ownership_runner import validate_contender
from run_android_practice_process_recovery import AndroidRun


class OwnershipEvidenceTest(unittest.TestCase):
    def setUp(self):
        state = {
            'lease': [{'owner': 'sqlite-mutex-v1:11111111-1111-4111-8111-111111111111', 'writing': 0}],
            'sessions': [{'session_id': 's1', 'cursor': 0}],
            'practice_answer_receipts': 0, 'word_memory_events': 0, 'practice_task_outbox': 0,
        }
        self.ready = {'pid': 101, 'session_id': 's1'}
        self.row = {'pid': 202, 'rejected': True, 'error': 'database is locked',
                    'before': state, 'after': copy.deepcopy(state)}

    def test_valid_distinct_process_rejection(self):
        validate_contender(self.ready, self.row, 202)

    def test_missing_stale_or_same_process_evidence_is_rejected(self):
        for observed in [None, 0, -1, True, '202', 101, 303]:
            with self.subTest(observed=observed), self.assertRaises(RuntimeError):
                validate_contender(self.ready, self.row, observed)

    def test_mutated_or_unverified_database_state_is_rejected(self):
        for key, value in [('lease', []), ('sessions', [{'session_id': 's1', 'cursor': 1}]),
                           ('practice_answer_receipts', 1), ('word_memory_events', 1),
                           ('practice_task_outbox', 1)]:
            row = copy.deepcopy(self.row)
            row['after'][key] = value
            with self.subTest(key=key), self.assertRaises(RuntimeError):
                validate_contender(self.ready, row, 202)
            row['before'][key] = value
            with self.subTest(invalid_baseline=key), self.assertRaises(RuntimeError):
                validate_contender(self.ready, row, 202)

    def test_non_lock_failures_or_success_are_rejected(self):
        for key, value in [('rejected', False), ('error', 'missing plugin')]:
            with self.subTest(key=key), self.assertRaises(RuntimeError):
                validate_contender(self.ready, {**self.row, key: value}, 202)

    def test_ownership_definitions_select_breakpoint_without_quality_flow(self):
        run = AndroidRun.__new__(AndroidRun)
        run.remote_root = '/isolated/test'
        run.fault = None
        run.scenario = 'ownership'
        values = run.definitions('fault')
        self.assertIn('--dart-define=PRACTICE_PROCESS_TEST_BREAK=ownership', values)
        self.assertIn('--dart-define=PRACTICE_PROCESS_TEST_QUALITY=0', values)
