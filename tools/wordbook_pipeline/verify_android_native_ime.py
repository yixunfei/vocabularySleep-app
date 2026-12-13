"""Verify an isolated Android spelling run from raw IME and database captures."""

import argparse
import gzip
import json
import re
import sqlite3
from contextlib import closing
from pathlib import Path

from release_artifacts import digest


IME = 'com.google.android.inputmethod.latin/com.android.inputmethod.latin.LatinIME'
MANIFEST = '8e28f997e3cf35d27b7ad793ff8c50970b0d03fb99b6f330a68fd971a68dd760'


def read_json(path):
    return json.loads(path.read_text(encoding='utf-8-sig'))


def fixture_order(path):
    manifest_path = path / 'manifest.json'
    assert digest(manifest_path) == MANIFEST
    manifest = read_json(manifest_path)
    assert manifest['entries'] == manifest['items'] == 47
    assert manifest['release_allowed'] is False
    records = {}
    for member in manifest['files']:
        source = path / member['path']
        assert digest(source) == member['sha256']
        if member['kind'] in {'entries', 'items'}:
            with gzip.open(source, 'rt', encoding='utf-8') as stream:
                records[member['kind']] = [json.loads(line) for line in stream]
    entries = {entry['entry_id']: entry for entry in records['entries']}
    order = []
    for item in sorted(records['items'], key=lambda value: value['ordinal']):
        entry = entries[item['entry_id']]
        order.append((entry['lemma'], item['item_id'], item['entry_id'],
                      entry['revision'], MANIFEST, item['ordinal']))
    assert len(order) == 47
    assert [item[0] for item in order[:2]] == ['vacation', 'travel']
    return manifest['book']['book_id'], order


def verify_database(path, session, book, order):
    with closing(sqlite3.connect(path.resolve().as_uri() + '?mode=ro', uri=True)) as db:
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
        assert db.execute('PRAGMA foreign_key_check').fetchall() == []
        assert db.execute('SELECT session_id,total,cursor,remembered FROM practice_sessions'
                          ).fetchall() == [(session, 47, 1, 1)]
        assert db.execute('SELECT status FROM practice_session_recovery WHERE session_id=?',
                          (session,)).fetchall() == [('paused',)]
        rows = db.execute('''
            SELECT w.word,s.book_item_id,s.entry_id,q.revision,q.package_id,q.ordinal,
                   s.study_id,w.id
            FROM v2_practice_session_content c
            JOIN v2_practice_content_items q ON c.snapshot_id=q.snapshot_id
            JOIN v2_study_items s ON q.study_id=s.study_id AND q.word_id=s.local_id
            JOIN words w ON q.word_id=w.id
            JOIN v2_app_word_refs r ON r.word_id=w.id AND r.study_id=s.study_id
                 AND r.package_id=q.package_id AND r.revision=q.revision
            WHERE c.session_id=? AND s.book_id=? ORDER BY q.question_index
        ''', (session, book)).fetchall()
        assert [row[:6] for row in rows] == order
        [(receipt_session, index, raw)] = db.execute(
            'SELECT session_id,question_index,payload FROM practice_answer_receipts'
        ).fetchall()
        receipt = json.loads(raw)
        assert (receipt_session, index, receipt['questionType']) == (session, 0, 'spelling')
        assert receipt['objectiveCorrect'] is True and receipt['remembered'] is True
        first = rows[0]
        reference = receipt['contentReference']
        assert (reference['book_id'], reference['book_item_id'], reference['entry_id'],
                reference['revision'], reference['package_id'], reference['study_id']
                ) == (book, *first[1:5], first[6])
        assert (receipt['entry']['word'], receipt['entry']['id']) == (first[0], first[7])
        assert db.execute('SELECT word_id,quality FROM word_memory_events').fetchall() == [
            (first[7], receipt['quality'])
        ]
        return {
            'sha256': digest(path), 'bindings': len(rows), 'cursor': 1,
            'receipts': 1, 'memoryEvents': 1, 'integrity': 'ok',
            'foreignKeys': 'ok', 'firstStudyId': first[6], 'receipt': receipt,
            'firstItemId': first[1], 'firstEntryId': first[2],
        }


