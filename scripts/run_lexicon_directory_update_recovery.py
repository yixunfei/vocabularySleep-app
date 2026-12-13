"""Terminate a marked Windows integration app at two directory update boundaries."""

import argparse
import hashlib
import json
import os
import sqlite3
import subprocess
import sys
from contextlib import closing
from pathlib import Path

from run_practice_process_recovery import REPO, stop_test_tree, terminate_marked_app, wait_for_file

sys.path.insert(0, str(REPO/'tools/wordbook_pipeline'))
from verify_directory_version import BOOK, NOTE, connect, digest, read, verify_rows


def start(args, root, phase, log):
    environment = os.environ | dict(
        PRACTICE_PROCESS_TEST_BASE=str(root.parent), PRACTICE_PROCESS_TEST_ROOT=str(root),
        PRACTICE_PROCESS_TEST_PHASE=phase, CARGO_BUILD_JOBS='2',
        LEXICON_DIRECTORY_BASELINE=str(args.baseline), LEXICON_DIRECTORY_BASELINE_SHA256=digest(args.baseline),
        LEXICON_DIRECTORY_FIXTURE=str(args.catalog), LEXICON_DIRECTORY_FIXTURE_SHA256=digest(args.catalog))
    command = [str(args.flutter), 'test', '--no-pub', '-d', 'windows', '--reporter', 'expanded',
               'integration_test/lexicon_directory_version_test.dart']
    return subprocess.Popen(command, cwd=REPO, env=environment, stdout=log,
                            stderr=subprocess.STDOUT, creationflags=subprocess.CREATE_NO_WINDOW)


def state(db):
    assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
    assert not db.execute('PRAGMA foreign_key_check').fetchall()
    book, package, generation = db.execute('SELECT book_id,package_id,generation FROM v2_app_books').fetchone()
    assert db.execute('SELECT book_id,package_id,generation FROM v2_active_content').fetchall() == [(book,package,generation)]
    assert book == BOOK
    jobs = db.execute('SELECT status,package_id,staged_items FROM v2_app_import_jobs').fetchall()
    assert all(status == 'complete' and count == 1571 for status, _, count in jobs)
    assert db.execute('SELECT count(*) FROM v2_app_import_rows').fetchone() == (0,)
    receipts = db.execute('''SELECT expected_generation,resulting_generation,package_id,added,reused,retired,reactivated,conflicts
                             FROM v2_app_updates''').fetchall()
    ids = db.execute('''SELECT s.local_id,s.study_id,s.book_item_id,s.entry_id,w.sort_index
                        FROM v2_study_items s JOIN words w ON w.id=s.local_id ORDER BY w.sort_index''').fetchall()
    assert len(ids) == 1571
    assert db.execute("SELECT COUNT(*) FROM sqlite_master WHERE type='trigger' AND name='v2_app_guard_words_update'").fetchone() == (1,)
    return dict(packageId=package, generation=generation, receipts=receipts, completedJobs=len(jobs),
                orderedIdentitiesSha256=hashlib.sha256(json.dumps(ids).encode()).hexdigest())


def interrupt(args, root, point):
    ready = root/'directory-fault-ready.json'
    hit = root/'directory-fault-hit.json'
    with (root/'interrupt.log').open('x', encoding='utf8') as log, (root/'debugger.log').open('x', encoding='utf8') as debug_log:
        app = start(args, root, 'interrupt', log)
        debugger = None
        try:
            wait_for_file(ready, [app], 420)
            debugger = subprocess.Popen([str(args.dart), 'run', 'scripts/lexicon_directory_update_breakpoint.dart',
                                         str(root), point], cwd=REPO, stdout=debug_log, stderr=subprocess.STDOUT,
                                        env=os.environ | {'PRACTICE_PROCESS_TEST_BASE':str(root.parent)},
                                        creationflags=subprocess.CREATE_NO_WINDOW)
            wait_for_file(hit, [app, debugger], 85)
            marker = read(hit)
            expected = REPO/'build/windows/x64/runner/Debug/xianyushengxi.exe'
            assert Path(marker['executable']).resolve() == expected.resolve() and marker['pid'] == read(ready)['pid']
            with closing(sqlite3.connect((root/'support/vocabulary.db').as_uri()+'?mode=ro', uri=True)) as db:
                before = state(db)
            terminate_marked_app(hit)
            code = app.wait(timeout=60)
            assert code != 0 and not (root/'directory-update-interrupt.json').exists()
            return before, {key:marker[key] for key in ('pid','point','script','line','worker')}, code
        finally:
            if debugger is not None:
                stop_test_tree(debugger)
            stop_test_tree(app)


