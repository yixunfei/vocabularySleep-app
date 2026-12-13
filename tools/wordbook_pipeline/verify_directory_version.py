"""Read closed native databases and verify the offline directory update."""

import argparse
import hashlib
import json
import sqlite3
import tarfile
from contextlib import closing
from pathlib import Path
from shutil import copyfileobj
from tempfile import TemporaryDirectory

from inventory import digest
from pipeline import write_json
from refresh_local_directory import content_rows, glosses
from verify_local_directory import owned, read


BOOK = 'c63a463d-14f3-5f45-8863-288111389c60'
PHASES = ('install', 'reopen')
NOTE = 'isolated directory version note'


def connect(path):
    return closing(sqlite3.connect(path.resolve(strict=True).as_uri()+'?mode=ro&immutable=1', uri=True))


def check_package(root, target):
    manifest_path = owned(root, 'manifest.json')
    assert digest(manifest_path) == target['packageSha256']
    manifest = read(manifest_path)
    assert manifest['book']['book_id'] == target['bookId'] == BOOK
    assert manifest['source']['sha256'] == target['sourceSha256']
    assert manifest['items'] == target['items'] and manifest['release_allowed'] is False
    files = {row['path']: row for row in manifest['files']}
    assert set(files) | {'manifest.json'} == {child.name for child in root.iterdir()}
    for name, row in files.items():
        payload = owned(root, name)
        assert payload.stat().st_size == row['bytes'] and digest(payload) == row['sha256']


def verify_rows(db, installed, old, new, local_id, samples, details):
    before, after = [owned(installed, row['packageSha256']) for row in (old, new)]
    for package, target in ((before, old), (after, new)):
        check_package(package, target)
    positions = {}
    with connect(before/'content.sqlite') as original, connect(after/'content.sqlite') as current:
        rows = []
        for position, (baseline, latest) in enumerate(zip(content_rows(original), content_rows(current), strict=True)):
            assert baseline[:4] == latest[:4]
            rows.append(latest[:5])
            if baseline[4] != latest[4]:
                positions[position] = (baseline, latest)
            else:
                assert baseline == latest
    assert len(rows) == old['items'] == new['items'] == 1571
    active = db.execute('''
        SELECT s.book_item_id,s.entry_id,w.sort_index,w.word,r.revision,w.id,s.study_id
        FROM v2_study_items s JOIN v2_app_word_refs r ON r.study_id=s.study_id
        JOIN words w ON w.id=r.word_id WHERE w.wordbook_id=? ORDER BY w.sort_index,w.id
    ''', (local_id,)).fetchall()
    assert rows == [row[:5] for row in active]
    assert list(positions) == [case['position'] for case in samples]
    assert len(details) == len(positions) == 7
    for case, result in zip(samples, details, strict=True):
        position = case['position']
        original, current = positions[position]
        assert current[:5] == tuple(case[key] for key in ('itemId', 'entryId', 'ordinal', 'lemma', 'revision'))
        assert original[4] == case['previousRevision']
        assert glosses(original[5]) == [{'language': 'zh', 'text': '无'}]
        assert glosses(current[5]) == [{'language': 'zh', 'text': case['meaning']}]
        assert (result['wordId'], result['studyId']) == active[position][5:]
        assert (result['revision'], result['meaning']) == (case['revision'], case['meaning'])
    return hashlib.sha256(json.dumps(rows, ensure_ascii=False).encode()).hexdigest()


