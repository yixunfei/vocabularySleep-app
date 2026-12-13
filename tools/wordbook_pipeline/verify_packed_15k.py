"""Read back a native packed 15k install, restart, and portable backup."""

import argparse
import json
import sqlite3
from contextlib import closing
from hashlib import sha256
from pathlib import Path

from inventory import digest
from package import verify
from verify_local_capacity import hashes, order_digest, owned, read


def fixture(package, original, package_sha):
    assert digest(package / 'manifest.json') == package_sha
    assert verify(package) == dict(verified=True, entries=15000, items=15000, release_allowed=False)
    manifest = read(package / 'manifest.json')
    baseline = read(original / 'manifest.json')
    assert manifest['sqlite_row_codec'] == 'zlib-v1'
    assert {k: v for k, v in manifest.items() if k not in ('files', 'sqlite_row_codec')} == {
        k: v for k, v in baseline.items() if k != 'files'}
    original_payloads = hashes(original)
    payloads = hashes(package)
    assert payloads.keys() == original_payloads.keys() and len(payloads) == 14
    assert all(payloads[name] == original_payloads[name] for name in payloads if name.endswith('.jsonl.gz'))
    with closing(sqlite3.connect((package / 'content.sqlite').as_uri() + '?mode=ro&immutable=1', uri=True)) as db:
        assert db.execute('PRAGMA page_size').fetchone() == (32768,)
        assert db.execute("SELECT count(*) FROM entries WHERE typeof(detail)='blob'").fetchone()[0] > 0
        rows = db.execute('''
            SELECT e.lemma,b.item_id,e.entry_id,e.revision,b.ordinal
            FROM book_items b JOIN entries e USING(entry_id) ORDER BY b.ordinal
        ''').fetchall()
    assert len(rows) == 15000
    return manifest, payloads, rows


def inspect_database(path, manifest, package_sha, expected, session, projected, *, cursor=2):
    for suffix in ('-wal', '-shm', '-journal'):
        assert not Path(str(path) + suffix).exists()
    with closing(sqlite3.connect(path.as_uri() + '?mode=ro&immutable=1', uri=True)) as db:
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
        assert not db.execute('PRAGMA foreign_key_check').fetchall()
        version = db.execute('SELECT version FROM v2_app_catalog_meta').fetchone()[0]
        assert version == (3 if projected else 2)
        book_id, native_id, installed, generation = db.execute(
            'SELECT book_id,wordbook_id,package_id,generation FROM v2_app_books').fetchone()
        assert (book_id, installed, generation) == (manifest['book']['book_id'], package_sha, 1)
        rows = db.execute('''
            SELECT w.word,s.book_item_id,s.entry_id,r.revision,w.sort_index,w.id,r.study_id
            FROM words w JOIN v2_app_word_refs r ON r.word_id=w.id
            JOIN v2_study_items s ON s.local_id=w.id AND s.study_id=r.study_id
            WHERE w.wordbook_id=? AND s.book_id=? AND r.package_id=? ORDER BY w.sort_index,w.id
        ''', (native_id, book_id, package_sha)).fetchall()
        assert [row[:5] for row in rows] == expected
        if projected:
            verify_projected_payloads(db, rows, manifest, package_sha)
        if session is None:
            assert cursor == 0
            # The practice writer creates its tables lazily. A loaded homepage
            # must leave this state empty whether the tables exist or not.
            tables = {row[0] for row in db.execute("SELECT name FROM sqlite_schema WHERE type='table'")}
            for name in ('practice_sessions', 'practice_answer_receipts'):
                if name in tables:
                    assert db.execute(f'SELECT count(*) FROM {name}').fetchone() == (0,)
            expected_queue = []
        else:
            assert db.execute('SELECT session_id,total,cursor FROM practice_sessions').fetchall() == [
                (session, len(expected), cursor)]
            assert db.execute('SELECT session_id,question_index FROM practice_answer_receipts ORDER BY question_index'
                              ).fetchall() == [(session, index) for index in range(cursor)]
            expected_queue = [(index, row[5], row[6], package_sha, row[3], row[4])
                              for index, row in enumerate(rows)]
        queue = db.execute('''
            SELECT question_index,word_id,study_id,package_id,revision,ordinal
            FROM v2_practice_content_items ORDER BY question_index
        ''').fetchall()
        assert queue == expected_queue
        assert db.execute('SELECT count(*) FROM word_memory_events').fetchone() == (cursor,)
    return dict(sha256=digest(path), bytes=path.stat().st_size, integrity='ok', catalogVersion=version,
                foreignKeyErrors=0, words=len(rows), queue=len(queue), receipts=cursor, events=cursor,
                headwordOrderSha256=sha256(''.join(row[0] + '\n' for row in rows).encode('utf-8')).hexdigest(),
                orderedItemIdentitySha256=order_digest(expected))


