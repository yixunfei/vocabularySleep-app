"""Rehearse forward and rollback pointer commits across Windows process termination."""

import argparse
from contextlib import ExitStack, closing
from hashlib import file_digest, sha256
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import time
import uuid

from run_lexicon_shadow_process import REPO, stop_owned_runner, terminate_writer


POINTS = ('forward-before', 'forward-after', 'rollback-before', 'rollback-after')
TARGET = 'test/support/lexicon_selection_process_worker.dart'
LEDGER = 'lexicon-runtime.sqlite'


def read(path):
    return json.loads(path.read_bytes())


def digest(path):
    with path.open('rb') as data:
        return file_digest(data, 'sha256').hexdigest()


def open_readonly(path):
    return closing(sqlite3.connect(path.as_uri() + '?mode=ro', uri=True))


def terminate_at_checkpoint(process, root, point, nonce, image, reader, generation):
    marker = root / 'checkpoint.json'
    journal = root / f'{LEDGER}-journal'
    until = time.monotonic() + 120
    while process.poll() is None and time.monotonic() < until:
        if not marker.is_file():
            time.sleep(0.03)
            continue
        try:
            checkpoint = read(marker)
            journal_bytes = journal.stat().st_size if journal.is_file() else 0
        except (json.JSONDecodeError, FileNotFoundError):
            continue
        if checkpoint['generation'] != generation + (reader is None):
            raise ValueError('Unexpected checkpoint generation')
        if reader is not None:
            # A DELETE-journal writer can write its journal under a SHARED
            # reader lock, but it cannot obtain the EXCLUSIVE lock to commit.
            if journal_bytes <= 512:
                time.sleep(0.03)
                continue
            row = reader.execute('SELECT max(generation) FROM runtime_selections').fetchone()
            if row != (generation,):
                raise ValueError('The reader no longer holds the original generation')
        elif journal_bytes:
            raise ValueError('The post-commit marker still has a rollback journal')
        killed = terminate_writer(marker, nonce, point, image)
        if process.wait(timeout=30) == 0:
            raise ValueError('The interrupted Flutter runner exited successfully')
        return dict(killed, journal_bytes=journal_bytes, runner_exit=process.returncode)
    raise RuntimeError(f'{point}: the writer did not reach the requested checkpoint')


def run_phase(root, phase, point, nonce, flutter, image, fixture=None):
    env = dict(os.environ, LEXICON_SELECTION_PROCESS_ROOT=str(root),
               LEXICON_SELECTION_PROCESS_PHASE=phase, LEXICON_SELECTION_PROCESS_POINT=point,
               LEXICON_SELECTION_PROCESS_NONCE=nonce)
    with ExitStack() as stack:
        reader = None
        if phase == 'interrupt' and point.endswith('before'):
            reader = stack.enter_context(open_readonly(root / LEDGER))
            if reader.execute('PRAGMA journal_mode').fetchone() != ('delete',):
                raise ValueError('The commit barrier requires DELETE journal mode')
            reader.execute('BEGIN')
            row = reader.execute('SELECT max(generation) FROM runtime_selections').fetchone()
            if row != (fixture['expectedGeneration'],):
                raise ValueError('Unexpected generation before process interruption')
        log = root / f'{phase}.log'
        output = stack.enter_context(log.open('x', encoding='utf-8'))
        command = [str(flutter), 'test', '--no-pub', '--reporter', 'expanded', TARGET]
        process = subprocess.Popen(command, cwd=REPO, env=env, stdout=output,
                                   stderr=subprocess.STDOUT, creationflags=subprocess.CREATE_NO_WINDOW)
        try:
            if phase == 'interrupt':
                return terminate_at_checkpoint(process, root, point, nonce, image,
                                               reader, fixture['expectedGeneration'])
            if process.wait(timeout=120) != 0:
                raise RuntimeError(f'{point}/{phase} failed; see {log}')
        finally:
            stop_owned_runner(process)
    if phase != 'prepare':
        report = read(root / f'{phase}.json')
        if (report['nonce'], report['phase'], report['point']) != (nonce, phase, point):
            raise ValueError('Recovery report is not from this run')
        return report


