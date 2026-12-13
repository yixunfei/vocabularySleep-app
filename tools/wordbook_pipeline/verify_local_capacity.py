"""Independently verify the closed databases from a local capacity run."""

import argparse
import hashlib
import json
import math
import re
import sqlite3
import unicodedata
import uuid
from contextlib import closing
from pathlib import Path

from inventory import digest

REVIEWED_ENGLISH = 'en_zh_15000_wordbook'
REVIEWED_GREEK = '中文-希腊语_12000'


def read(path):
    return json.loads(path.read_bytes())


def owned(root, name):
    path = (root / name).resolve(strict=True)
    if not path.is_relative_to(root) or path == root:
        raise ValueError(f'path outside verified directory: {name}')
    return path


def hashes(folder):
    return {file.name: digest(file) for file in folder.iterdir()}


def order_digest(words):
    return hashlib.sha256(json.dumps(words, ensure_ascii=False,
                                     separators=(',', ':')).encode()).hexdigest()


def source_headword(entry):
    lemma = entry.get('lemma', entry.get('word'))
    return (lemma['text'] if isinstance(lemma, dict) else lemma).strip()


def eligible_books(manifest):
    books = manifest['books']
    names = {row['name'] for row in books}
    reviewed = {REVIEWED_ENGLISH, REVIEWED_GREEK}
    held = {row['name'] for row in books if 'holdReasons' in row}
    if (manifest['format'] != 'wordbook.local-capacity.v1' or manifest['releaseAllowed'] is not False
            or len(books) != 32 or len(names) != 32 or len({row['bookId'] for row in books}) != 32
            or not reviewed <= names or held not in (set(), reviewed)):
        raise ValueError('unexpected 32-book capacity scope')
    rows = [row for row in books if 'package' in row]
    if ({row['name'] for row in rows} != names - held or
            any(row['items'] != (15000 if row['name'] == REVIEWED_ENGLISH else 12000)
                or row['entries'] != row['items'] for row in rows)):
        raise ValueError('unexpected capacity book or occurrence count')
    return rows


def load_inputs(fixture):
    root = fixture.parent
    manifest = read(fixture)
    rows = eligible_books(manifest)
    inputs = {}
    for row in rows:
        raw = owned(root, row['source'])
        package = owned(root, row['package'])
        assert digest(raw) == row['sourceSha256']
        assert digest(package / 'manifest.json') == row['packageSha256']
        assert sum(file.stat().st_size for file in package.iterdir()) == row['packageBytes']
        words = [source_headword(entry) for entry in read(raw)['entries']]
        with closing(sqlite3.connect((package/'content.sqlite').as_uri()+'?mode=ro', uri=True)) as db:
            identities = db.execute('''
              SELECT e.lemma,b.item_id,e.entry_id,e.revision FROM book_items b
              JOIN entries e USING(entry_id) ORDER BY b.ordinal
            ''').fetchall()
        normalized = [row[0] for row in identities]
        assert normalized == [unicodedata.normalize('NFC', word) for word in words], row['name']
        assert len(words) == len(normalized) == row['items']
        inputs[row['bookId']] = dict(row=row, words=words, normalized=normalized, files=hashes(package),
                                     referenceOrderSha256=order_digest(identities))
    return manifest, inputs


