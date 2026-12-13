"""Verify native 50k home navigation against the installed package and closed databases."""

import argparse
import json
import re
from math import ceil
from pathlib import Path

from inventory import digest
from verify_local_capacity import hashes, owned, read
from verify_packed_15k import inspect_database
from verify_projected_real50k import PACKAGE_SHA, SOURCE_SHA, WORD_COUNT, closed_database, load_fixture
from verify_real50k_profile_repeats import verify_device


PAGES = ('study', 'practice')
TRANSITIONS = 25
BUDGET_MICROS = 300_000


def distribution(values):
    ordered = sorted(values)
    count = len(ordered)
    return dict(count=count, min=ordered[0], p50=ordered[ceil(.50 * count) - 1],
                p95=ordered[ceil(.95 * count) - 1], max=ordered[-1])


def home_sample_names():
    return [f'{prefix}-{page}' for prefix in ('warmup', *(f'repeat-{i}' for i in range(TRANSITIONS)))
            for page in PAGES]


def validate_transitions(report):
    names = home_sample_names()
    assert len(report['warmup']) == len(PAGES) and len(report['samples']) == TRANSITIONS * len(PAGES)
    samples = report['warmup'] + report['samples']
    intervals = report['stageIntervals']
    assert [row['name'] for row in samples] == [row['name'] for row in intervals] == names
    assert set(report['stagesMicros']) == set(names) and report['summaryText'].strip()
    previous_end = report['captureStartMicros']
    for sample, interval in zip(samples, intervals, strict=True):
        start, end = interval['startMicros'], interval['endMicros']
        tap, ready = sample['tapReturnedMicros'], sample['readyMicros']
        assert all(type(value) is int for value in (start, end, tap, ready, sample['startMicros']))
        assert previous_end <= start <= sample['startMicros'] < end
        assert 0 <= tap <= ready <= end - start and ready > 0
        assert report['stagesMicros'][sample['name']] == end - start
        assert (sample['bookId'], sample['wordsVersion']) == (report['bookId'], report['wordsVersion'])
        assert sample['sameLoadedScope'] is True
        previous_end = end

    frames = {name: [] for name in names}
    numbers = set()
    for frame in report['frames']:
        number = frame['frameNumber']
        assert type(number) is int and number not in numbers
        numbers.add(number)
        stamps = frame['timestampsMicros']
        begin, done, paint, end = (stamps[key] for key in ('buildStart', 'buildFinish', 'rasterStart', 'rasterFinish'))
        assert 0 < stamps['vsyncStart'] <= begin <= done <= paint <= end <= frame['deliveredAtMicros']
        assert frame['buildMicros'] == done - begin and frame['rasterMicros'] == end - paint
        for interval in intervals:
            if interval['startMicros'] <= begin < interval['endMicros']:
                frames[interval['name']].append(frame)
                break
    assert all(frames.values()), 'Missing frame timing for one or more transitions'

    result = {}
    for page in PAGES:
        measured = [sample for sample in report['samples'] if sample['name'].endswith(f'-{page}')]
        timings = distribution([sample['readyMicros'] for sample in measured])
        measured_frames = [frame for sample in measured for frame in frames[sample['name']]]
        result[page] = dict(readyMicros=timings, warmupMicros=report['warmup'][PAGES.index(page)]['readyMicros'],
                            p95UnderBudget=timings['p95'] < BUDGET_MICROS, allUnderBudget=timings['max'] < BUDGET_MICROS,
                            buildMicros=distribution([frame['buildMicros'] for frame in measured_frames]),
                            rasterMicros=distribution([frame['rasterMicros'] for frame in measured_frames]))
    return result


def verify_android_archive(archive, records):
    device, device_sha = verify_device(archive)
    assert device['runtimeCommit'] == owned(archive, 'base-commit.txt').read_text().strip()
    carrier = owned(archive, 'device-output-files.json')
    rows = read(carrier)
    assert len(rows) == len(records) and {row['path'] for row in rows} == records
    runtime = owned(archive, 'pulled')
    for row in rows:
        path = owned(runtime, row['path'])
        assert path.stat().st_size == row['bytes'] and digest(path) == row['sha256']
    apk_hash = owned(archive, 'probe-apk.sha256').read_text().strip()
    assert re.fullmatch(r'[0-9a-f]{64}', apk_hash)
    before, after = (owned(archive, f'apks-{phase}.json') for phase in ('before', 'restored'))
    prior = read(before)
    assert len({row['path'] for row in prior}) == 8 and prior == read(after)
    return dict(device=device, deviceSha256=device_sha, apkSha256=apk_hash, exportedFiles=len(rows),
                transportSha256=digest(carrier), hostArtifactRestoreSha256=digest(after))


