"""Verify paired native 50k install/restart runs and their closed storage."""

import argparse
import json
import re
import sqlite3
from contextlib import closing
from pathlib import Path

from inventory import digest
from package import verify
from verify_local_capacity import hashes, order_digest, owned, read
from verify_packed_15k import inspect_database

WORD_COUNT = 50_000
SOURCE_SHA = '33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d'
PACKAGE_SHA = '8e2865f7d0fdd8e27cf43a919e9563252a25d93f667f933a5fc6593bb1e66537'


def closed_database(path):
    assert all(not path.with_name(path.name + suffix).exists()
               for suffix in ('-wal', '-shm', '-journal')), path
    return closing(sqlite3.connect(path.as_uri() + '?mode=ro&immutable=1', uri=True))


def load_fixture(raw, package):
    assert digest(raw) == SOURCE_SHA
    assert digest(package / 'manifest.json') == PACKAGE_SHA
    manifest = read(package / 'manifest.json')
    assert manifest['source']['sha256'] == SOURCE_SHA
    assert verify(package) == dict(verified=True, entries=WORD_COUNT, items=WORD_COUNT,
                                   release_allowed=False)
    source = [row['word'] for row in read(raw)['entries']]
    assert len(source) == len(set(source)) == WORD_COUNT
    with closed_database(package / 'content.sqlite') as db:
        rows = db.execute('''
            SELECT e.lemma,b.item_id,e.entry_id,e.revision,b.ordinal
            FROM book_items b JOIN entries e USING(entry_id) ORDER BY b.ordinal
        ''').fetchall()
    assert [row[0] for row in rows] == source
    assert [row[4] for row in rows] == list(range(1, WORD_COUNT + 1))
    return manifest, rows


def collect_profiles(root, mode, platform, headwords, *, resume_answers=1, build_mode='debug'):
    phases = {}
    for phase, cursor in (('install', 1), ('reopen', 1 + resume_answers)):
        report_path = owned(root, f'{mode}/real50k-{phase}.json')
        log_path = owned(root, f'{mode}-{phase}.log')
        log = log_path.read_text(encoding='utf-8-sig')
        assert 'same-source native real50k install and long-queue resume' in log
        assert ('All tests passed.' if build_mode == 'profile' else 'All tests passed!') in log
        assert not re.search(r'^SEVERE:|fatal error:|EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK', log, re.M)
        report = read(report_path)
        assert (report['buildMode'] if build_mode == 'profile'
                else report.get('buildMode', 'debug')) == build_mode
        assert (report['mode'], report['platform'], report['phase']) == (mode, platform, phase)
        assert report['sourceSha256'] == SOURCE_SHA
        assert report.get('packageSha256') == (PACKAGE_SHA if mode == 'canonical' else None)
        assert report['projectedReferences'] is (mode == 'canonical')
        assert not report.get('failure') and report['pid'] > 0
        assert report['words'] == WORD_COUNT and report['firstWords'] == headwords[:3]
        practice = report['practice']
        assert (practice['total'], practice['cursor'], practice['receipts']) == (WORD_COUNT, cursor, cursor)
        warm = report['warm']
        assert set(warm) == {'first60Cached', 'random60', 'distinctDetail', 'wordSearch'}
        assert all(stats['count'] == 25 for stats in warm.values())
        metrics = report['measurements']
        elapsed = metrics['elapsedMicros']
        assert elapsed['answerAndNextQuestion'] > 0
        assert elapsed['launchFirstQuestion' if phase == 'install' else 'resumeFirstQuestion'] > 0
        assert ('importWordbook' in elapsed) is (phase == 'install')
        phases[phase] = dict(pid=report['pid'], bookId=report['bookId'], practice=practice,
                             warm=warm, elapsedMicros=elapsed,
                             reportSha256=digest(report_path), logSha256=digest(log_path))
        if phase == 'install':
            peak = metrics['sampledRssPeak']['importWordbook']
            start = metrics['rssStart']['importWordbook']
            assert peak >= max(start, metrics['rssEnd']['importWordbook']) and start > 0
            phases[phase]['importIncrementalRssBytes'] = peak - start
    install, reopen = phases['install'], phases['reopen']
    assert install['pid'] != reopen['pid'] and install['bookId'] == reopen['bookId']
    assert install['practice']['sessionId'] == reopen['practice']['sessionId']
    return phases