def check_library_db(path, mode, proof, inputs):
    assert all(not Path(str(path)+suffix).exists() for suffix in ('-wal', '-shm', '-journal')), path
    canonical = mode == 'canonical'
    projected = proof.get('projectedReferences', False)
    layout_version = None
    with closing(sqlite3.connect(path.as_uri()+'?mode=ro&immutable=1', uri=True)) as db:
        db.execute('pragma cache_size=-262144')
        db.execute('pragma mmap_size=1073741824')
        assert db.execute('pragma integrity_check').fetchall() == [('ok',)], path
        assert db.execute('pragma foreign_key_check').fetchall() == [], path
        if canonical:
            layout_version = db.execute('SELECT version FROM v2_app_catalog_meta').fetchone()[0]
            assert layout_version == (3 if projected else 2), path
        assert dict(db.execute("SELECT id,name FROM wordbooks WHERE path NOT LIKE 'builtin:%'")) == {
            book['nativeWordbookId']: inputs[book['bookId']]['row']['name'] for book in proof['books']}
        for book in proof['books']:
            source = inputs[book['bookId']]
            book_id = book['nativeWordbookId']
            expected = source['normalized'] if canonical else source['words']
            actual = [word for word, in db.execute('''
              SELECT word FROM words WHERE wordbook_id=? ORDER BY sort_index,id
            ''', (book_id,))]
            assert actual == expected, (mode, book['name'])
            if canonical:
                active = db.execute('SELECT book_id,package_id,generation FROM v2_app_books WHERE wordbook_id=?',
                                    (book_id,)).fetchone()
                assert active == (book['bookId'], source['row']['packageSha256'], 1), book['name']
                references = db.execute('''
                  SELECT w.word,s.book_item_id,s.entry_id,r.revision FROM v2_app_word_refs r
                  JOIN words w ON r.word_id=w.id JOIN v2_study_items s ON r.study_id=s.study_id
                  WHERE w.wordbook_id=? AND r.package_id=? AND s.local_id=w.id AND s.book_id=?
                  ORDER BY w.sort_index,w.id
                ''', (book_id, source['row']['packageSha256'], book['bookId'])).fetchall()
                assert order_digest(references) == source['referenceOrderSha256'], book['name']
                if projected:
                    assert db.execute('''SELECT count(*) FROM words
                      WHERE wordbook_id=? AND source_payload_json IS NOT NULL''', (book_id,)).fetchone() == (0,)
        session = proof['practice']['sessionId']
        assert db.execute('SELECT session_id,total,cursor FROM practice_sessions').fetchall() == [(session, 12000, 2)]
        positions = ('SELECT word_id,question_index FROM v2_practice_content_items' if canonical else
                     'SELECT word_id,question_index FROM practice_session_queue WHERE session_id=?')
        args = () if canonical else (session,)
        actual_queue = [word for word, in db.execute(f'''
          SELECT w.word FROM ({positions}) q JOIN words w ON q.word_id=w.id ORDER BY q.question_index
        ''', args)]
        practice = next(b for b in proof['books'] if b['nativeWordbookId']==proof['practiceBookId'])
        source = inputs[practice['bookId']]
        assert actual_queue == source['normalized' if canonical else 'words']
        assert db.execute('SELECT session_id,question_index FROM practice_answer_receipts ORDER BY question_index'
                          ).fetchall() == [(session, 0), (session, 1)]
        assert db.execute('SELECT count(*) FROM word_memory_events').fetchone() == (2,)
        detail_indexes = [name for name, in db.execute('''
          SELECT name FROM sqlite_schema WHERE type='index' AND tbl_name='words'
          AND name IN ('idx_words_search_details', 'idx_words_search_details_compact') ORDER BY name
        ''')]
        meaning_index = db.execute('''
          SELECT 1 FROM sqlite_schema WHERE type='index' AND tbl_name='words'
          AND name='idx_words_search_meaning'
        ''').fetchone() is not None
        return dict(sha256=digest(path), bytes=path.stat().st_size, integrity='ok',
                    foreignKeyErrors=0, books=len(inputs), words=sum(len(s['words']) for s in inputs.values()),
                    catalogVersion=layout_version, queue=len(actual_queue), receipts=2,
                    queueOrderSha256=order_digest(actual_queue),
                    pageSize=db.execute('pragma page_size').fetchone()[0],
                    freePages=db.execute('pragma freelist_count').fetchone()[0],
                    detailSearchIndexes=detail_indexes, meaningSearchIndex=meaning_index)


