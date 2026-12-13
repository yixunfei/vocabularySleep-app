"""Verify reading and exact replay across two offline Android app processes."""

import argparse
import hashlib
import json
import shutil
import sqlite3
import subprocess
import tempfile
from contextlib import closing
from pathlib import Path

from inventory import digest
from local_capacity_android import APP, PRIVATE, Device, stopped, write
from local_directory_android import database_sidecars
from run_android_lexicon_directory_update_recovery import assert_pid, capture
from run_android_reading_recovery import system_state
from run_practice_process_recovery import REPO, stop_test_tree


TARGET = 'integration_test/reading_round_process_test.dart'
ROOT = f'{PRIVATE}/reading-round-665'
DATABASE = 'support/vocabulary.db'
SCENARIOS = ('ordinary', 'fixed')
PHASES = ('save', 'reopen')
# The reopen phase resumes paragraph 2, then scrolls past paragraph 3 to practice.
CLOSED_PARAGRAPH_INDEX = {'save': 1, 'reopen': 2}
TARGETS = [
    {'id': 0, 'word': 'bank', 'meaning': 'river edge'},
    {'id': 1, 'word': 'bank', 'meaning': 'financial institution'},
    {'id': 2, 'word': 'flood', 'meaning': 'overflowing water'},
]
EXPECTED_REQUEST = {
    'version': 1, 'language': 'en', 'translationLanguage': 'en',
    'genre': 'story', 'level': 'basic', 'length': 'brief', 'targets': TARGETS,
}


def drive(device, args, phase):
    device.private('sh', '-c', f"'printf %s {phase} > {ROOT}/reading-phase'")
    command = [
        str(args.flutter), 'drive', '--profile', '--no-pub', '--keep-app-running',
        '--timeout=240', '-d', args.device, '--target', TARGET,
        '--driver', 'test_driver/lexicon_android_acceptance.dart',
        '--use-application-binary', str(args.apk),
    ]
    log_path = args.out / f'{phase}.log'
    with log_path.open('x', encoding='utf-8') as log:
        process = subprocess.Popen(command, cwd=REPO, stdout=log, stderr=subprocess.STDOUT,
                                   creationflags=subprocess.CREATE_NO_WINDOW)
        try:
            if process.wait(timeout=360) != 0:
                raise RuntimeError(f'Android {phase} failed. See {log_path}')
            if 'All tests passed.' not in log_path.read_text(encoding='utf-8'):
                raise RuntimeError(f'Android {phase} reported no passing test')
            reports = {}
            for scenario in SCENARIOS:
                path = f'{ROOT}/{scenario}'
                report = json.loads(device.private('cat', f'{path}/{phase}.json'))
                assert_pid(device, path, report['pid'])
                reports[scenario] = report
        finally:
            stop_test_tree(process)
            device.read('shell', 'am', 'force-stop', APP)
    stopped(device)
    return reports


def archive_phase(device, args, phase, reports):
    hashes = {}
    for scenario, report in reports.items():
        path = f'{ROOT}/{scenario}'
        destination = args.out / f'closed-{phase}-{scenario}'
        names = [f'{phase}.json', DATABASE]
        names.extend(f'{DATABASE}{suffix}' for suffix in database_sidecars(device, path, DATABASE))
        hashes[scenario] = capture(device, path, names, destination)
        assert json.loads((destination / f'{phase}.json').read_bytes()) == report
    return hashes