def check_closed_practice(path, profile, expected, manifest, *, cursor=2):
    session = profile['practice']['sessionId']
    book_id = profile['bookId']
    headwords = [row[0] for row in expected]
    with closed_database(path) as db:
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
        assert not db.execute('PRAGMA foreign_key_check').fetchall()
        assert db.execute('SELECT session_id,total,cursor,remembered FROM practice_sessions').fetchall() == [
            (session, WORD_COUNT, cursor, cursor)]
        words = db.execute('SELECT id,word FROM words WHERE wordbook_id=? ORDER BY sort_index,id',
                           (book_id,)).fetchall()
        assert [word for _, word in words] == headwords
        queue = db.execute('SELECT question_index,word_id FROM practice_session_queue '
                           'WHERE session_id=? ORDER BY question_index', (session,)).fetchall()
        assert queue == [(position, word_id) for position, (word_id, _) in enumerate(words)]
        queue_json = db.execute('SELECT queue_json FROM practice_sessions WHERE session_id=?',
                                (session,)).fetchone()[0]
        assert json.loads(queue_json) == [word_id for word_id, _ in words]

        receipts = db.execute('SELECT session_id,question_index,payload FROM practice_answer_receipts '
                              'ORDER BY question_index').fetchall()
        assert [(owner, index) for owner, index, _ in receipts] == [
            (session, index) for index in range(cursor)]
        snapshot = (db.execute('SELECT snapshot_id FROM v2_practice_session_content WHERE session_id=?',
                               (session,)).fetchone()[0] if manifest is not None else None)
        for _, index, payload in receipts:
            answer = json.loads(payload)
            assert (answer['entry']['id'], answer['entry']['word']) == words[index]
            assert answer['remembered'] is True
            if manifest is not None:
                ref = answer['contentReference']
                _, item_id, entry_id, revision, _ = expected[index]
                assert (ref['package_id'], ref['book_id'], ref['book_item_id'],
                        ref['entry_id'], ref['revision'], ref['study_id']) == (
                    PACKAGE_SHA, manifest['book']['book_id'], item_id, entry_id,
                    revision, answer['entry']['entryUid'])
                assert answer['contentSnapshotId'] == snapshot
            else:
                assert answer.get('contentReference') is None
        events = db.execute('SELECT word_id,event_kind FROM word_memory_events ORDER BY id').fetchall()
        assert events == [(word_id, 'remembered') for word_id, _ in words[:cursor]]
        return dict(words=len(words), queue=len(queue), receipts=len(receipts), events=len(events),
                    headwordOrderSha256=order_digest(headwords), receiptHeadwords=headwords[:cursor],
                    applicationSha256=digest(path), integrity='ok', foreignKeyErrors=0,
                    pageSize=db.execute('PRAGMA page_size').fetchone()[0],
                    freePages=db.execute('PRAGMA freelist_count').fetchone()[0])


def inspect_run(root, platform, source_package, manifest, expected, mode, *,
                resume_answers=1, build_mode='debug'):
    phases = collect_profiles(root, mode, platform, [row[0] for row in expected],
                              resume_answers=resume_answers, build_mode=build_mode)
    database = owned(root, f'{mode}/support/vocabulary.db')
    summary = check_closed_practice(database, phases['reopen'], expected,
                                    manifest if mode == 'canonical' else None, cursor=1 + resume_answers)
    parts = {'applicationDatabase': database.stat().st_size}
    if mode == 'canonical':
        book = manifest['book']['book_id']
        installed = owned(root, f'{mode}/content/versions/{book}/{PACKAGE_SHA}')
        assert hashes(installed) == hashes(source_package)
        selector = owned(root, f'{mode}/lexicon-runtime.sqlite')
        with closed_database(selector) as db:
            assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
            assert not db.execute('PRAGMA foreign_key_check').fetchall()
            selection = db.execute('SELECT generation,database_path,content_root '
                                   'FROM runtime_selections').fetchall()
            assert [(generation, path.replace('\\', '/'), content)
                    for generation, path, content in selection] == [(1, 'support/vocabulary.db', 'content')]
        parts.update(runtimeSelection=selector.stat().st_size,
                     contentSqlite=(installed / 'content.sqlite').stat().st_size,
                     contentManifest=(installed / 'manifest.json').stat().st_size,
                     contentGzip=sum(file.stat().st_size for file in installed.glob('*.gz')))
        assert sum(parts.values()) == database.stat().st_size + selector.stat().st_size + sum(
            file.stat().st_size for file in installed.iterdir())
        reference = inspect_database(database, manifest, PACKAGE_SHA, expected,
                                     phases['reopen']['practice']['sessionId'], projected=True,
                                     cursor=1 + resume_answers)
        summary.update(catalogVersion=reference['catalogVersion'],
                       projectionRows=reference['words'],
                       orderedItemIdentitySha256=reference['orderedItemIdentitySha256'])
    return dict(phases=phases, closedDatabase=summary, storageBytes=parts,
                persistedBytes=sum(parts.values()))


def main():
    if not __debug__:
        raise RuntimeError('run verification with Python assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    for argument in ('source', 'package', 'run', 'out'):
        parser.add_argument(f'--{argument}', type=Path, required=True)
    parser.add_argument('--platform', choices=('windows', 'android'), required=True)
    args = parser.parse_args()
    source, package, root = (path.resolve(strict=True) for path in (args.source, args.package, args.run))
    manifest, expected = load_fixture(source, package)
    models = {mode: inspect_run(root, args.platform, package, manifest, expected, mode)
              for mode in ('legacy', 'canonical')}
    assert len({phase['pid'] for run in models.values() for phase in run['phases'].values()}) == 4
    legacy, canonical = (models[mode]['persistedBytes'] for mode in ('legacy', 'canonical'))
    maximum = legacy * 3 // 5
    report = dict(format='wordbook.projected-real50k.native.v1', platform=args.platform,
                  sourceSha256=SOURCE_SHA, packageSha256=PACKAGE_SHA,
                  isolated=True, releaseAllowed=False, realUserMigrationAllowed=False,
                  packageFiles=hashes(package), models=models,
                  comparison=dict(fortyPercentMaximum=maximum, gatePassed=canonical <= maximum,
                                  gapBytes=canonical - maximum, reductionPercent=100 * (1 - canonical / legacy)))
    with args.out.open('x', encoding='utf-8', newline='\n') as stream:
        json.dump(report, stream, ensure_ascii=False, indent=2, sort_keys=True)
        stream.write('\n')
    print(json.dumps(report['comparison']))


if __name__ == '__main__':
    main()
