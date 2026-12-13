"""Verify the native 50k objective and mixed practice sessions from closed files."""

import argparse
import json
import math
from pathlib import Path, PureWindowsPath

from inventory import digest
from local_capacity_android import write
from verify_local_capacity import order_digest, owned
from verify_portable_transfer import checksums
from verify_projected_real50k import (
    PACKAGE_SHA, SOURCE_SHA, WORD_COUNT, closed_database, load_fixture,
)


MODES = ('meaning_choice', 'spelling', 'mixed')
MIXED = ('flashcard', 'meaning_choice', 'spelling')
INSTALL_ANSWERS = 3
TOTAL_ANSWERS = 33


def read(path):
    return json.loads(path.read_text(encoding='utf-8-sig'))


def resolved(mode, index):
    return MIXED[index % len(MIXED)] if mode == 'mixed' else mode


def timings(samples, key):
    values = sorted(row[key] for row in samples if row[key] is not None)
    assert values and all(type(value) is int and value > 0 for value in values)
    return dict(count=len(values), p50Micros=values[math.ceil(len(values) * .5) - 1],
                p95Micros=values[math.ceil(len(values) * .95) - 1], maxMicros=values[-1])


def read_phases(run, platform):
    reports = {}
    for phase in ('install', 'reopen'):
        path = owned(run, f'runtime/question-types-{phase}.json')
        log = owned(run, f'{phase}.log')
        text = log.read_text(encoding='utf-8-sig')
        assert 'real50k pinned meaning choice, spelling and mixed resume' in text
        assert 'All tests passed.' in text
        report = read(path)
        assert (report['platform'], report['buildMode'], report['phase']) == (platform, 'profile', phase)
        assert (report['sourceSha256'], report['packageSha256'], report['words']) == (SOURCE_SHA, PACKAGE_SHA, WORD_COUNT)
        assert type(report['pid']) is int and report['pid'] > 0
        assert report['cases'].keys() == set(MODES)
        assert all(report['viewport'][key] > 0 for key in ('width', 'height', 'pixelRatio'))
        reports[phase] = dict(report, reportSha256=digest(path), logSha256=digest(log))
    initial, reopened = reports.values()
    assert initial['pid'] != reopened['pid'] and initial['wordbookId'] == reopened['wordbookId']
    assert len({case['sessionId'] for case in reopened['cases'].values()}) == len(MODES)
    return reports


def verify_samples(mode, phase, case, words):
    start, end = (0, INSTALL_ANSWERS) if phase == 'install' else (INSTALL_ANSWERS, TOTAL_ANSWERS)
    assert case['cursor'] == end
    samples = case['samples']
    assert [row['index'] for row in samples] == list(range(start, end))
    for row in samples:
        index = row['index']
        kind = resolved(mode, index)
        assert (row['resolvedType'], row['nextType']) == (kind, resolved(mode, index + 1))
        assert row['wordId'] == words[index][0] and row['remembered'] is (index % 4 != 2)
        if kind == 'flashcard':
            assert row['evaluationMicros'] is None
        else:
            assert type(row['evaluationMicros']) is int and row['evaluationMicros'] > 0
        assert 0 < row['interactiveMicros'] <= row['settledMicros']
        assert type(row['nextScrolled']) is bool
    return samples


