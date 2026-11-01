"""Android VM breakpoint handshake; no database reads between kill and restart."""
import json
import os
import shutil
import sqlite3
from contextlib import closing
import subprocess
import time

from run_android_practice_process_recovery import REPO, TARGET, PACKAGE, NO_WINDOW


def stop_runner(process):
    if process is None or process.poll() is not None:
        return
    if os.name == 'nt':
        subprocess.run(['taskkill', '/PID', str(process.pid), '/T', '/F'],
                       capture_output=True, creationflags=NO_WINDOW, check=False)
    else:
        process.terminate()
    process.wait(timeout=30)


def validate_fault_hit(ready, hit, point):
    if hit.get('pid') != ready.get('pid') or hit.get('point') != point:
        raise RuntimeError('Fault marker does not match the prepared process and point')
    source = ('repositories/native_practice_session_ledger.dart' if point == 'transaction'
              else 'services/learning/practice_session_writer.dart')
    if hit.get('script') != f'package:vocabulary_sleep_app/src/{source}':
        raise RuntimeError('Fault marker refers to an unexpected source script')
    if (not hit.get('breakpoint') or not hit.get('isolate')
            or type(hit.get('line')) is not int or hit['line'] <= 0):
        raise RuntimeError('Missing resolved VM breakpoint evidence')


def verify_export(root):
    database = root / 'device' / 'support' / 'vocabulary.db'
    if not database.is_file():
        raise RuntimeError('Recovered database export is missing')
    with closing(sqlite3.connect(database.as_uri() + '?mode=ro', uri=True)) as db:
        integrity = db.execute('PRAGMA integrity_check').fetchone()[0]
        journal = db.execute('PRAGMA journal_mode').fetchone()[0]
        receipts = db.execute('SELECT COUNT(*) FROM practice_answer_receipts').fetchone()[0]
        events = db.execute('SELECT COUNT(*) FROM word_memory_events').fetchone()[0]
        outbox = db.execute('SELECT COUNT(*) FROM practice_task_outbox').fetchone()[0]
        dashboard_row = db.execute("SELECT value FROM settings WHERE key='practiceDashboard'").fetchone()
        history = len(json.loads(dashboard_row[0]).get('history', [])) if dashboard_row else 0
        sessions = db.execute('SELECT cursor,total FROM practice_sessions').fetchall()
        if (integrity != 'ok' or journal != 'wal' or receipts != 2 or events != 2
                or outbox != 0 or history != 1 or sessions != [(2, 2)]):
            raise RuntimeError('Exported SQLite differs from completed recovery assertions')
        return {'integrity': integrity, 'journal_mode': journal, 'receipts': receipts,
                'events': events, 'outbox': outbox, 'history': history, 'sessions': sessions}


def run_fault(run):
    dart = shutil.which('dart.bat' if os.name == 'nt' else 'dart')
    if not dart:
        raise RuntimeError('Dart is required for exact VM breakpoints')
    first = run.run_phase('first', True) if run.fault == 'final' else None
    phase = 'fault-final' if run.fault == 'final' else 'fault'
    command = [run.flutter, 'test', '--no-pub', '-d', run.device, TARGET,
               '--reporter', 'expanded', *run.definitions(phase)]
    debugger = None
    ready = None
    hit = None
    released = False
    with (run.root / 'fault.log').open('w', encoding='utf-8') as output, (run.root / 'debugger.log').open('w', encoding='utf-8') as debug_output:
        process = subprocess.Popen(command, cwd=REPO, stdout=output,
                                   stderr=subprocess.STDOUT, creationflags=NO_WINDOW)
        try:
            deadline = time.monotonic() + 1200
            while time.monotonic() < deadline:
                if process.poll() is not None:
                    raise RuntimeError('Application exited before verified breakpoint')
                if ready is None:
                    ready = run.marker('fault-ready')
                    if ready is not None:
                        run.forward_fault_service(ready)
                        debugger = subprocess.Popen(
                            [dart, 'run', 'scripts/practice_process_breakpoint.dart',
                             str(run.root), run.fault, '--android-forwarded'],
                            cwd=REPO, stdout=debug_output, stderr=subprocess.STDOUT,
                            creationflags=NO_WINDOW)
                        deadline = time.monotonic() + 120
                if debugger is not None:
                    if debugger.poll() is not None:
                        raise RuntimeError('Debugger exited before breakpoint; inspect debugger.log')
                    if not released and (run.root / 'fault-go').exists():
                        run.adb('shell', 'run-as', PACKAGE, 'touch', f'{run.remote_root}/fault-go')
                        released = True
                    marker = run.root / 'fault-hit.json'
                    if marker.exists():
                        hit = json.loads(marker.read_text(encoding='utf-8'))
                        validate_fault_hit(ready, hit, run.fault)
                        run.capture('fault-hit')
                        run.stop_marked_app(hit)
                        if process.wait(timeout=60) == 0:
                            raise RuntimeError('Terminated test unexpectedly passed')
                        break
                time.sleep(0.25)
            if hit is None:
                raise TimeoutError('Exact breakpoint was not reached')
        finally:
            stop_runner(debugger)
            stop_runner(process)
            run.close_fault_forward()
    recovered = run.run_phase('fault-final-verify' if run.fault == 'final' else 'fault-verify', False)
    if first is not None:
        if len({first['pid'], hit['pid'], recovered['pid']}) != 3 or first['session_id'] != ready['session_id']:
            raise RuntimeError('Final-answer recovery requires three processes and the original session')
    if recovered['pid'] == hit['pid'] or recovered['session_id'] != ready['session_id']:
        raise RuntimeError('Recovery did not preserve the session in a new process')
    for key, expected in {'cursor': 2, 'receipts': 2, 'events': 2, 'tasks': 1, 'outbox': 0}.items():
        if recovered.get(key) != expected:
            raise RuntimeError(f'Unexpected recovered {key}: {recovered.get(key)}')
    exported = verify_export(run.root)
    run.write_json('result.json', {'status': 'passed', 'point': run.fault,
                                 'first': first, 'ready': ready, 'hit': hit, 'recovered': recovered,
                                 'environment': run.metadata, 'exported': exported})
    print(f'PASS: Android exact {run.fault} breakpoint and process recovery', flush=True)