def verify_platform(archive, platform, package, manifest, expected):
    log = owned(archive, 'run.log')
    output = log.read_text(encoding='utf-8-sig')
    assert 'projected real50k loaded study and practice homes' in output and 'All tests passed.' in output
    assert owned(archive, 'run.status').read_text().strip() == 'passed'
    assert not re.search(r'^SEVERE:|fatal error:|EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK', output, re.M)
    probe_hash = owned(archive, 'probe.sha256').read_text().strip()
    commit = owned(archive, 'base-commit.txt').read_text().strip()
    assert re.fullmatch(r'[0-9a-f]{40}', commit) and re.fullmatch(r'[0-9a-f]{64}', probe_hash)
    versions = f"content/versions/{manifest['book']['book_id']}/{PACKAGE_SHA}"
    package_files = hashes(package)
    report_name = 'lexicon-home-ready.json'
    db_name = 'support/vocabulary.db'
    selection_name = 'lexicon-runtime.sqlite'
    records = {report_name, db_name, selection_name, *(f'{versions}/{name}' for name in package_files)}
    android = platform == 'android'
    environment = verify_android_archive(archive, records) if android else None
    runtime = owned(archive, 'pulled' if android else 'runtime')
    report_path = owned(runtime, report_name)
    report = read(report_path)
    assert not report.get('failure') and report['projectedReferences'] is True
    assert (report['format'], report['platform'], report['buildMode'], report['wordCount']) == (
        'wordbook.p6.native-home-ready.v1', platform, 'profile', WORD_COUNT)
    assert (report['sourceSha256'], report['packageSha256']) == (SOURCE_SHA, PACKAGE_SHA)
    assert type(report['pid']) is int and report['pid'] > 0
    viewport = report['viewport']
    assert all(viewport[key] > 0 for key in ('width', 'height', 'pixelRatio'))
    if android:
        assert tuple(viewport[key] for key in ('width', 'height', 'pixelRatio')) == (750, 1334, 2)
    groups = validate_transitions(report)

    assert hashes(owned(runtime, versions)) == package_files
    db_path = owned(runtime, db_name)
    database = inspect_database(db_path, manifest, PACKAGE_SHA, expected, None, True, cursor=0)
    with closed_database(db_path) as db:
        assert db.execute('SELECT wordbook_id FROM v2_app_books').fetchall() == [(report['bookId'],)]
        for table in ('v2_practice_launches', 'v2_practice_session_content', 'v2_practice_content_snapshots'):
            assert db.execute(f'SELECT count(*) FROM {table}').fetchone() == (0,)
        if db.execute("SELECT 1 FROM sqlite_schema WHERE type='table' AND name='practice_writer_lease'").fetchone():
            assert db.execute('SELECT count(*) FROM practice_writer_lease').fetchone() == (0,)
    selector = owned(runtime, selection_name)
    with closed_database(selector) as db:
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
        assert not db.execute('PRAGMA foreign_key_check').fetchall()
        rows = db.execute('SELECT generation,database_path,content_root FROM runtime_selections').fetchall()
        assert [(n, path.replace('\\', '/'), root) for n, path, root in rows] == [(1, db_name, 'content')]
    result = dict(platform=platform, pid=report['pid'], groups=groups, viewport=viewport, database=database,
                  selectionSha256=digest(selector), logSha256=digest(log), reportSha256=digest(report_path),
                  baseCommit=commit, probeSha256=probe_hash, samples=report['samples'], warmup=report['warmup'])
    if environment is not None:
        result['androidEnvironment'] = environment
    else:
        artifacts = owned(archive, 'runner-hashes.json')
        observed = read(artifacts)
        assert len(observed) == 3 and {row['path'] for row in observed} == {
            'xianyushengxi.exe', 'data/app.so', 'onnxruntime.dll'}
        assert all(re.fullmatch(r'[0-9a-f]{64}', row['sha256']) for row in observed)
        result['runnerArtifactsSha256'] = digest(artifacts)
    return result


def main():
    if not __debug__:
        raise RuntimeError('run verification with Python assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('source', 'package', 'windows', 'android', 'out'):
        parser.add_argument(f'--{key}', type=Path, required=True)
    args = parser.parse_args()
    package = args.package.resolve(strict=True)
    manifest, expected = load_fixture(args.source, package)
    runs = {platform: verify_platform(getattr(args, platform).resolve(strict=True),
                                      platform, package, manifest, expected) for platform in ('windows', 'android')}
    assert all(runs['windows'][key] == runs['android'][key] for key in ('baseCommit', 'probeSha256'))
    assert runs['windows']['database']['orderedItemIdentitySha256'] == runs['android']['database']['orderedItemIdentitySha256']
    result = dict(format='wordbook.p6.loaded-home-profile.v1', sourceSha256=SOURCE_SHA, packageSha256=PACKAGE_SHA,
                  readyBudgetMicros=BUDGET_MICROS, measuredPairsPerPlatform=TRANSITIONS, runs=runs,
                  isolated=True, physicalAndroidDeviceTested=False, physicalDisplayMeasured=False,
                  releaseAllowed=False, realUserMigrationAllowed=False)
    with args.out.open('x', encoding='utf-8', newline='\n') as stream:
        json.dump(result, stream, ensure_ascii=False, indent=2, sort_keys=True)
        stream.write('\n')
    print(json.dumps({platform: run['groups'] for platform, run in runs.items()}, sort_keys=True))


if __name__ == '__main__':
    main()
