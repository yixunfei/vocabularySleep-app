"""Replay independent Android Profile runs from closed 50k fixtures."""

import argparse
import json
import re
from math import ceil
from pathlib import Path

from inventory import digest
from verify_local_capacity import hashes, owned, read
from verify_projected_real50k import PACKAGE_SHA, SOURCE_SHA, WORD_COUNT, inspect_run, load_fixture
from verify_real50k_answer_latency import review_samples, review_trace


ANSWER_COUNT = 30


def verify_device(archive):
    path = owned(archive, 'device.json')
    device = read(path)
    assert re.fullmatch(r'emulator-\d+', device['serial'])
    assert (device['abi'], device['kernelQemu'], device['airplane'], device['wifi'], device['data']) == (
        'x86_64', '1', '1', '0', '0')
    assert device['readOnly'] is True
    assert device['avd'] and device['avd'] == device['avdProperty']
    assert device['size'].endswith('Override size: 750x1334')
    assert device['density'].endswith('Override density: 320')
    assert re.fullmatch(r'[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}', device['bootId'])
    assert re.fullmatch(r'[0-9a-f]{40}', device['runtimeCommit'])
    shutdown = owned(archive, 'devices-after.txt').read_text(encoding='utf-8-sig')
    assert 'List of devices attached' in shutdown
    assert not re.search(rf"^{device['serial']}\s", shutdown, re.M)
    return {key: device[key] for key in ('serial', 'avd', 'api', 'abi', 'bootId', 'runtimeCommit')}, digest(path)


def verify_transport(archive, package, book):
    pulled = owned(archive, 'pulled')
    carrier = owned(archive, 'device-output-files.json')
    records = read(carrier)
    versions = f'canonical/content/versions/{book}/{PACKAGE_SHA}'
    names = {f'{versions}/{name}' for name in hashes(package)}
    names.update(f'canonical/{name}' for name in (
        'real50k-install.json', 'real50k-reopen.json', 'reopen-answer-timeline.json',
        'support/vocabulary.db', 'lexicon-runtime.sqlite'))
    assert len(records) == len(names) and {row['path'] for row in records} == names
    for row in records:
        path = owned(pulled, row['path'])
        assert path.stat().st_size == row['bytes'] and digest(path) == row['sha256'], path
    return pulled, dict(files=len(records), sha256=digest(carrier))


def verify_round(archive, package, manifest, expected):
    device, device_sha = verify_device(archive)
    original = owned(archive, 'apks-before.json')
    restored = owned(archive, 'apks-restored.json')
    artifacts = read(original)
    assert len({row['path'] for row in artifacts}) == 8 and artifacts == read(restored)
    pulled, transport = verify_transport(archive, package, manifest['book']['book_id'])
    run = inspect_run(pulled, 'android', package, manifest, expected, 'canonical',
                      resume_answers=ANSWER_COUNT, build_mode='profile')
    install, reopen = (run['phases'][phase] for phase in ('install', 'reopen'))
    answers = reopen['practice']['answerSamples']
    distribution = review_samples(reopen['practice'], ANSWER_COUNT, reopen['elapsedMicros']['answerAndNextQuestion'])
    raw_trace = owned(pulled, 'canonical/reopen-answer-timeline.json').read_bytes()
    trace = review_trace(raw_trace, answers, reopen['pid'], profile_frames=True)
    samples = [dict(questionIndex=answer['questionIndex'], interactiveMicros=answer['interactiveMicros'],
                    rasterFinishMicros=frame['answerToRasterFinishMicros'],
                    commitMicros=frame['commitMicros'], buildMicros=frame['engineBuildMicros'],
                    rasterMicros=frame['engineRasterMicros'], scrolled=answer['answerScrollRequired'])
               for answer, frame in zip(answers, trace['samples'], strict=True)]
    return dict(device=device, deviceSha256=device_sha, transport=transport, traceSha256=trace['sha256'],
                hostArtifactRestoreSha256=digest(restored),
                installPid=install['pid'], reopenPid=reopen['pid'],
                installReportSha256=install['reportSha256'], reopenReportSha256=reopen['reportSha256'],
                installLogSha256=install['logSha256'], reopenLogSha256=reopen['logSha256'],
                sessionId=reopen['practice']['sessionId'], closedDatabase=run['closedDatabase'],
                followingInteractive=distribution['followingInteractive'],
                followingRasterFinish=trace['following']['answerToRasterFinishMicros'], samples=samples)


def summarize_rounds(rounds):
    assert len(rounds) >= 2
    assert all(len({run['device'][key] for run in rounds}) == 1 for key in ('avd', 'api', 'abi', 'runtimeCommit'))
    assert len({run['device']['bootId'] for run in rounds}) == len(rounds)
    assert len({run['sessionId'] for run in rounds}) == len(rounds)
    assert len({run['traceSha256'] for run in rounds}) == len(rounds)
    closed = [run['closedDatabase'] for run in rounds]
    assert len({db['applicationSha256'] for db in closed}) == len(rounds)
    assert len({db['orderedItemIdentitySha256'] for db in closed}) == 1
    assert all((db['queue'], db['receipts'], db['events']) == (
        WORD_COUNT, ANSWER_COUNT + 1, ANSWER_COUNT + 1) for db in closed)
    return summarize_answer_timings([sample for run in rounds for sample in run['samples'][1:]])


def summarize_answer_timings(samples):
    pooled = {}
    count = len(samples)
    for key in ('interactiveMicros', 'rasterFinishMicros', 'commitMicros', 'buildMicros', 'rasterMicros'):
        ordered = sorted(sample[key] for sample in samples)
        pooled[key] = dict(count=count, minMicros=ordered[0], p50Micros=ordered[ceil(.50 * count) - 1],
                           p95Micros=ordered[ceil(.95 * count) - 1], maxMicros=ordered[-1])
    return pooled


def main():
    if not __debug__:
        raise RuntimeError('run verification with Python assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    for argument in ('source', 'package', 'out'):
        parser.add_argument(f'--{argument}', type=Path, required=True)
    parser.add_argument('--archive', action='append', type=Path, required=True)
    args = parser.parse_args()
    archives = [path.resolve(strict=True) for path in args.archive]
    if len(set(archives)) < 2 or len(set(archives)) != len(archives):
        parser.error('pass at least two distinct closed Android run archives')
    source, package = (path.resolve(strict=True) for path in (args.source, args.package))
    manifest, expected = load_fixture(source, package)
    rounds = [verify_round(archive, package, manifest, expected) for archive in archives]
    following = summarize_rounds(rounds)
    result = dict(format='wordbook.p6.real50k-android-profile-repeats.v1', sourceSha256=SOURCE_SHA,
                  packageSha256=PACKAGE_SHA, platform='android', buildMode='profile',
                  isolated=True, physicalAndroidDeviceTested=False, physicalDisplayMeasured=False,
                  releaseAllowed=False, realUserMigrationAllowed=False, rounds=rounds,
                  screenDp=[375, 667], answersPerRound=ANSWER_COUNT, pooledFollowing=following)
    with args.out.open('x', encoding='utf-8', newline='\n') as stream:
        json.dump(result, stream, ensure_ascii=False, indent=2, sort_keys=True)
        stream.write('\n')
    print(json.dumps(following, sort_keys=True))


if __name__ == '__main__':
    main()
