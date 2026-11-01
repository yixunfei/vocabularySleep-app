"""Ensure Android recovery checks preserve unrelated devices and processes."""

import importlib.util
import json
from pathlib import Path
from types import SimpleNamespace
import unittest


SOURCE = Path(__file__).resolve().parents[1] / 'run_android_practice_process_recovery.py'
SPEC = importlib.util.spec_from_file_location('android_practice_controller', SOURCE)
controller = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(controller)


class FakeDevice:
    def __init__(self):
        self.avd = 'dedicated-test'
        self.emulator = '1'
        self.installed = False
        self.pid = '123'
        self.cmdline = controller.PACKAGE + '\0'
        self.stopped = False
        self.marker = None

    def __call__(self, *command, **options):
        if command == ('emu', 'avd', 'name'):
            output = self.avd + '\nOK\n'
        elif command == ('shell', 'getprop', 'ro.kernel.qemu'):
            output = self.emulator
        elif command[:4] == ('shell', 'pm', 'list', 'packages'):
            output = f'package:{controller.PACKAGE}\n' if self.installed else ''
        elif command == ('shell', 'pidof', controller.PACKAGE):
            output = self.pid
        elif command[:4] == ('exec-out', 'run-as', controller.PACKAGE, 'cat'):
            output = self.cmdline
        elif command[:4] == ('shell', 'run-as', controller.PACKAGE, 'cat'):
            return SimpleNamespace(
                stdout=self.marker or 'cat: missing marker: No such file or directory',
                returncode=0 if self.marker is not None else 1,
            )
        elif command == ('shell', 'am', 'force-stop', controller.PACKAGE):
            self.stopped = True
            self.pid = ''
            output = ''
        else:
            raise AssertionError(f'Unexpected device mutation/query: {command}')
        return SimpleNamespace(stdout=output, returncode=0)


class AndroidControllerSafetyTest(unittest.TestCase):
    def setUp(self):
        self.device = FakeDevice()
        self.run = controller.AndroidRun.__new__(controller.AndroidRun)
        self.run.adb = self.device
        self.run.avd = 'dedicated-test'
        self.run.remote_root = controller.REMOTE_BASE + '/test'
        self.markers = {}
        self.run.write_json = lambda name, row: self.markers.update({name: row})

    def test_absent_marker_remains_pending_without_parsing_adb_error_as_json(self):
        self.assertIsNone(self.run.marker('first'))
        self.assertEqual(self.markers, {})

    def test_atomic_json_marker_is_retained_as_evidence(self):
        self.device.marker = '{"pid":123,"cursor":2}'
        self.assertEqual(self.run.marker('first'), {'pid': 123, 'cursor': 2})
        self.assertEqual(self.markers['first.json']['pid'], 123)

    def test_missing_failed_save_marker_does_not_release_lock(self):
        self.assertFalse(self.run.release_failed_save())

    def test_premature_published_save_counters_prevent_lock_release(self):
        counters = dict.fromkeys(['cursor', 'receipts', 'events', 'tasks', 'outbox', 'reviewed'], 0)
        for name in counters:
            with self.subTest(counter=name):
                self.device.marker = json.dumps({**counters, name: 1})
                with self.assertRaises(RuntimeError):
                    self.run.release_failed_save()

    def test_other_avd_is_preserved(self):
        self.device.avd = 'another-project'
        with self.assertRaises(RuntimeError):
            self.run.verify_device()
        self.assertFalse(self.device.stopped)

    def test_physical_device_is_refused(self):
        self.device.emulator = '0'
        with self.assertRaises(RuntimeError):
            self.run.verify_device()
        self.assertFalse(self.device.stopped)

    def test_existing_app_data_prevents_preparation(self):
        self.device.installed = True
        with self.assertRaises(RuntimeError):
            self.run.verify_device()
        self.assertTrue(self.device.installed)
        self.assertFalse(self.device.stopped)

    def test_missing_changed_or_ambiguous_pid_cannot_be_stopped(self):
        for current in ['', '456', '123 456']:
            with self.subTest(pid=current):
                self.device.pid = current
                with self.assertRaises(RuntimeError):
                    self.run.stop_marked_app({'pid': 123})
                self.assertFalse(self.device.stopped)

    def test_pid_reused_by_other_package_cannot_be_stopped(self):
        self.device.cmdline = 'another.project\0'
        with self.assertRaises(RuntimeError):
            self.run.stop_marked_app({'pid': 123})
        self.assertFalse(self.device.stopped)

    def test_verified_test_process_is_stopped_and_death_checked(self):
        self.run.stop_marked_app({'pid': 123})
        self.assertTrue(self.device.stopped)
        self.assertEqual(self.device.pid, '')


class ForwardedVmSafetyTest(unittest.TestCase):
    def test_authentication_path_and_query_are_preserved(self):
        self.assertEqual(controller.forwarded_vm_uri('ws://127.0.0.1:123/a-token=/ws?x=1', '4321'),
                         'ws://127.0.0.1:4321/a-token=/ws?x=1')

    def test_external_or_invalid_endpoints_are_rejected(self):
        for uri in ['ws://example.com:123/ws', 'http://localhost:123/ws',
                    'ws://user@localhost:123/ws', 'ws://localhost/ws',
                    'ws://localhost:0/ws', 'ws://localhost:99999/ws']:
            with self.subTest(uri=uri), self.assertRaises(ValueError):
                controller.forwarded_vm_uri(uri, 4321)

    def test_invalid_forward_ports_are_rejected(self):
        for port in ['0', '-1', '65536', 'abc', '１２３', '123 extra']:
            with self.subTest(port=port), self.assertRaises(ValueError):
                controller.forwarded_vm_uri('ws://localhost:123/ws', port)

    def test_cleanup_removes_only_owned_forward_once(self):
        run = controller.AndroidRun.__new__(controller.AndroidRun)
        calls = []
        run.adb = lambda *args: calls.append(args)
        run.fault_forward = 'tcp:4321'
        run.close_fault_forward()
        run.close_fault_forward()
        self.assertEqual(calls, [('forward', '--remove', 'tcp:4321')])


if __name__ == '__main__':
    unittest.main()