def verify(args, root, phase, marker, before, old, new, samples):
    log = root/f'{phase}.log'
    with log.open('x', encoding='utf8') as output:
        app = start(args, root, phase, output)
        try:
            assert app.wait(timeout=420) == 0
        finally:
            stop_test_tree(app)
    return verify_closed(root, phase, marker, before, old, new, samples, log, 'windows')


def verify_closed(root, phase, marker, before, old, new, samples, log, platform):
    assert 'All tests passed!' in log.read_text(encoding='utf8', errors='replace')
    report_path = root/f'directory-update-{phase}.json'
    report = read(report_path)
    seed = read(root/'directory-update-interrupted-seed.json')
    assert (report['platform'], report['phase']) == (platform, phase)
    assert report['pid'] != marker['pid'] == seed['pid']
    assert all(report[k] == seed[k] for k in ('wordId','wordbookId','snapshotId','originalPackageId'))
    assert (report['generation'], report['packageId'], report['timesPlayed'], report['note'], report['fixedMeaning']) == (
        2, new['packageSha256'], 7, NOTE, '无')
    database = root/'support/vocabulary.db'
    assert not any(Path(str(database)+suffix).exists() for suffix in ('-wal','-shm','-journal'))
    with connect(database) as db:
        after = state(db)
        assert after['orderedIdentitiesSha256'] == before['orderedIdentitiesSha256']
        assert after['generation'] == 2 and after['completedJobs'] == 2
        assert after['receipts'] == [(1,2,new['packageSha256'],0,1571,0,0,0)]
        word, study = report['wordId'], report['details'][0]['studyId']
        assert db.execute('SELECT times_played FROM progress WHERE word_id=?', (word,)).fetchone() == (7,)
        assert json.loads(db.execute('SELECT ops_json FROM v2_overlays WHERE study_id=?', (study,)).fetchone()[0]) == [
            dict(op='set', path=['extensions','directoryProbeNote'], value=NOTE)]
        assert db.execute('''SELECT word_id,study_id,package_id,revision,overlay_event_id FROM v2_practice_content_items
                             WHERE snapshot_id=?''', (report['snapshotId'],)).fetchall() == [
            (word,study,old['packageSha256'],samples[0]['previousRevision'],'directory-probe-note')]
        order = verify_rows(db, root/'content/versions'/BOOK, old, new, report['wordbookId'], samples, report['details'])
    return after, dict(pid=report['pid'], phase=phase, databaseSha256=digest(database),
                       reportSha256=digest(report_path), logSha256=digest(log), orderedContentSha256=order)


def main():
    if not __debug__:
        raise RuntimeError('Verification requires assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('flutter','dart','out','baseline','catalog'):
        parser.add_argument(f'--{key}', type=lambda value: Path(value).resolve(), required=True)
    parser.add_argument('--point', choices=('before-receipt','after-commit'), action='append')
    args = parser.parse_args()
    args.out.mkdir()
    fixtures = [read(path) for path in (args.baseline,args.catalog)]
    old, new = [next(book for book in fixture['books'] if book['bookId']==BOOK) for fixture in fixtures]
    samples = [row for row in fixtures[1]['reviewedGlosses'] if row['bookId']==BOOK]
    cases = {}
    for point in args.point or ('before-receipt','after-commit'):
        root = args.out/point
        root.mkdir()
        (root/'.practice-process-test').touch(exist_ok=False)
        before, hit, status = interrupt(args, root, point)
        if point == 'before-receipt':
            assert (before['packageId'],before['generation'],before['receipts'],before['completedJobs']) == (old['packageSha256'],1,[],1)
        else:
            assert (before['packageId'],before['generation'],before['completedJobs']) == (new['packageSha256'],2,2)
        after, reopened = verify(args, root, 'retry' if point=='before-receipt' else 'committed',
                                 hit, before, old, new, samples)
        if point=='after-commit':
            assert before == after
        cases[point] = dict(atBreakpoint=before, breakpoint=hit, interruptedExit=status, afterReopen=after,
                            reopened=reopened, crashLogSha256=digest(root/'interrupt.log'))
        print(f"{point}: killed {hit['pid']} and verified reopen {reopened['pid']}", flush=True)
    result = dict(format='wordbook.p4.directory-update-interruption.v1', platform='windows',
                  baselineSha256=digest(args.baseline), fixtureSha256=digest(args.catalog), bookId=BOOK,
                  items=1571, reviewedGlosses=len(samples), releaseAllowed=False,
                  realUserMigrationAllowed=False, scenarios=cases)
    (args.out/'evidence.json').write_text(json.dumps(result,indent=2)+'\n',encoding='utf8',newline='\n')


if __name__ == '__main__':
    main()