def verify_session(db, mode, reports, words, expected, book):
    start = reports['install']['cases'][mode]
    finish = reports['reopen']['cases'][mode]
    session = start['sessionId']
    assert session == finish['sessionId']
    initial = verify_samples(mode, 'install', start, words)
    continued = verify_samples(mode, 'reopen', finish, words)
    answers = initial + continued
    count_remembered = sum(row['remembered'] for row in answers)
    assert db.execute('SELECT total,cursor,remembered FROM practice_sessions WHERE session_id=?',
                      (session,)).fetchall() == [(WORD_COUNT, TOTAL_ANSWERS, count_remembered)]
    status, view = db.execute('SELECT status,view_json FROM practice_session_recovery WHERE session_id=?',
                              (session,)).fetchone()
    assert status == 'paused' and json.loads(view)['defaultQuestionType'] == mode
    snapshot, = db.execute('SELECT snapshot_id FROM v2_practice_session_content WHERE session_id=?',
                           (session,)).fetchone()
    queue = db.execute('''
        SELECT q.question_index,q.word_id,q.study_id,s.book_id,s.book_item_id,s.entry_id,
               q.package_id,q.revision,q.ordinal,q.gloss_language,q.overlay_version,
               q.overlay_revision,q.overlay_event_id
        FROM v2_practice_content_items q
        JOIN v2_study_items s ON s.local_id=q.word_id AND s.study_id=q.study_id
        WHERE q.snapshot_id=? ORDER BY q.question_index
    ''', (snapshot,)).fetchall()
    assert queue == [(index, word_id, study, book, item, entry, PACKAGE_SHA, rev, ordinal,
                      'zh', 0, None, None)
                     for index, ((word_id, _, study), (_, item, entry, rev, ordinal))
                     in enumerate(zip(words, expected))]
    receipts = db.execute('SELECT question_index,payload FROM practice_answer_receipts '
                          'WHERE session_id=? ORDER BY question_index', (session,)).fetchall()
    assert [index for index, _ in receipts] == list(range(TOTAL_ANSWERS))
    for (index, payload), sample in zip(receipts, answers):
        answer = json.loads(payload)
        current = answer['entry']
        word_id, head, study = words[index]
        _, item, entry, revision, _ = expected[index]
        assert (current['id'], current['word'], current['entryUid']) == (word_id, head, study)
        ref = answer['contentReference']
        assert (ref['book_id'], ref['book_item_id'], ref['entry_id'], ref['revision'],
                ref['package_id'], ref['study_id']) == (book, item, entry, revision, PACKAGE_SHA, study)
        assert answer['contentSnapshotId'] == snapshot
        assert answer['questionType'] == sample['resolvedType'] and answer['remembered'] is sample['remembered']
        assert answer['objectiveCorrect'] is (None if sample['resolvedType'] == 'flashcard' else sample['remembered'])
    ordered_identity = order_digest([(words[row[0]][1], row[4], row[5], row[7], row[8]) for row in queue])
    assert ordered_identity == order_digest(expected)
    return dict(sessionId=session, snapshotId=snapshot, queue=WORD_COUNT, orderedItemsSha256=ordered_identity,
                receipts=TOTAL_ANSWERS, remembered=count_remembered,
                firstResume=continued[0], continued=continued[1:],
                advance=timings(continued[1:], 'interactiveMicros'),
                objectiveEvaluation=timings(continued[1:], 'evaluationMicros'))


