"""Verify three native installed-catalog sweeps against sealed restore evidence."""

import argparse
import math
import sqlite3
from contextlib import closing
from pathlib import Path

from inventory import digest
from local_capacity_android import write
from verify_local_capacity import order_digest
from verify_local_directory import inventory, owned, read
from verify_local_directory_backup import android_environment

IDENTITY = ('bookId', 'wordId', 'studyId', 'headword')


def distribution(values):
    ordered = sorted(values)
    assert all(type(value) is int and value > 0 for value in ordered)
    return dict(count=len(ordered), p50=ordered[math.ceil(.5 * len(ordered)) - 1],
                p95=ordered[math.ceil(.95 * len(ordered)) - 1],
                p99=ordered[math.ceil(.99 * len(ordered)) - 1], max=ordered[-1])


def canonical_first_items(packages):
    first_items = {}
    for book_id, (book, package) in packages.items():
        source = owned(package, 'content.sqlite').as_uri() + '?mode=ro&immutable=1'
        with closing(sqlite3.connect(source, uri=True)) as content:
            item = content.execute('''
                SELECT b.item_id,b.entry_id,e.revision,b.ordinal,e.lemma FROM book_items b
                JOIN entries e USING(entry_id) WHERE b.book_id=? ORDER BY b.ordinal LIMIT 1
            ''', (book_id,)).fetchone()
        first_items[book_id] = (book['packageSha256'], *item)
    return first_items


def baseline_details(proof, platform, fixture_sha, first_items):
    assert proof['format'] == 'wordbook.p6.native-directory-backup.v1'
    assert proof['fixtureSha256'] == fixture_sha and proof['isolated'] is True
    assert not proof['releaseAllowed'] and not proof['realUserMigrationAllowed']
    archive = owned(Path(proof['runRoot']).resolve(strict=True), 'runtime')
    restored = owned(archive, proof['reports']['backup']['restoredDirectory'])
    assert restored.parent == owned(archive, 'artifacts')
    sealed = owned(restored, 'application.sqlite')
    database = proof['databases']['restored']
    assert sealed.stat().st_size == database['bytes'] and digest(sealed) == database['sha256']
    reopened = owned(archive, 'directory-reopen.json')
    assert digest(reopened) == proof['reports']['reopen']['reportSha256']
    report = read(reopened)
    assert (report['platform'], report['catalogSha256']) == (platform, fixture_sha)
    samples = report['details']
    assert len(samples) == len(first_items) == 967 and [item['bookId'] for item in samples] == list(first_items)
    canonical = []
    with closing(sqlite3.connect(sealed.as_uri() + '?mode=ro&immutable=1', uri=True)) as db:
        for sample in samples:
            book_id = sample['bookId']
            row = db.execute('''
                SELECT w.id,w.word,s.study_id,r.package_id,s.book_item_id,s.entry_id,r.revision,w.sort_index
                FROM v2_app_books b JOIN words w USING(wordbook_id)
                JOIN v2_app_word_refs r ON r.word_id=w.id AND r.package_id=b.package_id
                JOIN v2_study_items s ON s.local_id=w.id AND s.study_id=r.study_id
                WHERE b.book_id=? AND s.book_id=b.book_id ORDER BY w.sort_index,w.id LIMIT 1
            ''', (book_id,)).fetchone()
            assert row[:3] == (sample['wordId'], sample['headword'], sample['studyId']), book_id
            portable = (*row[3:], row[1])
            assert portable == first_items[book_id], book_id
            canonical.append((book_id, *portable))
    return [{key: item[key] for key in IDENTITY} for item in samples], order_digest(canonical)


