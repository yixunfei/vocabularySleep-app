"""Run the isolated Windows app recovery test; preserve its DB and logs."""

import ctypes
from ctypes import wintypes
import argparse
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import time
import uuid


REPO = Path(__file__).resolve().parent.parent
BASE = (REPO / 'build' / 'practice_process_runs').resolve()
TARGET = 'integration_test/practice_process_recovery_test.dart'


def terminate_marked_app(marker):
    data = json.loads(marker.read_text(encoding='utf-8'))
    pid = data['pid']
    expected = Path(data['executable']).resolve()
    if not expected.is_relative_to((REPO / 'build' / 'windows').resolve()):
        raise RuntimeError(f'Refusing to terminate outside Windows build: {expected}')

    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    kernel.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
    kernel.OpenProcess.restype = wintypes.HANDLE
    kernel.QueryFullProcessImageNameW.argtypes = [
        wintypes.HANDLE, wintypes.DWORD, wintypes.LPWSTR, ctypes.POINTER(wintypes.DWORD)
    ]
    kernel.QueryFullProcessImageNameW.restype = wintypes.BOOL
    kernel.TerminateProcess.argtypes = [wintypes.HANDLE, wintypes.UINT]
    kernel.TerminateProcess.restype = wintypes.BOOL
    kernel.CloseHandle.argtypes = [wintypes.HANDLE]
    handle = kernel.OpenProcess(0x1000 | 0x0001, False, pid)
    if not handle:
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        size = wintypes.DWORD(32768)
        image = ctypes.create_unicode_buffer(size.value)
        if not kernel.QueryFullProcessImageNameW(handle, 0, image, ctypes.byref(size)):
            raise ctypes.WinError(ctypes.get_last_error())
        if Path(image.value).resolve() != expected:
            raise RuntimeError('Marked PID no longer belongs to the test executable')
        if not kernel.TerminateProcess(handle, 97):
            raise ctypes.WinError(ctypes.get_last_error())
    finally:
        kernel.CloseHandle(handle)
    return data


def phase_environment(root, phase, point=None):
    env = os.environ.copy()
    env.update(PRACTICE_PROCESS_TEST_BASE=str(BASE),
               PRACTICE_PROCESS_TEST_ROOT=str(root),
               PRACTICE_PROCESS_TEST_PHASE=phase,
               CARGO_BUILD_JOBS='2')
    if point:
        env['PRACTICE_PROCESS_TEST_BREAK'] = point
    else:
        env.pop('PRACTICE_PROCESS_TEST_BREAK', None)
    return env


def test_command():
    flutter = shutil.which('flutter.bat')
    if flutter is None:
        raise RuntimeError('flutter.bat not found on PATH')
    return [flutter, 'test', '--no-pub', '-d', 'windows', TARGET,
            '--reporter', 'expanded']


def stop_test_tree(process):
    if process.poll() is None:
        subprocess.run(['taskkill', '/PID', str(process.pid), '/T', '/F'],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                       creationflags=subprocess.CREATE_NO_WINDOW, check=False)
        try:
            process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=10)


def check_test_failure(log):
    with log.open('rb') as current:
        current.seek(0, os.SEEK_END)
        current.seek(max(0, current.tell() - 65536))
        if b' [E]' in current.read():
            raise RuntimeError(f'Flutter test failed before its marker; see {log}')


def run_phase(root, phase, kill, point=None):
    env = phase_environment(root, phase, point)
    log = root / f'{phase}.log'
    marker = root / f'{phase}.json'
    print(f'{phase}: starting app (log: {log})', flush=True)
    with log.open('w', encoding='utf-8') as output:
        process = subprocess.Popen(test_command(), cwd=REPO, env=env, stdout=output,
                                   stderr=subprocess.STDOUT,
                                   creationflags=subprocess.CREATE_NO_WINDOW)
        try:
            deadline = time.monotonic() + 900
            while time.monotonic() < deadline:
                if marker.exists():
                    if kill:
                        data = terminate_marked_app(marker)
                        print(f"{phase}: terminated app PID {data['pid']} at cursor {data['cursor']}", flush=True)
                        code = process.wait(timeout=60)
                        if code == 0:
                            raise RuntimeError(f'{phase}: expected test runner to report terminated app')
                        return data
                    code = process.wait(timeout=60)
                    if code != 0:
                        raise RuntimeError(f'{phase}: test runner failed with {code}; see {log}')
                    return json.loads(marker.read_text(encoding='utf-8'))
                code = process.poll()
                if code is not None:
                    raise RuntimeError(f'{phase}: test runner exited {code} before marker; see {log}')
                check_test_failure(log)
                time.sleep(0.25)
            raise RuntimeError(f'{phase}: timed out; see {log}')
        finally:
            stop_test_tree(process)


