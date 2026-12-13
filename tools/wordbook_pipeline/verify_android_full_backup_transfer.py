"""Verify Windows-to-Android DocumentsUI restore of the complete local catalog."""

import argparse
import re
from pathlib import Path, PurePosixPath

from inventory import digest
from local_capacity_android import APP, write
from verify_local_directory_backup import check_database
from verify_local_directory import inventory, owned, read
from verify_portable_transfer import checksums
from verify_projected_real50k import closed_database


def check_original(root, confirmed, seed):
    safety = owned(root, confirmed['safety'])
    files = checksums(safety)
    manifest = read(owned(safety, 'manifest.json'))
    assert manifest['format'] == 'lexicon.application-backup.v1' and manifest['release_allowed'] is False
    book, = manifest['packages']
    listing = f"content/versions/{book['book_id']}/{book['package_id']}/"
    assert files.keys() == {'manifest.json', 'application.sqlite', *(listing+name for name in seed)}
    assert all(files[listing+name] == copy for name, copy in seed.items())
    assert manifest['database']['sha256'] == files['application.sqlite']
    original = owned(root, 'support/vocabulary.db')
    for path in (original, owned(safety, 'application.sqlite')):
        with closed_database(path) as db:
            assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
            assert not db.execute('PRAGMA foreign_key_check').fetchall()
            assert db.execute('SELECT value FROM settings WHERE key=?', ('fullDirectoryPortableReceiver',)).fetchall() == [
                ('before-windows-transfer',)]
            assert db.execute('SELECT book_id,package_id FROM v2_content_packages').fetchall() == [
                (book['book_id'], book['package_id'])]
    return dict(originalSha256=digest(original), safetyDatabaseSha256=files['application.sqlite'],
                safetyManifestSha256=files['manifest.json'])


def check_phases(run, transport, root, packages):
    reports = {phase: read(owned(root, f'full-transfer-{phase}.json'))
               for phase in ('pick', 'preview', 'confirmed', 'reopened')}
    first, new = reports['confirmed'], reports['reopened']
    assert len({reports[key]['pid'] for key in ('pick', 'preview', 'confirmed')}) == 1
    assert all(type(row['pid']) is int and row['pid'] > 0 for row in reports.values())
    assert first['pid'] != new['pid'] and first['generation'] == new['generation'] == 2
    assert first['database'] == new['database']
    for phase, timing in (('preview', 'previewMicros'), ('confirmed', 'confirmMicros'), ('reopened', 'openMicros')):
        assert type(reports[phase][timing]) is int and reports[phase][timing] > 0
    if 'pickerTiming' in transport:
        timing = transport['pickerTiming']
        copied, ready = (timing[key] for key in ('grantToLastStagedPayloadMicros', 'grantToPreviewMicros'))
        assert type(copied) is int and type(ready) is int and 0 < copied < ready
        assert ready <= reports['preview']['previewMicros'] + 5_000_000
        assert type(new['readBooksMicros']) is int and new['readBooksMicros'] > 0
    details = new.pop('details')
    assert len(details) == len({item['bookId'] for item in details}) == len(packages) == 967
    assert {(item['bookId'], item['packageId']) for item in details} == {
        (book, row['packageSha256']) for book, (row, _) in packages.items()}
    for phase in ('restore', 'reopen'):
        log = owned(run, f'{phase}.log')
        assert digest(log) == transport['logSha256'][phase]
        text = log.read_text(encoding='utf-8-sig')
        assert 'Windows full directory backup through Android DocumentsUI' in text and 'All tests passed.' in text
    ui = transport['uiSha256']
    assert len(ui) >= 4 and all(digest(owned(run, name)) == sha for name, sha in ui.items())
    return reports, details


