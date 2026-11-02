"""Hold a production writer while another Android app process bootstraps."""
import json
import re
import shutil
import subprocess
import time

from android_ownership_fixture import ACTIVITY
from android_practice_fault_runner import stop_runner, validate_fault_hit, verify_export
from run_android_practice_process_recovery import REPO, TARGET, PACKAGE, NO_WINDOW


def validate_contender(ready, row, observed_pid):
    if (type(observed_pid) is not int or observed_pid <= 0
            or row.get('pid') != observed_pid or observed_pid == ready['pid']):
        raise RuntimeError('Contender marker does not match the observed separate process')
    if row.get('rejected') is not True or 'locked' not in str(row.get('error')):
        raise RuntimeError('Production contender bootstrap was not rejected by ownership')
    before = row.get('before')
    if not isinstance(before, dict) or before != row.get('after'):
        raise RuntimeError('Contender changed the original database state')
    lease = before.get('lease', [])
    if (len(lease) != 1 or not re.fullmatch(
            r'sqlite-mutex-v1:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}',
            str(lease[0].get('owner')))
            or lease[0].get('writing') != 0):
        raise RuntimeError('Original process did not hold the expected idle lease')
    if before.get('sessions') != [{'session_id': ready['session_id'], 'cursor': 0}]:
        raise RuntimeError('Original session advanced during paused contention')
    for key in ['practice_answer_receipts', 'word_memory_events', 'practice_task_outbox']:
        if before.get(key) != 0:
            raise RuntimeError('Unexpected pre-commit projection during contention')


def contend(run, ready):
    launched = run.adb('shell', 'am', 'start', '-n', f'{PACKAGE}/.{ACTIVITY}')
    if 'Error' in launched.stdout or 'Exception' in launched.stdout:
        raise RuntimeError(f'Contender Activity failed: {launched.stdout}')
    observed = None
    deadline = time.monotonic() + 60
    while time.monotonic() < deadline:
        if run.adb('shell', 'pidof', PACKAGE).stdout.strip() != str(ready['pid']):
            raise RuntimeError('Original application disappeared during contention')
        child = run.adb('shell', 'pidof', f'{PACKAGE}:practice_contender', check=False).stdout.strip()
        if child:
            if not child.isdecimal():
                raise RuntimeError('Ambiguous contender PID')
            cmdline = run.adb('exec-out', 'run-as', PACKAGE, 'cat', f'/proc/{child}/cmdline').stdout
            if cmdline.split('\0')[0] != f'{PACKAGE}:practice_contender':
                raise RuntimeError('Contender PID belongs to another process')
            if observed is not None and observed != int(child):
                raise RuntimeError('Contender restarted unexpectedly')
            observed = int(child)
        row = run.marker('contender')
        if row is not None:
            validate_contender(ready, row, observed)
            return row
        time.sleep(0.1)
    raise TimeoutError('No verified contender rejection marker')


def run_holder(run):
    dart = shutil.which('dart.bat') or shutil.which('dart')
    if not dart:
        raise RuntimeError('Dart debugger is required')
    command = [run.flutter, 'test', '--no-pub', '-d', run.device, TARGET,
               '--reporter', 'expanded', *run.definitions('fault')]
    debugger = None
    ready = hit = rejected = first = None
    released = False
    with (run.root / 'ownership.log').open('w', encoding='utf-8') as output, (run.root / 'debugger.log').open('w', encoding='utf-8') as debug_output:
        process = subprocess.Popen(command, cwd=REPO, stdout=output,
                                   stderr=subprocess.STDOUT, creationflags=NO_WINDOW)
        try:
            deadline = time.monotonic() + 1200
            while time.monotonic() < deadline:
                if process.poll() is not None:
                    raise RuntimeError('Original application exited before ownership verification')
                if ready is None:
                    ready = run.marker('fault-ready')
                    if ready is not None:
                        run.forward_fault_service(ready)
                        debugger = subprocess.Popen([dart, 'run', 'scripts/practice_process_breakpoint.dart',
                            str(run.root), 'ownership', '--android-forwarded'], cwd=REPO,
                            stdout=debug_output, stderr=subprocess.STDOUT, creationflags=NO_WINDOW)
                        deadline = time.monotonic() + 120
                if debugger is not None:
                    if debugger.poll() is not None and first is None:
                        raise RuntimeError('Debugger exited before the holder completed')
                    if not released and (run.root / 'fault-go').exists():
                        run.adb('shell', 'run-as', PACKAGE, 'touch', f'{run.remote_root}/fault-go')
                        released = True
                    marker = run.root / 'fault-hit.json'
                    if hit is None and marker.exists():
                        hit = json.loads(marker.read_text(encoding='utf-8'))
                        validate_fault_hit(ready, hit, 'ownership')
                        rejected = contend(run, ready)
                        (run.root / 'fault-resume').write_text('resume\n', encoding='utf-8')
                        if debugger.wait(timeout=30) != 0:
                            raise RuntimeError('Debugger failed to resume the original writer')
                        debugger = None
                        deadline = time.monotonic() + 60
                if rejected is not None:
                    first = run.marker('first')
                    if first is not None:
                        if first['pid'] != ready['pid'] or first['receipts'] != 1:
                            raise RuntimeError('Original holder did not commit after contention')
                        run.capture('ownership-resumed')
                        run.stop_marked_app(first)
                        if process.wait(timeout=60) == 0:
                            raise RuntimeError('Terminated holder unexpectedly passed')
                        return ready, hit, rejected, first
                time.sleep(0.25)
            raise TimeoutError('Ownership scenario did not complete')
        finally:
            stop_runner(debugger)
            stop_runner(process)
            run.close_fault_forward()


def run_ownership(run):
    ready, hit, contender, first = run_holder(run)
    second = run.run_phase('second', True)
    final = run.run_phase('verify', False)
    rows = [first, second, final]
    if len({row['pid'] for row in rows}) != 3 or len({row['session_id'] for row in rows}) != 1:
        raise RuntimeError('Expected three holder/recovery processes and one session')
    exported = verify_export(run.root)
    run.write_json('result.json', {'status': 'passed', 'scenario': 'ownership',
        'ready': ready, 'hit': hit, 'contender': contender, 'processes': rows,
        'environment': run.metadata, 'exported': exported})
    print('PASS: separate Android contender rejected; original holder resumed and recovered', flush=True)