def snapshot(root):
    database = root / 'support' / 'vocabulary.db'
    if not database.is_file():
        raise RuntimeError('Test database missing')
    # This runs while the writer is paused, before the app is terminated.
    with sqlite3.connect(database.as_uri() + '?mode=ro', uri=True) as db:
        if db.execute('PRAGMA integrity_check').fetchone()[0] != 'ok':
            raise RuntimeError('Database integrity check failed at the breakpoint')
        journal = db.execute('PRAGMA journal_mode').fetchone()[0]
        if journal != 'wal':
            raise RuntimeError(f'Expected WAL journal, got {journal}')
        count = lambda table: db.execute(f'SELECT COUNT(*) FROM {table}').fetchone()[0]
        raw_dashboard = db.execute("SELECT value FROM settings WHERE key='practiceDashboard'").fetchone()
        dashboard = json.loads(raw_dashboard[0]) if raw_dashboard else {}
        return dict(cursor=db.execute('SELECT cursor FROM practice_sessions').fetchone()[0],
                    receipts=count('practice_answer_receipts'), events=count('word_memory_events'),
                    outbox=count('practice_task_outbox'),
                    history=len(dashboard.get('history', [])),
                    tasks=db.execute("SELECT COUNT(*) FROM words WHERE wordbook_id=(SELECT id FROM wordbooks WHERE path='builtin:task')").fetchone()[0])


def run_fault(root, point):
    if point == 'final':
        run_phase(root, 'first', True)
    env = phase_environment(root, 'fault-final' if point == 'final' else 'fault', point)
    log = root / 'fault.log'
    ready = root / 'fault-ready.json'
    hit = root / 'fault-hit.json'
    expected = ({'cursor': 0, 'receipts': 0, 'events': 0, 'outbox': 0, 'tasks': 0, 'history': 0}
                if point in ('before', 'transaction') else
                {'cursor': 2 if point == 'final' else 1,
                 'receipts': 2 if point == 'final' else 1,
                 'events': 2 if point == 'final' else 1,
                 'outbox': 1 if point == 'ack' else 0,
                 'tasks': 0 if point == 'ack' else 1,
                 'history': 1 if point == 'final' else 0})
    print(f'{point}: starting app (log: {log})', flush=True)
    with log.open('w', encoding='utf-8') as output, (root / 'debugger.log').open('w', encoding='utf-8') as debug_output:
        process = subprocess.Popen(test_command(), cwd=REPO, env=env, stdout=output,
                                   stderr=subprocess.STDOUT, creationflags=subprocess.CREATE_NO_WINDOW)
        debugger = None
        try:
            deadline = time.monotonic() + 900
            while not ready.exists() and time.monotonic() < deadline:
                if process.poll() is not None:
                    raise RuntimeError(f'{point}: app exited before ready; see {log}')
                check_test_failure(log)
                time.sleep(0.25)
            if not ready.exists():
                raise RuntimeError(f'{point}: app did not become ready; see {log}')
            dart = shutil.which('dart.bat')
            if dart is None:
                raise RuntimeError('dart.bat not found on PATH')
            debugger = subprocess.Popen([dart, 'run', 'scripts/practice_process_breakpoint.dart', str(root), point],
                                        cwd=REPO, env=env, stdout=debug_output, stderr=subprocess.STDOUT,
                                        creationflags=subprocess.CREATE_NO_WINDOW)
            deadline = time.monotonic() + 120
            while not hit.exists() and time.monotonic() < deadline:
                if process.poll() is not None or debugger.poll() is not None:
                    raise RuntimeError(f'{point}: breakpoint not reached; see {log} and debugger.log')
                check_test_failure(log)
                time.sleep(0.1)
            if not hit.exists():
                raise RuntimeError(f'{point}: breakpoint timed out; see debugger.log')
            actual = snapshot(root)
            if actual != expected:
                raise RuntimeError(f'{point}: at-breakpoint snapshot {actual} != {expected}')
            print(f'{point}: at-breakpoint snapshot {actual}', flush=True)
            data = terminate_marked_app(hit)
            print(f"{point}: terminated app PID {data['pid']} at {data['script']}:{data['line']}", flush=True)
            code = process.wait(timeout=60)
            if code == 0:
                raise RuntimeError(f'{point}: expected terminated app to fail')
        finally:
            if debugger is not None:
                stop_test_tree(debugger)
            stop_test_tree(process)
    # Do not open the database between the kill and the app restart: only the
    # app may perform SQLite recovery and consume pending task intentions.
    result = run_phase(root, 'fault-final-verify' if point == 'final' else 'fault-verify', False, point)
    if result['pid'] == data['pid']:
        raise RuntimeError('Expected a distinct application process after termination')
    print(f'{point}: PASS ' + json.dumps(result, ensure_ascii=False), flush=True)