def read_phase(directory, mode, phase, fixture_sha, platform, book_count):
    log = directory / f'{phase}.log'
    raw = directory / f'local-capacity-{phase}.json'
    text = log.read_text(encoding='utf-8')
    test = 'local 32-book scope installs eligible books and resumes in a fresh process'
    assert test in text
    assert not any(hint in text for hint in ('fatal error:', 'Warning: A call to tap()',
                                            'Some tests failed.', 'EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK'))
    result = read(raw)
    assert (result['mode'], result['phase'], result['platform']) == (mode, phase, platform)
    assert result['fixtureSha256'] == fixture_sha and not result.get('failure')
    native_result = None
    if 'All tests passed!' not in text:
        assert platform == 'android', log
        native_result = directory/f'{phase}-native-case.json'
        case = read(native_result)
        assert case['format'] == 'wordbook.android-flutter-case-recovery.v1'
        assert case['hostReporterComplete'] is False
        assert (case['pid'], case['mode'], case['phase']) == (result['pid'], mode, phase)
        assert case['reportSha256'] == digest(raw) and case['logSha256'] == digest(log)
        assert case['caseCount'] == 1
        assert [(row['test'], row['value']) for row in case['caseResults']] == [(test, 'success')]
        if case['method'] == 'flutter-host-finalizer-temp-path':
            passed = re.search(r'^\d+:\d+ \+1: \(tearDownAll\)$', text, re.MULTILINE)
            failed = re.findall(r'^\d+:\d+ \+\d+ -\d+:[^\n]+', text, re.MULTILINE)
            finalizer = text.find('unhandled error during finalization of test:')
            assert passed and passed.end() < finalizer
            assert len(failed) == 1 and '+1 -1: loading ' in failed[0] and failed[0].endswith('[E]')
            assert re.search(r'^PathNotFoundException: Deletion failed, path = .*flutter_test_listener\.[0-9a-f]+',
                             text[finalizer:], re.MULTILINE)
            assert 'FlutterPlatform._createListenerDart.<fn>' in text[finalizer:]
        else:
            assert case['method'] == 'dart-vm-integration-test-binding'
    timings = result['measurements']['elapsedMicros']
    assert all(value > 0 for value in timings.values())

    def p95(prefix):
        samples = sorted(value for key, value in timings.items() if key.startswith(prefix + ':'))
        assert len(samples) == book_count
        return samples[math.ceil(0.95 * len(samples)) - 1]

    phase_report = dict(pid=result['pid'], logSha256=digest(log), reportSha256=digest(raw),
                        practice=result['practice'], mountUs=timings['mountAndInitialize'],
                        crossBookP95Us={key: p95(key) for key in ('openBook', 'pages', 'search', 'detail')},
                        practiceUs={key: timings.get(key) for key in ('launchFirstQuestion',
                                    'resumeFirstQuestion', 'answerAndNextQuestion')})
    if native_result is not None:
        phase_report['hostReporterComplete'] = False
        phase_report['nativeCaseSha256'] = digest(native_result)
        phase_report['nativeResultMethod'] = case['method']
    if phase == 'install':
        install_times = {k[8:]: v for k, v in timings.items() if k.startswith('install:')}
        peak = result['measurements']['sampledRssPeak']
        start = result['measurements']['rssStart']['install:'+result['books'][0]['bookId']]
        phase_report.update(installUs=sum(install_times.values()), installPerBookUs=install_times,
                            installSampledStartRss=start,
                            installSampledPeakRss=max(peak['install:'+k] for k in install_times))
        progress = directory / 'local-capacity-import.jsonl'
        imports = [json.loads(line) for line in progress.read_text(encoding='utf-8').splitlines()]
        assert [(row['bookId'], row['elapsedMicros']) for row in imports] == [
            (book['bookId'], install_times[book['bookId']]) for book in result['books']]
        phase_report['installProgressSha256'] = digest(progress)
    return result, phase_report