def verify_projected_payloads(db, rows, manifest, package_sha):
    payloads = db.execute('''
        SELECT v.word_id,v.payload,w.source_payload_json FROM v2_app_reference_payload v
        JOIN words w ON w.id=v.word_id ORDER BY w.sort_index,w.id
    ''').fetchall()
    assert len(payloads) == len(rows)
    for row, (word_id, payload, stored) in zip(rows, payloads, strict=True):
        assert row[5] == word_id and stored is None
        assert json.loads(payload) == dict(
            schema='lexicon.ref.v2', package_id=package_sha, study_id=row[6],
            book_id=manifest['book']['book_id'], book_item_id=row[1], entry_id=row[2],
            revision=row[3], overlay_revision=None,
            gloss_language=manifest['book']['gloss_language'],
        )


def profiles(root, logs, platform, source_sha, package_sha, projected):
    reports = {}
    for phase, cursor in (('install', 1), ('reopen', 2)):
        path = owned(root, f'bundled15k-{phase}.json')
        log = owned(logs, f'{phase}.log')
        text = log.read_text(encoding='utf-8', errors='replace')
        assert 'same-source native bundled15k install and long-queue resume' in text and 'All tests passed!' in text
        assert 'EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK' not in text and 'fatal error:' not in text
        report = read(path)
        assert not report.get('failure') and (report['words'], report['mode']) == (15000, 'canonical')
        assert report.get('projectedReferences', False) is projected
        assert (report['phase'], report['platform'], report['sourceSha256'], report['packageSha256']) == (
            phase, platform, source_sha, package_sha)
        practice = report['practice']
        assert (practice['total'], practice['cursor'], practice['receipts']) == (15000, cursor, cursor)
        measurement = report['measurements']
        report_summary = dict(pid=report['pid'], practice=practice, warm=report['warm'],
                              logSha256=digest(log), reportSha256=digest(path),
                              elapsedMicros=measurement['elapsedMicros'])
        if phase == 'install':
            report_summary['importIncrementalRssBytes'] = (
                measurement['sampledRssPeak']['importWordbook'] - measurement['rssStart']['importWordbook'])
        reports[phase] = report_summary
    assert reports['install']['pid'] != reports['reopen']['pid']
    assert reports['install']['practice']['sessionId'] == reports['reopen']['practice']['sessionId']
    return reports, report['backup']


def main():
    if not __debug__:
        raise RuntimeError('run verification with Python assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    for argument in ('package', 'original-package', 'run', 'logs', 'baseline-evidence', 'out'):
        parser.add_argument(f'--{argument}', type=Path, required=True)
    parser.add_argument('--sha256', required=True)
    parser.add_argument('--platform', choices=('windows', 'android'), required=True)
    parser.add_argument('--projected-references', action='store_true')
    args = parser.parse_args()
    package, original, root, logs = (p.resolve(strict=True) for p in
                                     (args.package, args.original_package, args.run, args.logs))
    manifest, payloads, expected = fixture(package, original, args.sha256)
    source_sha = manifest['source']['sha256']
    reports, backup = profiles(root, logs, args.platform, source_sha, args.sha256, args.projected_references)
    session = reports['reopen']['practice']['sessionId']
    backup_path = owned(root, backup['database'].replace('\\', '/'))
    snapshots = {key: inspect_database(path, manifest, args.sha256, expected, session, args.projected_references)
                 for key, path in (
        ('closedDatabase', owned(root, 'support/vocabulary.db')), ('backupDatabase', backup_path))}
    relative_package = f"content/versions/{manifest['book']['book_id']}/{args.sha256}"
    assert hashes(owned(root, relative_package)) == hashes(owned(backup_path.parent, relative_package)) == payloads
    assert read(backup_path.parent / 'manifest.json')['database']['sha256'] == snapshots['backupDatabase']['sha256']
    assert backup['bytes'] == sum(backup['fileBytes'].values())
    assert all(owned(root, name.replace('\\', '/')).stat().st_size == size for name, size in backup['fileBytes'].items())
    content = sum(file.stat().st_size for file in package.iterdir())
    selector = owned(root, 'lexicon-runtime.sqlite').stat().st_size
    installed = snapshots['closedDatabase']['bytes'] + content + selector
    baseline = read(args.baseline_evidence)['platforms']['windows' if args.platform == 'windows' else 'androidEmulator']
    old = baseline['models']['legacy']['storage']['total']
    assert snapshots['closedDatabase']['headwordOrderSha256'] == baseline['headwordOrderSha256']
    limit = old * 3 // 5
    summary = dict(format='wordbook.packed15k.native.v1', platform=args.platform, sourceSha256=source_sha,
                   packageSha256=args.sha256, packageFiles=payloads, isolated=True,
                   projectedReferences=args.projected_references,
                   realUserMigrationAllowed=False, releaseAllowed=False,
                   profiles=reports, snapshots=snapshots, legacyBytes=old, installedBytes=installed,
                   packageBytes=content, runtimeSelectionBytes=selector, backupBytes=backup['bytes'],
                   fortyPercentMaximum=limit, gapBytes=installed-limit, gatePassed=installed <= limit,
                   reductionPercent=100 * (1 - installed / old))
    with args.out.open('x', encoding='utf-8', newline='\n') as stream:
        json.dump(summary, stream, ensure_ascii=False, indent=2, sort_keys=True)
        stream.write('\n')
    print(json.dumps({key: summary[key] for key in ('installedBytes', 'reductionPercent', 'gapBytes')}))


if __name__ == '__main__':
    main()