def wait_for_file(path, processes, timeout):
    deadline = time.monotonic() + timeout
    while not path.exists() and time.monotonic() < deadline:
        if any(process.poll() is not None for process in processes):
            raise RuntimeError(f'Process exited before creating {path}; inspect test logs')
        time.sleep(0.1)
    if not path.exists():
        raise RuntimeError(f'Timed out waiting for {path}; inspect test logs')


def run_ownership(root):
    flutter = shutil.which('flutter.bat')
    dart = shutil.which('dart.bat')
    if flutter is None or dart is None:
        raise RuntimeError('Flutter and Dart are required')
    print('ownership: building isolated contender application', flush=True)
    with (root / 'contender-build.log').open('w', encoding='utf-8') as build_log:
        build = subprocess.run([flutter, 'build', 'windows', '--debug', '--no-pub',
                                '--target', 'integration_test/practice_process_contender.dart'],
                               cwd=REPO, env=phase_environment(root, 'contender'),
                               stdout=build_log, stderr=subprocess.STDOUT,
                               creationflags=subprocess.CREATE_NO_WINDOW, timeout=900)
    if build.returncode != 0:
        raise RuntimeError('Contender build failed; see contender-build.log')
    app_copy = root / 'contender-app'
    shutil.copytree(REPO / 'build' / 'windows' / 'x64' / 'runner' / 'Debug', app_copy)
    executable = app_copy / 'xianyushengxi.exe'
    env = phase_environment(root, 'fault', 'ownership')
    with (root / 'ownership.log').open('w', encoding='utf-8') as output, \
            (root / 'debugger.log').open('w', encoding='utf-8') as debug_output, \
            (root / 'contender.log').open('w', encoding='utf-8') as contender_output:
        holder = subprocess.Popen(test_command(), cwd=REPO, env=env, stdout=output,
                                  stderr=subprocess.STDOUT, creationflags=subprocess.CREATE_NO_WINDOW)
        debugger = None
        contender = None
        try:
            wait_for_file(root / 'fault-ready.json', [holder], 900)
            debugger = subprocess.Popen([dart, 'run', 'scripts/practice_process_breakpoint.dart',
                                         str(root), 'ownership'], cwd=REPO, env=env,
                                        stdout=debug_output, stderr=subprocess.STDOUT,
                                        creationflags=subprocess.CREATE_NO_WINDOW)
            wait_for_file(root / 'fault-hit.json', [holder, debugger], 120)
            database = root / 'support' / 'vocabulary.db'
            with sqlite3.connect(database.as_uri() + '?mode=ro', uri=True) as db:
                lease = db.execute('SELECT owner,writing FROM practice_writer_lease').fetchall()
            if len(lease) != 1 or not lease[0][0].startswith('sqlite-mutex-v1:') or lease[0][1] != 0:
                raise RuntimeError('Expected one live writer lease before launching contender')
            print('ownership: live app holds writer lease; starting contender', flush=True)
            startup = subprocess.STARTUPINFO()
            startup.dwFlags |= subprocess.STARTF_USESHOWWINDOW
            startup.wShowWindow = 0
            contender = subprocess.Popen([str(executable)], cwd=app_copy, env=env,
                                         stdout=contender_output, stderr=subprocess.STDOUT,
                                         startupinfo=startup, creationflags=subprocess.CREATE_NO_WINDOW)
            code = contender.wait(timeout=60)
            report = root / 'contender.json'
            contender_report = json.loads(report.read_text(encoding='utf-8')) if report.exists() else {}
            holder_report = json.loads((root / 'fault-hit.json').read_text(encoding='utf-8'))
            if (code != 0 or not contender_report.get('rejected') or
                    contender_report.get('pid') == holder_report['pid']):
                raise RuntimeError(f'Contender exited {code} without a verified rejection; see contender logs')
            if holder.poll() is not None:
                raise RuntimeError('The original app terminated during contention')
            print('ownership: contender rejected; original app remains alive', flush=True)
            (root / 'fault-resume').write_text('resume\n', encoding='utf-8')
            wait_for_file(root / 'first.json', [holder], 120)
            data = terminate_marked_app(root / 'first.json')
            if holder.wait(timeout=60) == 0:
                raise RuntimeError('Expected original test process termination to fail')
            print(f"ownership: original app committed and was terminated at cursor {data['cursor']}", flush=True)
        finally:
            if contender is not None and contender.poll() is None:
                contender.kill()
                contender.wait(timeout=10)
            if debugger is not None:
                stop_test_tree(debugger)
            stop_test_tree(holder)
    run_phase(root, 'second', True)
    result = run_phase(root, 'verify', False)
    print('ownership: PASS ' + json.dumps(result, ensure_ascii=False), flush=True)


