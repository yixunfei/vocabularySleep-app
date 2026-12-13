"""Verify an offline directory and both isolated application runs."""

import argparse
import hashlib
import json
import sqlite3
from contextlib import closing
from pathlib import Path

from inventory import digest
from verify_local_capacity import owned


WORD_IT = 'fd74ab62-bfcb-5144-a6bc-9d3a0f7b0516'
GLOSS_FIELDS = ('bookId', 'position', 'itemId', 'entryId', 'lemma', 'meaning', 'revision')


def read(path):
    return json.loads(path.read_text(encoding='utf-8-sig'))


def inventory(catalog_path, expected_digest, *, backup_content=None):
    assert digest(catalog_path) == expected_digest
    catalog = read(catalog_path)
    assert catalog['format'] == 'wordbook.local-directory-fixture.v1'
    assert catalog['releaseAllowed'] is False
    books = catalog['books']
    assert len(books) == len({book['bookId'] for book in books}) == 967
    categories = {book['category'][0] for book in books}
    eligible = [book for book in books if book['structureComplete']]
    available = [book for book in books if 'package' in book]
    assert len(categories) == 19 and len(eligible) >= 2 and len(available) in (2, len(eligible))
    assert all(book['releaseAllowed'] is False for book in books)
    payload_bytes = file_count = 0
    packages = {}
    for book in available:
        assert book['structureComplete']
        if backup_content is None:
            package = owned(catalog_path.parent, book['package'])
        else:
            package = owned(backup_content, f"versions/{book['bookId']}/{book['packageSha256']}")
        manifest = read(owned(package, 'manifest.json'))
        assert digest(package / 'manifest.json') == book['packageSha256']
        assert manifest['release_allowed'] is False
        assert manifest['book']['book_id'] == book['bookId']
        assert manifest['source']['sha256'] == book['sourceSha256']
        assert (manifest['entries'], manifest['items']) == (book['entries'], book['items'])
        files = {item['path']: item for item in manifest['files']}
        assert len(files) == len(manifest['files'])
        assert set(files) | {'manifest.json'} == {file.name for file in package.iterdir()}
        for name, info in files.items():
            payload = owned(package, name)
            assert payload.stat().st_size == info['bytes'] and digest(payload) == info['sha256']
        size = sum(info['bytes'] for info in files.values()) + (package / 'manifest.json').stat().st_size
        assert size == book['packageBytes']
        payload_bytes += size
        file_count += len(files) + 1
        packages[book['bookId']] = (book, package)
    return catalog, packages, dict(
        books=len(books), categories=len(categories), structural=len(eligible), held=len(books)-len(eligible),
        packages=len(available), packagedItems=sum(book['items'] for book in available),
        packageBytes=payload_bytes, filesVerified=file_count,
    )


def installation_samples(packages, reviewed=()):
    candidates = sorted(packages.values(), key=lambda entry: (-entry[0]['items'], entry[0]['path']))[:2]
    if WORD_IT in packages and packages[WORD_IT] not in candidates:
        candidates.append(packages[WORD_IT])
    for book_id in dict.fromkeys(row['bookId'] for row in reviewed):
        if packages[book_id] not in candidates:
            candidates.append(packages[book_id])
    return candidates


def application_runs(root, logs, catalog_sha, packages, platform, held, reviewed=()):
    candidates = installation_samples(packages, reviewed)
    selected = {book['bookId']: (book, path) for book, path in candidates}
    counts = {book['name']: book['items'] for book, _ in candidates}
    expected_glosses = [{key: row[key] for key in GLOSS_FIELDS} for row in reviewed]
    reports = {}
    for phase in ('install', 'reopen'):
        log = owned(logs, f'{phase}.log')
        path = owned(root, f'offline-directory-{phase}.json')
        text = log.read_text(encoding='utf-8', errors='replace')
        assert 'All tests passed!' in text and 'AppShell browses the pinned 967-book directory' in text
        assert 'EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK' not in text and 'Warning: A call to tap()' not in text
        report = read(path)
        assert (report['platform'], report['phase'], report['catalogSha256']) == (platform, phase, catalog_sha)
        assert (report['entries'], report['categories'], report['held'], report['localPackages']) == (
            967, 19, held, len(packages))
        assert report['installed'] == counts
        assert report.get('reviewedGlosses', []) == expected_glosses
        assert all(isinstance(value, int) and value > 0 for value in report['elapsedMicros'].values())
        assert sum(key.startswith('install:') for key in report['elapsedMicros']) == (
            len(candidates) if phase == 'install' else 0)
        reports[phase] = dict(report, logSha256=digest(log), reportSha256=digest(path))
    assert reports['install']['pid'] != reports['reopen']['pid']
    db_path = owned(root, 'support/vocabulary.db')
    for suffix in ('-wal', '-shm', '-journal'):
        assert not Path(str(db_path) + suffix).exists()
    with closing(sqlite3.connect(db_path.as_uri() + '?mode=ro&immutable=1', uri=True)) as db:
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
        assert db.execute('PRAGMA foreign_key_check').fetchall() == []
        catalog_rows = {(book_id, book['packageSha256'], 1) for book_id, (book, _) in selected.items()}
        assert set(db.execute('SELECT book_id,package_id,generation FROM v2_app_books')) == catalog_rows
        jobs = {(book_id, book['packageSha256'], book['items'], book['items'], 'complete')
                for book_id, (book, _) in selected.items()}
        stored_jobs = db.execute(
            'SELECT book_id,package_id,expected_items,staged_items,status FROM v2_app_import_jobs'
        ).fetchall()
        assert len(stored_jobs) == len(jobs) and set(stored_jobs) == jobs
        assert db.execute('SELECT count(*) FROM v2_app_import_rows').fetchone() == (0,)
        assert db.execute('SELECT count(*) FROM v2_app_word_refs').fetchone() == (sum(counts.values()),)
        installed = [inspect_copy(db, root, book, package) for book, package in candidates]
    versions = owned(root, 'content/versions')
    assert {book.name for book in versions.iterdir()} == set(selected)
    result = dict(runs=reports, installed=installed, nativeDatabaseSha256=digest(db_path), integrity='ok')
    if reviewed:
        result['reviewedGlosses'] = inspect_glosses(versions, selected, reviewed)
        assert result['reviewedGlosses'] == expected_glosses
    return result