def verify_report_pair(scenario, saved, reopened):
    assert saved['pid'] != reopened['pid']
    assert saved['request'] == EXPECTED_REQUEST
    for key in ('ledger', 'id', 'materialDigest', 'targets', 'paragraph', 'marked', 'answers'):
        assert saved[key] == reopened[key], (scenario, key)
    assert (saved['paragraph'], saved['marked'], saved['answers']) == (1, [1], [0])
    assert [row['word'] for row in saved['targets']] == [row['word'] for row in TARGETS]
    assert [row['meaning'] for row in saved['targets']] == [row['meaning'] for row in TARGETS]
    assert [row['sourceName'] for row in saved['targets']] == [
        'Nature list', 'Finance list', 'Weather list',
    ]
    assert [row['language'] for row in saved['targets']] == [
        'en' if scenario == 'fixed' else 'und',
    ] * 3
    for phase, report in zip(PHASES, (saved, reopened), strict=True):
        assert (report['scenario'], report['phase'], report['platform']) == (scenario, phase, 'android')
        assert report['viewport'] == {'widthDp': 375, 'heightDp': 667}
        assert abs(report['scaledText16'] - 22.4) <= .1
    chosen = saved['targets'][1]
    assert reopened['replay'] == {
        'identity': chosen['identity'], 'wordbookId': chosen['book'],
        'sourcePosition': 2 if scenario == 'fixed' else None, 'count': 1,
    }


def verify_closed(folder, scenario, phase, report):
    with tempfile.TemporaryDirectory(prefix='closed-round-', dir=folder.parent) as work:
        root = Path(work)
        for source in (folder / 'support').iterdir():
            shutil.copyfile(source, root / source.name)
        with closing(sqlite3.connect((root / 'vocabulary.db').as_uri() + '?mode=ro', uri=True)) as db:
            db.row_factory = sqlite3.Row
            assert [tuple(row) for row in db.execute('PRAGMA quick_check')] == [('ok',)]
            reading, = db.execute('SELECT id,title,digest,payload,progress FROM study_reading_material_v1')
            assert (reading['id'], reading['digest']) == (report['id'], report['materialDigest'])
            assert reading['title'] == 'After the water rose'
            assert json.loads(reading['payload'])['targets'] == report['targets']
            progress = json.loads(reading['progress'])
            assert (
                progress['status'], progress['paragraph'],
                progress['unfamiliar'], progress['answers'],
            ) == (1, CLOSED_PARAGRAPH_INDEX[phase], [1], [0]), (scenario, phase, progress)
            assert [tuple(row) for row in db.execute(
                'SELECT material_id,target_index,word FROM study_reading_target_v1 ORDER BY target_index',
            )] == [(reading['id'], row['id'], row['word']) for row in TARGETS]
            verify_ledger(db, scenario, phase, report)
            return progress['openedAt']


def verify_ledger(db, scenario, phase, report):
    receipts, events = (db.execute(f'SELECT * FROM {table} ORDER BY rowid').fetchall()
                        for table in ('practice_answer_receipts', 'word_memory_events'))
    assert len(receipts) == len(events) == 4
    assert [(r['session_id'], r['question_index'], json.loads(r['payload'])['quality']) for r in receipts] == [
        ('initial-round', i, quality) for i, quality in enumerate([1, 4, 4, 3])
    ]
    encoded = json.dumps([[dict(row) for row in rows] for rows in (receipts, events)],
                         ensure_ascii=False, separators=(',', ':')).encode()
    assert report['ledger'] == {
        'receiptsCount': 4, 'memoryEventsCount': 4, 'sha256': hashlib.sha256(encoded).hexdigest(),
    }
    original, = db.execute("SELECT total,cursor FROM practice_sessions WHERE session_id='initial-round'")
    assert tuple(original) == (4, 4)
    retries = db.execute("SELECT session_id,total,cursor FROM practice_sessions WHERE session_id!='initial-round'").fetchall()
    if phase == 'save':
        assert not retries
        return
    retry, = retries
    assert (retry['total'], retry['cursor']) == (1, 0)
    chosen = report['targets'][1]
    queue, = db.execute('SELECT question_index,word_id FROM practice_session_queue WHERE session_id=?',
                        (retry['session_id'],))
    assert tuple(queue) == (0, chosen['wordId'])
    if scenario == 'fixed':
        verify_fixed_replay(db, retry['session_id'], chosen['pinned'])