def main():
    if sys.platform != 'win32':
        raise SystemExit('This process test currently requires Windows')
    parser = argparse.ArgumentParser()
    scenarios = parser.add_mutually_exclusive_group()
    scenarios.add_argument('--fault', choices=['before', 'transaction', 'ack', 'consumed', 'final'])
    scenarios.add_argument('--scenario', choices=['lock', 'backup', 'ownership'])
    scenarios.add_argument('--quality', action='store_true', help='Verify four quality ratings across app processes')
    scenarios.add_argument('--workflow', action='store_true', help='Verify resumed result to report, notebook review and updated report')
    args = parser.parse_args()
    os.environ.pop('PRACTICE_PROCESS_TEST_SCENARIO', None)
    os.environ.pop('PRACTICE_PROCESS_TEST_QUALITY', None)
    os.environ.pop('PRACTICE_PROCESS_TEST_WORKFLOW', None)
    if args.workflow:
        os.environ['PRACTICE_PROCESS_TEST_WORKFLOW'] = '1'
    if args.quality or args.workflow:
        os.environ['PRACTICE_PROCESS_TEST_QUALITY'] = '1'
    if args.scenario:
        os.environ['PRACTICE_PROCESS_TEST_SCENARIO'] = args.scenario
    if not BASE.is_relative_to((REPO / 'build').resolve()):
        raise RuntimeError('Test directory must resolve inside the project build directory')
    BASE.mkdir(parents=True, exist_ok=True)
    root = BASE / uuid.uuid4().hex
    root.mkdir()
    (root / '.practice-process-test').write_text('isolated test only\n', encoding='utf-8')
    print(f'Isolated test directory: {root}', flush=True)
    if args.fault:
        run_fault(root, args.fault)
        return
    if args.scenario == 'ownership':
        run_ownership(root)
        return
    first_phase = args.scenario or 'first'
    first = run_phase(root, first_phase, True)
    if first_phase != 'first':
        (root / 'first.json').write_text(json.dumps(first), encoding='utf-8')
    second = run_phase(root, 'second', True)
    verify = run_phase(root, 'verify', False)
    if len({first['pid'], second['pid'], verify['pid']}) != 3:
        raise RuntimeError('Expected three distinct application processes')
    print('PASS: ' + json.dumps(verify, ensure_ascii=False), flush=True)


if __name__ == '__main__':
    main()