def check_matching_fixtures(manifest, inputs, legacy_manifest, legacy_inputs):
    def logical_books(source):
        return [{key: value for key, value in book.items()
                 if key not in ('packageSha256', 'packageBytes')} for book in source['books']]

    assert manifest['governanceSha256'] == legacy_manifest['governanceSha256']
    assert logical_books(manifest) == logical_books(legacy_manifest)
    for book_id, source in inputs.items():
        previous = legacy_inputs[book_id]
        assert source['words'] == previous['words'] and source['normalized'] == previous['normalized']
        assert {name: sha for name, sha in source['files'].items() if name.endswith('.jsonl.gz')} == {
            name: sha for name, sha in previous['files'].items() if name.endswith('.jsonl.gz')}


def verify(fixture, run, output, platform='windows', *, legacy_run=None, legacy_fixture=None):
    if not __debug__:
        raise RuntimeError('integrity verification requires enabled assertions')
    root = run.resolve(strict=True)
    legacy_root = root if legacy_run is None else legacy_run.resolve(strict=True)
    fixture = fixture.resolve(strict=True)
    fixture_sha = digest(fixture)
    manifest, inputs = load_inputs(fixture)
    legacy_fixture_sha = fixture_sha
    if legacy_fixture is not None:
        if legacy_run is None:
            raise ValueError('a separate legacy fixture requires an explicit legacy run')
        legacy_fixture = legacy_fixture.resolve(strict=True)
        legacy_fixture_sha = digest(legacy_fixture)
        check_matching_fixtures(manifest, inputs, *load_inputs(legacy_fixture))
    book_count = len(inputs)
    print(f'Verified {book_count} same-source package inputs.', flush=True)
    reports, pids = {}, set()
    for mode in ('legacy', 'canonical'):
        directory = owned(legacy_root if mode == 'legacy' else root, mode)
        phase_fixture_sha = legacy_fixture_sha if mode == 'legacy' else fixture_sha
        install, first = read_phase(directory, mode, 'install', phase_fixture_sha, platform, book_count)
        reopen, second = read_phase(directory, mode, 'reopen', phase_fixture_sha, platform, book_count)
        pid_scope = platform
        boot_id = None
        assert install['pid'] != reopen['pid']
        assert install['books'] == reopen['books'] and len(reopen['books']) == book_count
        assert install.get('projectedReferences', False) == reopen.get('projectedReferences', False)
        if book_count == len(manifest['books']):
            details = reopen['reviewedDetails']
            assert details == install['reviewedDetails'] and set(details) == {REVIEWED_ENGLISH, REVIEWED_GREEK}
            assert (details[REVIEWED_ENGLISH]['headword'], details[REVIEWED_ENGLISH]['position']) == ('a', 0)
            assert '不定冠詞' in details[REVIEWED_ENGLISH]['meaning']
            assert (details[REVIEWED_GREEK]['headword'], details[REVIEWED_GREEK]['position']) == ('τοστ', 10530)
            assert '烤三明治（通常夹奶酪和火腿）' in details[REVIEWED_GREEK]['meaning']
            second['reviewedDetails'] = details
        assert set(inputs) == {book['bookId'] for book in reopen['books']}
        assert install['practice']['sessionId'] == reopen['practice']['sessionId']
        assert (install['practice']['cursor'], reopen['practice']['cursor']) == (1, 2)
        storage = check_library_db(owned(directory, 'support/vocabulary.db'), mode, reopen, inputs)
        print(f'Verified closed {mode} application database.', flush=True)
        backup = reopen['backup']
        backup_path = owned(directory, backup['database'])
        snapshot = check_library_db(backup_path, mode, reopen, inputs)
        assert snapshot['catalogVersion'] == storage['catalogVersion']
        assert snapshot['detailSearchIndexes'] == storage['detailSearchIndexes']
        assert snapshot['meaningSearchIndex'] == storage['meaningSearchIndex']
        print(f'Verified {mode} backup database.', flush=True)
        assert backup['bytes'] == sum(backup['fileBytes'].values())
        for file, size in backup['fileBytes'].items():
            assert owned(directory, file).stat().st_size == size
        parts = {'applicationDatabase': storage['bytes']}
        if mode == 'canonical':
            selection = owned(directory, 'lexicon-runtime.sqlite')
            parts['runtimeSelection'] = selection.stat().st_size
            content_root = owned(directory, 'content')
            parts['content'] = sum(file.stat().st_size for file in content_root.rglob('*') if file.is_file())
            assert parts['content'] == sum(source['row']['packageBytes'] for source in inputs.values())
            for identity, source in inputs.items():
                relative = f"content/versions/{identity}/{source['row']['packageSha256']}"
                assert hashes(owned(directory, relative)) == source['files']
                assert hashes(owned(backup_path.parent, relative)) == source['files']
            assert read(backup_path.parent/'manifest.json')['database']['sha256'] == snapshot['sha256']
        else:
            assert len(backup['fileBytes']) == 1
        if platform == 'android':
            device = read(directory/'android-extraction.json')
            assert device['mode'] == mode and device['fixtureSha256'] == phase_fixture_sha
            safety = device['startupSafetyBackups']
            boot_id = device.get('bootId')
            if boot_id is not None:
                pid_scope = str(uuid.UUID(boot_id))
            if book_count == len(manifest['books']):
                assert boot_id is not None
        else:
            safety = [dict(name=file.name, bytes=file.stat().st_size) for file in
                      sorted((directory/'support'/'backups').glob('vocabulary_before_practice_ledger_*.db'))]
        reports[mode] = dict(install=first, reopen=second, storage=storage, persistedParts=parts,
                             persistedBytes=sum(parts.values()), backup=snapshot, backupBytes=backup['bytes'],
                             backupUs=reopen['measurements']['elapsedMicros']['backupAfterSecondAnswer'],
                             liveWalBeforeBackup=backup['liveDatabaseFiles']['database-wal'],
                             retainedStartupSafetyBackups=safety)
        if platform == 'android' and boot_id is not None:
            reports[mode]['deviceBootId'] = boot_id
        pids.update((pid_scope, phase['pid']) for phase in (install, reopen))
    assert len(pids) == 4
    baseline = reports['legacy']['persistedBytes']
    measured = reports['canonical']['persistedBytes']
    maximum = baseline * 3 // 5
    result = dict(format=f'wordbook.local-capacity.{platform}.v1', physicalAndroidDevice=False,
                  fixtureSha256=fixture_sha, governanceSha256=manifest['governanceSha256'],
                  legacyFixtureSha256=legacy_fixture_sha,
                  legacyRunReused=legacy_root != root,
                  releaseAllowed=False, realUserMigrationAllowed=False, scopeBooks=len(manifest['books']),
                  installedBooks=book_count,
                  heldBooks=[row['name'] for row in manifest['books'] if 'holdReasons' in row],
                  persistentCapacity=dict(requiredReductionPercent=40, maximumBytes=maximum,
                                          reductionPercent=round((1 - measured / baseline) * 100, 4),
                                          passed=measured <= maximum),
                  models=reports, bookOrderProof=[dict(row=source['row'],
                        legacyHeadwordsSha256=order_digest(source['words']),
                        canonicalHeadwordsSha256=order_digest(source['normalized']),
                        referenceOrderSha256=source['referenceOrderSha256']) for source in inputs.values()])
    with output.open('x', encoding='utf-8', newline='\n') as stream:
        stream.write(json.dumps(result, ensure_ascii=False, indent=2, sort_keys=True)+'\n')
    print(json.dumps({model: dict(persistedBytes=r['persistedBytes'], backupBytes=r['backupBytes'],
                                   installUs=r['install']['installUs']) for model, r in reports.items()}))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--fixture', type=Path, required=True)
    parser.add_argument('--run', type=Path, required=True)
    parser.add_argument('--legacy-run', type=Path,
                        help='Run root of an archived legacy baseline on the same platform')
    parser.add_argument('--legacy-fixture', type=Path,
                        help='Original fixture for the legacy run when only package layout differs')
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--platform', choices=('windows', 'android'), default='windows')
    args = parser.parse_args()
    verify(args.fixture, args.run, args.out, args.platform,
           legacy_run=args.legacy_run, legacy_fixture=args.legacy_fixture)


if __name__ == '__main__':
    main()