def verify_fixed_replay(db, session, pinned):
    fork, = db.execute('SELECT * FROM study_reading_practice_fork_v1')
    assert (fork['request_id'], fork['source_session_id'], fork['source_snapshot_id']) == (
        session, pinned['session'], pinned['snapshot'],
    )
    assert json.loads(fork['positions']) == [pinned['position']] == [2]
    launch, = db.execute('SELECT session_id FROM v2_practice_launches')
    assert launch[0] == session
    child, = db.execute('SELECT snapshot_id FROM v2_practice_session_content WHERE session_id=?', [session])
    assert child[0] == fork['snapshot_id']
    rows = [db.execute(
        'SELECT word_id,study_id,package_id,revision,overlay_version FROM v2_practice_content_items '
        'WHERE snapshot_id=? AND question_index=?', [snapshot, position],
    ).fetchone() for snapshot, position in ((pinned['snapshot'], 2), (child[0], 0))]
    assert all(row is not None for row in rows) and tuple(rows[0]) == tuple(rows[1])


def run(args):
    environment = json.loads(args.environment.read_bytes())
    if environment['readOnly'] is not True or (environment['serial'], environment['avd']) != (
        args.device, args.avd,
    ):
        raise ValueError('expected a named read-only emulator')
    device = Device(args.adb, args.device, args.avd)
    args.out.mkdir()
    system_state(device, environment)
    stopped(device)
    if 'Success' not in device.read('install', '-r', str(args.apk)).splitlines():
        raise RuntimeError('Android test APK installation failed')
    device.read('shell', 'settings', 'put', 'system', 'font_scale', '1.4')
    device.private('mkdir', '-p', PRIVATE)
    device.private('mkdir', ROOT)
    device.private('touch', f'{ROOT}/.practice-process-test')

    observed, reports, hashes = {}, {}, {}
    for phase in PHASES:
        observed[f'{phase}Before'] = system_state(device, environment)
        reports[phase] = drive(device, args, phase)
        observed[f'{phase}After'] = system_state(device, environment)
        hashes[phase] = archive_phase(device, args, phase, reports[phase])
        print(f'Android {phase} passed in PID {reports[phase]["ordinary"]["pid"]}.', flush=True)

    pids = {phase: reports[phase]['ordinary']['pid'] for phase in PHASES}
    assert all(pids[phase] == reports[phase]['fixed']['pid'] for phase in PHASES)
    for scenario in SCENARIOS:
        saved, reopened = (reports[phase][scenario] for phase in PHASES)
        verify_report_pair(scenario, saved, reopened)
        opened = [verify_closed(args.out / f'closed-{phase}-{scenario}', scenario, phase, report)
                  for phase, report in zip(PHASES, (saved, reopened), strict=True)]
        assert 0 < opened[0] < opened[1]
    write(args.out / 'verified.json', {
        'apkSha256': digest(args.apk), 'probeSha256': digest(REPO / TARGET),
        'verifierSha256': digest(Path(__file__)),
        'environment': environment, 'networkAndViewport': observed, 'pids': pids,
        'closedFilesSha256': hashes, 'sqliteQuickCheck': 'ok',
        'scenarios': {key: reports['reopen'][key]['replay'] for key in SCENARIOS},
        'readingParagraphs': {
            key: {
                'saved': reports['save'][key]['paragraph'] + 1,
                'resumed': reports['reopen'][key]['paragraph'] + 1,
                'afterReplayLaunch': CLOSED_PARAGRAPH_INDEX['reopen'] + 1,
            } for key in SCENARIOS
        },
        'totalReceiptsPerLibrary': 4, 'totalMemoryEventsPerLibrary': 4,
    })
    print('Verified ordinary and fixed reading and replay against four closed SQLite copies.', flush=True)


def main():
    if not __debug__:
        raise RuntimeError('verification requires enabled assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('adb', 'flutter', 'apk', 'out', 'environment'):
        parser.add_argument(f'--{key}', type=lambda value: Path(value).resolve(), required=True)
    for key in ('device', 'avd'):
        parser.add_argument(f'--{key}', required=True)
    run(parser.parse_args())


if __name__ == '__main__':
    main()