def verify(archive, source, baseline_path, fixture):
    baseline = read(baseline_path)
    assert baseline['reports']['backup']['platform'] == 'windows'
    assert baseline['isolated'] is True and baseline['releaseAllowed'] is False
    catalog_sha = baseline['fixtureSha256']
    _, packages, scope = inventory(fixture, catalog_sha, backup_content=owned(source, 'content'))
    assert scope == baseline['scope']
    run = owned(archive, 'native')
    staged_path, transport_path = (owned(run, name) for name in ('staged.json', 'transport.json'))
    staged, transport = read(staged_path), read(transport_path)
    input_files = staged['inputFilesSha256']
    assert len(input_files) == scope['filesVerified'] + 2 and input_files == checksums(source)
    assert input_files['application.sqlite'] == baseline['databases']['backup']['sha256']
    manifest = read(owned(source, 'manifest.json'))
    assert manifest['database']['sha256'] == input_files['application.sqlite']
    assert manifest['format'] == 'lexicon.application-backup.v1'
    assert manifest['release_allowed'] is False and len(manifest['packages']) == len(packages)
    assert transport['sourceMovedBeforeConfirm'] is transport['nativeCacheReleased'] is True
    storage = transport['storage']
    assert all(type(value) is int and value > 0 for value in storage.values())
    assert all(storage[key] == staged[key] for key in ('beforeStageBytes', 'afterStageBytes', 'sourceBytes'))
    assert storage['sourceBytes'] == sum(owned(source, name).stat().st_size for name in input_files)
    assert storage['beforeStageBytes'] > 3 * storage['sourceBytes']

    root = owned(run, 'closed')
    assert transport['closedFilesSha256'] == checksums(root)
    reports, samples = check_phases(run, transport, root, packages)
    confirmed = reports['confirmed']
    rel = PurePosixPath(confirmed['database'])
    assert re.fullmatch(r'r/r-[a-f0-9]{32}/application\.sqlite', str(rel))
    restored = owned(root, str(rel.parent))
    assert checksums(restored/'content') == {name.removeprefix('content/'): sha
                                            for name, sha in input_files.items() if name.startswith('content/')}
    receipt = read(owned(restored, 'restored_from.json'))
    assert receipt['source_database_sha256'] == input_files['application.sqlite']
    assert receipt['packages'] == manifest['packages'] and receipt['format'] == 'lexicon.application-restore.v1'
    ledger = owned(root, 'lexicon-runtime.sqlite')
    with closed_database(ledger) as db:
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
        assert not db.execute('PRAGMA foreign_key_check').fetchall()
        first, selected = db.execute('SELECT * FROM runtime_selections ORDER BY generation').fetchall()
        assert first == (1, 'support/vocabulary.db', 'content', None, None, None)
        assert selected[:3] == (2, str(rel), str(rel.parent/'content'))
        assert selected[4:] == (1, receipt['restored_database_sha256']) and re.fullmatch(r'[a-f0-9-]{36}', selected[3])
    old = check_original(root, confirmed, staged['seedFilesSha256'])
    recorded = PurePosixPath(f'/data/data/{APP}/files/lexicon-runtime/fullcross967')/rel.parent/'content'
    checked = check_database(owned(root, str(rel)), restored, recorded, packages, samples)
    assert (checked['books'], checked['items'], checked['packageFiles']) == (967, 2218084, 4072)
    assert checked['orderedBookEvidenceSha256'] == baseline['databases']['backup']['orderedBookEvidenceSha256']

    device = read(owned(archive, 'device.json'))
    assert (device['kernelQemu'], device['airplane'], device['wifi'], device['data']) == ('1', '1', '0', '0')
    assert device['readOnly'] is True and device['avd'] == device['avdProperty']
    assert device['serial'] not in owned(archive, 'devices-verified-after.txt').read_text()
    before, after = (read(owned(archive, f'apks-{phase}.json')) for phase in ('before', 'restored'))
    assert before == after and len(before) == 4
    assert digest(owned(archive, 'probe.apk')) == transport['apkSha256']
    return dict(format='wordbook.p6.full-android-documents-restore.v1', isolated=True, sourcePlatform='windows',
                destinationPlatform='android', physicalAndroidDeviceTested=False, releaseAllowed=False,
                realUserMigrationAllowed=False, sourceProofSha256=digest(baseline_path), fixtureSha256=catalog_sha,
                sourceDatabaseSha256=input_files['application.sqlite'], reports=reports, scope=scope,
                sourceDatabaseBytes=manifest['database']['bytes'],
                restoredDatabase=checked, original=old, selectionSha256=digest(ledger),
                inputFiles=len(input_files), closedFiles=len(transport['closedFilesSha256']), androidDevice=device,
                stageSha256=digest(staged_path), transportSha256=digest(transport_path), storage=storage,
                **({'pickerTiming': transport['pickerTiming']} if 'pickerTiming' in transport else {}),
                selectedBeforeReopenSha256=receipt['restored_database_sha256'], probeApkSha256=transport['apkSha256'],
                sourceMovedBeforeConfirm=True, nativeCacheReleased=True,
                dedicatedAndroidInstanceClosed=True, hostProfileArtifactsMatched=True)


def main():
    if not __debug__:
        raise RuntimeError('verification requires enabled assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('archive', 'source', 'baseline', 'catalog', 'out'):
        parser.add_argument(f'--{key}', type=Path, required=True)
    args = parser.parse_args()
    result = verify(args.archive.resolve(strict=True), args.source.resolve(strict=True),
                    args.baseline.resolve(strict=True), args.catalog.resolve(strict=True))
    write(args.out, result)
    print(result['restoredDatabase'])


if __name__ == '__main__':
    main()