def verify_closed(root, logs, platform, baseline, catalog):
    current, previous = read(catalog), read(baseline)
    old, new = [next(row for row in fixture['books'] if row['bookId'] == BOOK) for fixture in (previous, current)]
    assert old['sourceSha256'] == new['sourceSha256'] and old['packageSha256'] != new['packageSha256']
    samples = [row for row in current['reviewedGlosses'] if row['bookId'] == BOOK]
    reports = []
    fixture = digest(catalog)
    for phase in PHASES:
        path = owned(root, f'directory-update-{phase}.json')
        report = read(path)
        log = owned(logs, f'{phase}.log')
        text = log.read_text(encoding='utf-8', errors='replace')
        assert 'All tests passed!' in text and 'Offline directory updates an installed book' in text
        assert 'EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK' not in text and 'Warning: A call to tap()' not in text
        assert (report['platform'], report['phase'], report['fixtureSha256']) == (platform, phase, fixture)
        assert (report['packageId'], report['originalPackageId'], report['generation']) == (
            new['packageSha256'], old['packageSha256'], 2)
        assert (report['note'], report['timesPlayed'], report['fixedMeaning']) == (NOTE, 7, '无')
        reports.append(dict(report, reportSha256=digest(path), logSha256=digest(log)))
    first, last = reports
    assert 0 < first['pid'] != last['pid'] > 0
    assert all(first[key] == last[key] for key in ('wordId', 'wordbookId', 'snapshotId', 'details'))
    local_id = last['wordbookId']
    word_id, study_id = last['wordId'], first['details'][0]['studyId']
    database = owned(root, 'support/vocabulary.db')
    assert all(not Path(str(database)+suffix).exists() for suffix in ('-wal', '-shm', '-journal'))
    installed = owned(root, f'content/versions/{BOOK}')
    assert {path.name for path in installed.iterdir()} == {old['packageSha256'], new['packageSha256']}
    with connect(database) as db:
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
        assert db.execute('PRAGMA foreign_key_check').fetchall() == []
        assert db.execute('SELECT book_id,package_id,generation FROM v2_active_content').fetchall() == [
            (BOOK, new['packageSha256'], 2)]
        assert db.execute('SELECT book_id,package_id,generation,wordbook_id FROM v2_app_books').fetchall() == [
            (BOOK, new['packageSha256'], 2, local_id)]
        assert db.execute('''
            SELECT expected_generation,resulting_generation,added,reused,retired,reactivated,conflicts
            FROM v2_app_updates WHERE wordbook_id=? AND package_id=?
        ''', (local_id, new['packageSha256'])).fetchall() == [(1, 2, 0, new['items'], 0, 0, 0)]
        assert db.execute('SELECT count(*) FROM v2_app_updates').fetchone() == (1,)
        fixed = db.execute('''
            SELECT word_id,study_id,package_id,revision,overlay_version,overlay_event_id
            FROM v2_practice_content_items WHERE snapshot_id=?
        ''', (last['snapshotId'],)).fetchall()
        assert fixed == [(word_id, study_id, old['packageSha256'], samples[0]['previousRevision'], 1, 'directory-probe-note')]
        ops, version = db.execute('SELECT ops_json,version FROM v2_overlays WHERE study_id=?', (study_id,)).fetchone()
        assert version == 1 and json.loads(ops) == [{'op': 'set', 'path': ['extensions', 'directoryProbeNote'], 'value': NOTE}]
        assert db.execute('SELECT times_played FROM progress WHERE word_id=?', (word_id,)).fetchone() == (7,)
        order = verify_rows(db, installed, old, new, local_id, samples, last['details'])
    return dict(format='wordbook.p4.directory-version-update.v1', platform=platform,
                baselineSha256=digest(baseline), fixtureSha256=fixture, bookId=BOOK, items=new['items'],
                orderedIdentitySha256=order, databaseSha256=digest(database), runs=reports, integrity='ok',
                realUserMigrationAllowed=False, releaseAllowed=False)


def archive_root(archive, destination):
    with tarfile.open(archive, 'r') as reader:
        members = {member.name: member for member in reader.getmembers()}
        assert len(members) == len(reader.getmembers())
        for name, member in members.items():
            parts = Path(name).parts
            assert parts[0] == 'versionrun' and '..' not in parts and '\\' not in name and ':' not in name
            if not member.isdir():
                assert member.isfile()
                output = destination.joinpath(*parts)
                output.parent.mkdir(exist_ok=True, parents=True)
                with output.open('xb') as stream, reader.extractfile(member) as data:
                    copyfileobj(data, stream)
    return destination/'versionrun'


def main():
    if not __debug__:
        raise RuntimeError('run verification with Python assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    for param in ('logs', 'baseline', 'catalog', 'out'):
        parser.add_argument('--'+param, required=True, type=Path)
    sources = parser.add_mutually_exclusive_group(required=True)
    sources.add_argument('--run', type=Path)
    sources.add_argument('--archive', type=Path)
    args = parser.parse_args()
    if args.archive:
        with TemporaryDirectory(prefix='directory-version-') as directory:
            result = verify_closed(archive_root(args.archive, Path(directory)), args.logs, 'android',
                                   args.baseline, args.catalog)
        result['archiveSha256'] = digest(args.archive)
    else:
        result = verify_closed(args.run.resolve(strict=True), args.logs, 'windows', args.baseline, args.catalog)
    write_json(args.out, result)
    print(f"Verified {result['platform']}, {result['items']} ordered items and two processes.")


if __name__ == '__main__':
    main()