def verify_capture(run, fixture):
    book, order = fixture_order(fixture)
    device = read_json(run / 'device.json')
    assert re.fullmatch(r'emulator-\d+', device['serial']) and device['avd']
    assert (device['defaultIme'], device['airplaneMode'], device['wifi'],
            device['mobileData'], device['routes']) == (IME, '1', '0', '0', [])
    assert 'Override size: 750x1334' in device['screen']
    assert 'Override density: 320' in device['density']
    ready = read_json(run / 'ready.json')
    install = read_json(run / 'install.json')
    reopen = read_json(run / 'reopen.json')
    session = ready['sessionId']
    assert ready['mockTextInputRegistered'] is False and ready['keyboardAction'] == 'done'
    assert ready['pid'] == install['pid'] and install['pid'] != reopen['pid']
    assert {install['sessionId'], reopen['sessionId']} == {session}
    assert (install['cursor'], install['remembered'], install['correctFeedback']) == (1, 1, True)
    assert (reopen['cursor'], reopen['remembered'], reopen['spellingFieldEmpty']) == (1, 1, True)
    texts = [text.lower() for text in install['texts']]
    assert texts[-3:] == ['vacatiox', 'vacatio', 'vacation']
    taps = read_json(run / 'taps.json')
    assert [tap['key'] for tap in taps] == [*'vacatiox', 'backspace', 'n', 'done']
    assert all(0 <= tap['x'] < 750 and 0 <= tap['y'] < 1334 for tap in taps)
    dump = (run / 'ime-focused.txt').read_text(encoding='utf-8')
    assert IME in dump and 'mInputShown=true' in dump
    assert re.search(r'mCurClient=.*mPid=' + str(install['pid']) + r'\b', dump)
    assert 'packageName=group.zn.xianyushengxi' in dump
    assert 'io.flutter.plugin.editing.InputConnectionAdaptor' in dump
    assert (run / 'artifacts-restored.status').read_text().strip() == 'passed'
    phases = {}
    for phase, marker in [('install', install), ('reopen', reopen)]:
        log_path = run / f'{phase}.log'
        log = log_path.read_text(encoding='utf-8-sig')
        assert 'All tests passed!' in log and 'overflowed' not in log
        db_folder = run / f'db-{phase}'
        runtime = read_json(db_folder / 'runtime.json')
        assert (runtime['pid'], runtime['platform'], runtime['words'], runtime['canonical']
                ) == (marker['pid'], 'android', 47, True)
        checked = verify_database(db_folder / 'vocabulary.db', session, book, order)
        phases[phase] = {**marker, 'database': checked, 'logSha256': digest(log_path)}
    first, second = [phases[phase]['database'] for phase in ('install', 'reopen')]
    assert first['receipt'] == second['receipt']
    for db in (first, second):
        del db['receipt']  # Retain source identities without publishing copied glosses.
    return {
        'format': 'wordbook.runtime.android-ime.v1', 'scope': 'offline_emulator',
        'platform': 'android', 'physicalDevice': False, 'isolated': True,
        'releaseAllowed': False, 'fixtureManifestSha256': MANIFEST,
        'device': device,
        'ime': {'component': IME, 'inputConnection': 'Flutter InputConnectionAdaptor',
                'action': ready['keyboardAction'], 'mockTextInputRegistered': False,
                'taps': taps, 'dumpsysSha256': digest(run / 'ime-focused.txt'),
                'keyboardScreenshotSha256': digest(run / 'keyboard.png')},
        'phases': phases, 'hostArtifactsRestored': True,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--run', type=Path, required=True)
    parser.add_argument('--fixture', type=Path, required=True)
    parser.add_argument('--out', type=Path, required=True)
    args = parser.parse_args()
    evidence = verify_capture(args.run, args.fixture)
    with args.out.open('x', encoding='utf-8', newline='\n') as output:
        output.write(json.dumps(evidence, ensure_ascii=False, indent=2) + '\n')
    print('Verified two isolated Android processes, 47 bindings and one correct spelling receipt.')


if __name__ == '__main__':
    main()