def inspect_glosses(versions, selected, reviewed):
    verified = []
    assert len({(row['bookId'], row['itemId']) for row in reviewed}) == len(reviewed)
    for row in reviewed:
        book, _ = selected[row['bookId']]
        package = owned(versions, f"{book['bookId']}/{book['packageSha256']}")
        db_path = owned(package, 'content.sqlite')
        with closing(sqlite3.connect(db_path.as_uri()+'?mode=ro&immutable=1', uri=True)) as content:
            item, entry, ordinal, lemma, revision, detail = content.execute('''
                SELECT b.item_id,b.entry_id,b.ordinal,e.lemma,e.revision,e.detail
                FROM book_items b JOIN entries e USING(entry_id) ORDER BY b.ordinal,b.item_id
                LIMIT 1 OFFSET ?
            ''', (row['position'],)).fetchone()
        glosses = [gloss for sense in json.loads(detail)['senses'] for gloss in sense['glosses']]
        assert ordinal == row['ordinal'] and revision != row['previousRevision']
        assert len(glosses) == 1 and glosses[0]['language'] == 'zh'
        verified.append(dict(bookId=book['bookId'], position=row['position'], itemId=item, entryId=entry,
                             lemma=lemma, meaning=glosses[0]['text'], revision=revision))
    return verified


def inspect_copy(db, root, book, package):
    book_id, package_id = book['bookId'], book['packageSha256']
    copy = owned(root, f'content/versions/{book_id}/{package_id}')
    originals = {path.name: digest(path) for path in package.iterdir()}
    assert originals == {path.name: digest(path) for path in copy.iterdir()}
    wordbook_id, name, path, count = db.execute('''
        SELECT w.id,w.name,w.path,w.word_count FROM wordbooks w
        JOIN v2_app_books b ON b.wordbook_id=w.id WHERE b.book_id=?
    ''', (book_id,)).fetchone()
    assert (name, path, count) == (book['name'], f'lexicon:v2:{book_id}', book['items'])
    rows = db.execute('''
        SELECT w.word,s.book_id,s.book_item_id,s.entry_id,r.revision,w.sort_index
        FROM words w JOIN v2_app_word_refs r ON r.word_id=w.id
        JOIN v2_study_items s ON s.local_id=w.id AND s.study_id=r.study_id
        WHERE w.wordbook_id=? AND r.package_id=? ORDER BY w.sort_index,w.id
    ''', (wordbook_id, package_id)).fetchall()
    source = package / 'content.sqlite'
    with closing(sqlite3.connect(source.as_uri() + '?mode=ro&immutable=1', uri=True)) as content:
        expected = content.execute('''
            SELECT e.lemma,b.book_id,b.item_id,b.entry_id,e.revision,b.ordinal
            FROM book_items b JOIN entries e USING(entry_id) ORDER BY b.ordinal
        ''').fetchall()
    assert rows == expected and len(rows) == book['items']
    heads = [row[0] for row in rows]
    order = hashlib.sha256(json.dumps(heads, ensure_ascii=False, separators=(',', ':')).encode()).hexdigest()
    identities = hashlib.sha256(json.dumps(rows, ensure_ascii=False, separators=(',', ':')).encode()).hexdigest()
    return dict(bookId=book_id, packageSha256=package_id, installedItems=len(rows),
                byteIdenticalFiles=len(originals), headwordOrderSha256=order, orderedItemIdentitySha256=identities)


def main():
    if not __debug__:
        raise RuntimeError('run verification with Python assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--catalog', required=True, type=Path)
    parser.add_argument('--sha256', required=True)
    parser.add_argument('--run', type=Path)
    parser.add_argument('--logs', type=Path)
    parser.add_argument('--platform', default='windows', choices=('windows', 'android'))
    parser.add_argument('--out', required=True, type=Path)
    args = parser.parse_args()
    if (args.run is None) != (args.logs is None):
        parser.error('--run and --logs must be provided together')
    catalog, packages, scope = inventory(args.catalog.resolve(strict=True), args.sha256)
    evidence = dict(format='wordbook.p6.offline-directory.v1', fixtureSha256=args.sha256,
                    governanceSha256=catalog['governanceSha256'], scope=scope,
                    releaseAllowed=False, realUserMigrationAllowed=False)
    if args.run is not None:
        evidence['platform'] = args.platform
        evidence['application'] = application_runs(args.run.resolve(strict=True), args.logs.resolve(strict=True),
                                                    args.sha256, packages, args.platform, scope['held'],
                                                    catalog.get('reviewedGlosses', ()))
    with args.out.open('x', encoding='utf-8', newline='\n') as stream:
        json.dump(evidence, stream, ensure_ascii=False, indent=2, sort_keys=True)
        stream.write('\n')
    print(json.dumps(scope, ensure_ascii=False))


if __name__ == '__main__':
    main()
