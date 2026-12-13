"""Verify all native first/last directory reads against their pinned SQLite packages."""

import argparse
import hashlib
import json
import math
import sqlite3
from contextlib import closing
from pathlib import Path

from inventory import digest
from local_capacity_android import write
from verify_local_capacity import order_digest
from verify_local_directory import inventory, owned, read


def samples(root, platform, mode, catalog_sha, log, packages):
    report = owned(root, 'directory-opens.json')
    rows = owned(root, 'directory-opens.jsonl')
    meta = read(report)
    assert (meta['platform'], meta['buildMode'], meta['catalogSha256']) == (platform, mode, catalog_sha)
    assert len(packages) == meta['booksOpened'] == 967 and meta['categories'] == 19
    assert type(meta['pid']) is int and meta['pid'] > 0
    assert 0 < meta['metadataMicros'] < meta['catalogToLastCloseMicros']
    text = log.read_text(encoding='utf-8-sig')
    assert 'native workers open every package in the pinned 967-book directory' in text
    assert ('All tests passed.' if platform == 'android' else 'All tests passed!') in text
    assert 'EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK' not in text
    results = [json.loads(line) for line in rows.read_text(encoding='utf-8').splitlines()]
    assert [row['bookId'] for row in results] == list(packages)
    stats = {}
    for name in ('firstOpenMicros', 'repeatDetailMicros'):
        values = sorted(row[name] for row in results)
        assert all(type(value) is int and value > 0 for value in values)
        stats[name] = dict(count=len(values), min=values[0], p50=values[len(values)//2],
                           p95=values[math.ceil(.95*len(values))-1], max=values[-1])
    return results, dict(meta, timing=stats, reportSha256=digest(report), rowsSha256=digest(rows),
                         logSha256=digest(log))


def inspect_reads(packages, windows, android):
    verified = []
    total_items = 0
    for (book_id, (book, folder)), desktop, mobile in zip(packages.items(), windows, android, strict=True):
        items = book['items']
        path = owned(folder, 'content.sqlite')
        with closing(sqlite3.connect(path.as_uri()+'?mode=ro&immutable=1', uri=True)) as db:
            ordered = hashlib.sha256()
            first_ordinal = last_ordinal = count = 0
            for ordinal, item, entry, revision in db.execute('''
                SELECT b.ordinal,b.item_id,e.entry_id,e.revision
                FROM book_items b JOIN entries e USING(entry_id)
                WHERE b.book_id=? ORDER BY b.ordinal
            ''', (book_id,)):
                assert ordinal > last_ordinal
                if count == 0:
                    first_ordinal = ordinal
                last_ordinal = ordinal
                count += 1
                ordered.update(f'{ordinal}\t{item}\t{entry}\t{revision}\n'.encode('ascii'))
            assert count == items and items > 1
            item_sha = ordered.hexdigest()
            rows = db.execute('''
              SELECT b.book_id,b.ordinal,b.item_id,e.entry_id,e.revision,e.lemma,e.language,e.detail
              FROM book_items b JOIN entries e USING(entry_id)
              WHERE b.book_id=? AND b.ordinal IN (?,?) ORDER BY b.ordinal
            ''', (book_id, first_ordinal, last_ordinal)).fetchall()
        assert len(rows) == 2
        details = {}
        for position, row, ordinal in zip(('first', 'last'), rows, (first_ordinal, last_ordinal), strict=True):
            owner, number, item, entry, revision, lemma, language, raw = row
            assert owner == book_id and number == ordinal
            content = json.loads(raw)
            identity = dict(entry_id=entry, revision=revision, lemma=lemma, language=language)
            assert content.keys().isdisjoint(identity), book_id
            details[position] = dict(ordinal=number, itemId=item, detail={**content, **identity})
        for result in (desktop, mobile):
            assert (result['bookId'], result['packageId'], result['items']) == (book_id, book['packageSha256'], items)
            assert result['itemOrderSha256'] == item_sha, book_id
            assert {key: result[key] for key in details} == details, book_id
        total_items += items
        verified.append(dict(bookId=book_id, packageId=book['packageSha256'], items=items,
                             itemOrderSha256=item_sha, **details))
    return dict(packageCount=len(verified), detailCount=2*len(verified),
                orderedItems=total_items,
                boundaryDetailSha256=order_digest(verified))


def device_proof(android, catalog_sha, packages):
    device = read(owned(android, 'device.json'))
    assert (device['airplane'], device['data'], device['wifi']) == ('1', '0', '0')
    staged = read(owned(android, 'staged.json'))
    extracted = read(owned(android, 'pulled/android-extraction.json'))
    expected = {'catalog.json': catalog_sha}
    for book, folder in packages.values():
        prefix = book['package']
        expected[f'{prefix}/manifest.json'] = book['packageSha256']
        manifest = read(owned(folder, 'manifest.json'))
        expected.update({f'{prefix}/{entry["path"]}': entry['sha256'] for entry in manifest['files']})
    assert staged['fileSha256'] == expected and staged['fixtureSha256'] == catalog_sha
    assert device['serial'] == extracted['device'] == staged['device']
    assert extracted['stagedUnchanged'] is True and extracted['verifiedInputFiles'] == staged['files'] == len(expected)
    assert staged['root'] == extracted['root']
    for rel, sha in extracted['reportSha256'].items():
        assert digest(owned(android/'pulled', rel)) == sha
    assert extracted['reportSha256'].keys() == {'directory-opens.json', 'directory-opens.jsonl'}
    old, new = (read(owned(android, f'apks-{phase}.json')) for phase in ('before', 'restored'))
    assert old == new and len(new) == 4
    assert all(digest(Path(row['path'])).upper() == row['sha256'] for row in new)
    assert device['serial'] not in owned(android, 'devices-after.txt').read_text(encoding='utf-8-sig')
    apk = digest(owned(android, 'probe.apk'))
    assert apk == owned(android, 'probe-apk.sha256').read_text(encoding='utf-8').strip()
    return dict(environment=device, physicalAndroidDeviceTested=False, inputFiles=len(expected),
                apkSha256=apk, stagedReportSha256=digest(owned(android, 'staged.json')),
                exportReportSha256=digest(owned(android, 'pulled/android-extraction.json')))


def verify(root, fixture, catalog_sha):
    catalog, packages, scope = inventory(fixture, catalog_sha)
    assert scope['books'] == scope['packages'] == 967 and scope['held'] == 0
    windows, android = owned(root, 'windows'), owned(root, 'android')
    assert not (windows/'support/vocabulary.db').exists()
    desktop, desktop_report = samples(windows, 'windows', 'debug', catalog_sha,
                                      owned(root, 'windows.log'), packages)
    mobile, mobile_report = samples(owned(android, 'pulled'), 'android', 'profile', catalog_sha,
                                    owned(android, 'open.log'), packages)
    return dict(format='wordbook.p6.directory-native-opens.v1', fixtureSha256=catalog_sha,
                governanceSha256=catalog['governanceSha256'], scope=scope,
                releaseAllowed=False, realUserMigrationAllowed=False,
                isolated=True, applicationDatabaseCreated=False, runRoot=root.as_posix(),
                checks=inspect_reads(packages, desktop, mobile), windows=desktop_report,
                android=dict(mobile_report, **device_proof(android, catalog_sha, packages)))


def main():
    if not __debug__:
        raise RuntimeError('verification requires enabled assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('run', 'catalog', 'out'):
        parser.add_argument(f'--{key}', required=True, type=Path)
    parser.add_argument('--sha256', required=True)
    args = parser.parse_args()
    result = verify(args.run.resolve(strict=True), args.catalog.resolve(strict=True), args.sha256)
    write(args.out, result)
    print(result['checks'])
    print({platform: result[platform]['timing'] for platform in ('windows', 'android')})


if __name__ == '__main__':
    main()