def check_closed(root, fixture, recovered, reopened, rollback):
    source = Path(fixture['sourceDatabase']).resolve(strict=True)
    selected = Path(reopened['selectedDatabase']).resolve(strict=True)
    source.relative_to(root)
    relative = selected.relative_to(root)
    if (selected != Path(fixture['candidate']) / 'application.sqlite'
            or recovered['selectedDatabase'] != reopened['selectedDatabase']
            or digest(source) != fixture['sourceSha256']):
        raise ValueError('Selected database or sealed source changed')
    generation = fixture['expectedGeneration'] + 1
    receipt_table = 'runtime_rehearsal_rollbacks' if rollback else 'runtime_rehearsal_forwards'
    with open_readonly(root / LEDGER) as db:
        rows = db.execute('SELECT generation,database_path,expected_generation,database_sha256 '
                          'FROM runtime_selections WHERE request_id=?', (fixture['request'],)).fetchall()
        if len(rows) != 1 or Path(rows[0][1]) != relative or (
                rows[0][0], *rows[0][2:]) != (generation, generation - 1, fixture['databaseSha256']):
            raise ValueError('Selection request was missing or duplicated')
        metadata = db.execute(f'SELECT source_sha256,manifest_sha256 FROM {receipt_table}'
                              ' WHERE generation=?', (generation,)).fetchall()
        generations = [row[0] for row in db.execute('SELECT generation FROM runtime_selections ORDER BY generation')]
        if generations != list(range(1, generation + 1)) or metadata != [
                (fixture['sourceSha256'], fixture['manifestSha256'])]:
            raise ValueError('Pointer and rehearsal metadata disagree')
        check_integrity(db)
    with open_readonly(selected) as db:
        check_integrity(db)
        items = db.execute('SELECT id FROM words WHERE wordbook_id=? ORDER BY sort_index,id',
                           (fixture['bookId'],)).fetchall()
        sentinel = db.execute('SELECT * FROM process_sentinel').fetchall()
        if [row[0] for row in items] != fixture['wordIds'] or sentinel != [(b'\x00\xff\x80', 'keep untouched')]:
            raise ValueError('Original word identities or extension rows changed')
        tables = {row[0] for row in db.execute("SELECT name FROM sqlite_schema WHERE type='table'")}
        names = ('practice_answer_receipts', 'word_memory_events')
        counts = tuple(db.execute(f'SELECT count(*) FROM {table}').fetchone()[0]
                       if table in tables else 0 for table in names)
        if counts != ((2, 2) if rollback else (0, 0)):
            raise ValueError('Unexpected number of durable practice writes')
        if rollback:
            session = ('rollback-process-historical',)
            cursor = db.execute('SELECT cursor FROM practice_sessions WHERE session_id=?',
                                session).fetchall()
            payload = db.execute('SELECT payload FROM practice_answer_receipts WHERE session_id=?'
                                 ' AND question_index=0', session).fetchone()
            if cursor != [(2,)] or recovered['cursor'] != 2 or reopened['cursor'] != 2:
                raise ValueError('Archived practice did not resume')
            if not payload or sha256(payload[0].encode()).hexdigest() != fixture['historicalReceiptSha256']:
                raise ValueError('The original answer receipt changed')
        elif digest(selected) != fixture['databaseSha256']:
            raise ValueError('Forward selection changed the sealed candidate')
    return dict(generations=generations, requests=1, integrity='ok', source_sha256=digest(source),
                selected_sha256=digest(selected), answer_receipts=counts[0], memory_events=counts[1])


def check_integrity(db):
    if db.execute('PRAGMA integrity_check').fetchall() != [('ok',)] or db.execute('PRAGMA foreign_key_check').fetchall():
        raise ValueError('Closed SQLite integrity or foreign-key violation')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--flutter', default=shutil.which('flutter.bat'))
    parser.add_argument('--point', choices=POINTS, action='append')
    args = parser.parse_args()
    if os.name != 'nt' or not args.flutter:
        parser.error('Windows and a Flutter SDK are required; pass --flutter')
    flutter = Path(args.flutter).resolve(strict=True)
    image = (flutter.parent / 'cache/artifacts/engine/windows-x64/flutter_tester.exe').resolve(strict=True)
    run = REPO / 'build' / 'lcp' / uuid.uuid4().hex[:8]
    run.mkdir(parents=True)
    cases = []
    complete = False
    try:
        for point in args.point or POINTS:
            root = run / point
            root.mkdir()
            print(f'{point}: {root}', flush=True)
            nonce = uuid.uuid4().hex
            run_phase(root, 'prepare', point, nonce, flutter, image)
            fixture = read(root / 'fixture.json')
            killed = run_phase(root, 'interrupt', point, nonce, flutter, image, fixture)
            recovered = run_phase(root, 'recover', point, nonce, flutter, image)
            reopened = run_phase(root, 'reopen', point, nonce, flutter, image)
            if len({stage['pid'] for stage in (killed, recovered, reopened)}) != 3:
                raise ValueError('Expected three distinct processes')
            closed = check_closed(root, fixture, recovered, reopened, point.startswith('rollback'))
            cases.append(dict(point=point, interrupted=killed, recovered=recovered, reopened=reopened, closed=closed))
            print(f'{point}: recovery and independent close checks passed', flush=True)
        complete = True
    finally:
        evidence = run / 'evidence.json'
        evidence.write_text(json.dumps(dict(format='wordbook.p5.selection-process.v1', isolated=True,
                                            complete=complete, realUserMigrationAllowed=False,
                                            releaseAllowed=False, cases=cases), indent=2) + '\n',
                            encoding='utf-8', newline='\n')
        print(f'Evidence: {evidence}', flush=True)


if __name__ == '__main__':
    main()