def verify_platform(run, platform, baseline_path, fixture_sha, first_items):
    android = platform == 'android'
    proof = read(baseline_path)
    expected, canonical_sha = baseline_details(proof, platform, fixture_sha, first_items)
    assert owned(run, 'run.status').read_text().strip() == 'passed'
    report_path = owned(run, 'runtime/catalog-reader-churn.json')
    report = read(report_path)
    assert (report['platform'], report['buildMode'], report['catalogSha256']) == (
        platform, 'profile' if android else 'debug', fixture_sha)
    assert report['databaseSha256'] == proof['databases']['restored']['sha256']
    assert type(report['pid']) is int and report['pid'] > 0
    log = owned(run, 'sweep.log')
    log_text = log.read_text(encoding='utf-8-sig')
    assert 'installed catalog repeatedly opens all 967 books' in log_text
    assert ('All tests passed.' if android else 'All tests passed!') in log_text

    passes = []
    hashes = None
    rss_labels = ('beforeOpenRss', 'catalogOpenRss', 'catalogClosedRss', 'databaseClosedRss', 'processPeakRss')
    memory = {key: report[key] for key in rss_labels}
    assert all(type(value) is int and value > 0 for value in memory.values())
    assert [entry['sweep'] for entry in report['sweeps']] == [1, 2, 3]
    for entry in report['sweeps']:
        samples = entry['samples']
        assert [{key: row[key] for key in IDENTITY} for row in samples] == expected
        assert all(row['packageId'] == first_items[row['bookId']][0] for row in samples)
        fingerprints = [row['detailSha256'] for row in samples]
        assert all(len(value) == 64 and int(value, 16) >= 0 for value in fingerprints)
        if hashes is None:
            hashes = fingerprints
        assert hashes == fingerprints
        sampled_rss = [row[key] for row in samples for key in ('firstRss', 'repeatRss')]
        memory_range = distribution([entry['beforeRss'], entry['afterRss'], *sampled_rss])
        assert memory_range['max'] <= memory['processPeakRss']
        passes.append(dict(sweep=entry['sweep'], beforeRss=entry['beforeRss'], afterRss=entry['afterRss'],
                           sampledPeakRss=memory_range['max'],
                           firstMicros=distribution([row['firstMicros'] for row in samples]),
                           repeatMicros=distribution([row['repeatMicros'] for row in samples])))
    result = dict(platform=platform, buildMode=report['buildMode'], pid=report['pid'],
                  sealedDatabaseSha256=report['databaseSha256'], baselineSha256=digest(baseline_path),
                  reportSha256=digest(report_path), logSha256=digest(log), memory=memory, sweeps=passes,
                  nativeFirstWordsSha256=order_digest(expected), canonicalFirstItemsSha256=canonical_sha,
                  detailSha256=order_digest(hashes))
    if android:
        device = read(owned(run, 'device.json'))
        execution = read(owned(run, 'sweep-execution.json'))
        original = proof['androidDevice']['environment']
        assert device['readOnly'] is True and device['bootId'] != original['bootId']
        assert all(device[key] == original[key] for key in ('api', 'abi', 'avd', 'serial'))
        assert (execution['bootId'], execution['pid'], execution['sha256']) == (
            device['bootId'], report['pid'], result['reportSha256'])
        result['androidDevice'] = android_environment(run, device, ('sweep',))
    return result


def verify(root, fixture, fixture_sha, baselines):
    _, packages, scope = inventory(fixture, fixture_sha)
    first_items = canonical_first_items(packages)
    windows, android = (verify_platform(owned(root, platform), platform,
                                       owned(baselines, f'{platform}-all-package-backup.json'), fixture_sha, first_items)
                        for platform in ('windows', 'android'))
    assert windows['canonicalFirstItemsSha256'] == android['canonicalFirstItemsSha256']
    return dict(format='wordbook.p6.catalog-reader-churn.v1', fixtureSha256=fixture_sha, scope=scope,
                isolated=True, physicalAndroidDeviceTested=False, releaseAllowed=False,
                realUserMigrationAllowed=False, sweepsPerProcess=3, systemFileCacheControlled=False,
                canonicalFirstItemsSha256=windows['canonicalFirstItemsSha256'],
                windows=windows, android=android)


def main():
    if not __debug__:
        raise RuntimeError('verification requires enabled assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('run', 'catalog', 'baselines', 'out'):
        parser.add_argument(f'--{key}', type=Path, required=True)
    parser.add_argument('--sha256', required=True)
    args = parser.parse_args()
    result = verify(args.run.resolve(strict=True), args.catalog.resolve(strict=True), args.sha256,
                    args.baselines.resolve(strict=True))
    write(args.out, result)
    for platform in ('windows', 'android'):
        print(platform, result[platform]['sweeps'])


if __name__ == '__main__':
    main()