def verify_run(run, platform, package, manifest, expected):
    reports = read_phases(run, platform)
    selected = reports['reopen']['wordbookId']
    book = manifest['book']['book_id']
    root = owned(run, 'runtime')
    path = owned(root, 'support/vocabulary.db')
    with closed_database(path) as db:
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
        assert not db.execute('PRAGMA foreign_key_check').fetchall()
        assert db.execute('SELECT version FROM v2_app_catalog_meta').fetchall() == [(3,)]
        words = db.execute('''
            SELECT w.id,w.word,s.study_id FROM words w
            JOIN v2_study_items s ON s.local_id=w.id
            WHERE w.wordbook_id=? ORDER BY w.sort_index,w.id
        ''', (selected,)).fetchall()
        assert [word for _, word, _ in words] == [row[0] for row in expected]
        assert db.execute('SELECT count(*) FROM practice_sessions').fetchone() == (len(MODES),)
        assert db.execute('SELECT count(*) FROM v2_practice_content_items').fetchone() == (len(MODES) * WORD_COUNT,)
        assert db.execute('SELECT count(*) FROM practice_answer_receipts').fetchone() == (len(MODES) * TOTAL_ANSWERS,)
        assert not db.execute('SELECT * FROM practice_writer_lease').fetchall()
        cases = {mode: verify_session(db, mode, reports, words, expected, book) for mode in MODES}
        memory = [(row['wordId'], 'remembered' if row['remembered'] else 'weak')
                  for phase in ('install', 'reopen') for mode in MODES
                  for row in reports[phase]['cases'][mode]['samples']]
        assert db.execute('SELECT word_id,event_kind FROM word_memory_events ORDER BY id').fetchall() == memory
    ledger = owned(root, 'lexicon-runtime.sqlite')
    with closed_database(ledger) as db:
        (generation, database, content), = db.execute(
            'SELECT generation,database_path,content_root FROM runtime_selections').fetchall()
        assert (generation, database.replace('\\', '/'), content) == (1, 'support/vocabulary.db', 'content')
    installed = owned(root, f'content/versions/{book}/{PACKAGE_SHA}')
    members = checksums(installed)
    assert members == checksums(package)
    host = owned(run, 'runner-sha256.json' if platform == 'windows' else 'transport.json')
    extra = {}
    if platform == 'android':
        transport = read(host)
        assert transport['closedFilesSha256'] == checksums(root)
        assert transport['offlineEmulator'] is True
        probe = transport['probe']
        device_path = run.parent/'device.json'
        device = read(device_path)
        assert digest(device_path) == transport['environmentEvidenceSha256']
        assert all(device[key] == transport['environment'][key] for key in ('abi', 'api', 'bootId'))
        assert device['readOnly'] is True and device['serial'] not in (run.parent/'devices-verified-after.txt').read_text()
        assert (device['kernelQemu'], device['airplane'], device['wifi'], device['data']) == ('1', '1', '0', '0')
        assert transport['apkSha256'] == digest(run.parent/'probe.apk')
        extra['android'] = dict(device=device, apkSha256=transport['apkSha256'], exportedFiles=len(transport['closedFilesSha256']))
    else:
        probe = read(owned(run, 'probe-sha256.json'))
    probe = {PureWindowsPath(row['Path']).name: row['Hash'].lower() for row in probe}
    assert probe.keys() == {'lexicon_real50k_question_types_test.dart', 'lexicon_real50k_question_controls.dart'}
    assert all(len(value) == 64 and set(value) <= set('0123456789abcdef') for value in probe.values())
    return dict(phases={phase: {key: value for key, value in report.items() if key != 'cases'}
                        for phase, report in reports.items()}, cases=cases,
                memoryEvents=len(memory), installedFiles=len(members), databaseSha256=digest(path),
                runnerEvidenceSha256=digest(host), probeSha256=probe, **extra)


def main():
    if not __debug__:
        raise RuntimeError('verification requires enabled assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('source', 'package', 'out'):
        parser.add_argument(f'--{name}', type=lambda value: Path(value).resolve(), required=True)
    for platform in ('windows', 'android'):
        parser.add_argument(f'--{platform}', type=Path)
    args = parser.parse_args()
    manifest, expected = load_fixture(args.source, args.package)
    results = {platform: verify_run(path.resolve(strict=True), platform, args.package, manifest, expected)
               for platform in ('windows', 'android') if (path := getattr(args, platform)) is not None}
    assert results
    orders = {case['orderedItemsSha256'] for result in results.values() for case in result['cases'].values()}
    assert len(orders) == 1
    assert len({tuple(sorted(result['probeSha256'].items())) for result in results.values()}) == 1
    write(args.out, dict(format='wordbook.p6.real50k-question-types.v1', isolated=True,
                         sourceSha256=SOURCE_SHA, packageSha256=PACKAGE_SHA, words=WORD_COUNT,
                         releaseAllowed=False, realUserMigrationAllowed=False,
                         physicalAndroidDeviceTested=False, physicalDisplayMeasured=False, platforms=results))


if __name__ == '__main__':
    main()
