"""Verify every cycle/content/frame and report RSS separately from forced GC."""
import json
from pathlib import Path
import sys

CONTENT = '5e2103c88123702583fcb6eb78012ac493506d0fa341b716b90b8810df7dbffa'


def summarize(data):
    assert data['failure'] is None
    rounds = data['requestedRounds']
    assert 1 <= rounds <= 30
    samples = data['samples']
    assert [s['round'] for s in samples] == list(range(1, rounds + 1))
    for sample in samples:
        assert sample['wordCount'] == 50000 and sample['fullContentSha256'] == CONTENT
        assert sample['freeReadyMicros'] > 0 and sample['reviewReadyMicros'] > 0
    expected = [f'round_{r}_{stage}' for r in range(1, rounds + 1)
                for stage in ['free', 'review', 'close']]
    assert [s['name'] for s in data['stageIntervals']] == expected
    seen = set()
    for frame in data['frames']:
        t = frame['timestampsMicros']
        assert t['buildFinish'] - t['buildStart'] == frame['buildMicros']
        assert t['rasterFinish'] - t['rasterStart'] == frame['rasterMicros']
        assert frame['deliveredAtMicros'] >= t['rasterFinish']
        assert frame['frameNumber'] not in seen
        seen.add(frame['frameNumber'])
    stages = []
    for stage in data['stageIntervals']:
        start, end = stage['startMicros'], stage['endMicros']
        assert end > start
        frames = [f for f in data['frames'] if start <= f['timestampsMicros']['buildStart'] < end]
        assert frames
        stages.append(dict(name=stage['name'], frames=len(frames), durationMicros=end-start,
            maxBuildMicros=max(f['buildMicros'] for f in frames),
            maxRasterMicros=max(f['rasterMicros'] for f in frames),
            slowBuilds=sum(f['buildMicros'] > 16667 for f in frames),
            slowRasters=sum(f['rasterMicros'] > 16667 for f in frames)))
    heaps = data['heapObservations']
    checkpoints = [0] + [r for r in range(1, rounds + 1) if r % 5 == 0 or r == rounds]
    assert [h['round'] for h in heaps] == checkpoints
    if data['mode'] == 'debug':
        for heap in heaps:
            assert heap['heapBytesAfterGc'] > 0
            assert heap['classesAfterGc']['_ReviewSessionPageState'] == 0
    else:
        assert data['mode'] == 'profile'
        assert all('heapBytesAfterGc' not in h for h in heaps)
    rss = data['rssSamples']
    assert len(rss) > rounds
    assert all(s['rssBytes'] > 0 for s in rss)
    assert all(a['elapsedMicros'] <= b['elapsedMicros'] for a, b in zip(rss, rss[1:]))
    phases = []
    for phase in dict.fromkeys(s['phase'] for s in rss):
        rows = [s for s in rss if s['phase'] == phase]
        phases.append(dict(phase=phase, count=len(rows),
            minRssBytes=min(s['rssBytes'] for s in rows),
            maxRssBytes=max(s['rssBytes'] for s in rows)))
    for r in range(1, rounds + 1):
        assert any(s['phase'] == f'round_{r}' for s in rss)
    return dict(mode=data['mode'], verifiedRounds=rounds, contentSha256=CONTENT,
        samples=samples, heapObservations=heaps, rssPhases=phases,
        rssSampleCount=len(rss), rssDurationMicros=rss[-1]['elapsedMicros'],
        maxSampledRssBytes=max(s['rssBytes'] for s in rss),
        initialProcessMaxRssBytes=data['initialProcessMaxRssBytes'],
        finalProcessMaxRssBytes=data['processMaxRssBytes'], stages=stages,
        limits=data['limits'])


if __name__ == '__main__':
    root = Path(sys.argv[1])
    data = json.loads((root/'dense-review-retention.json').read_text(encoding='utf-8'))
    result = summarize(data)
    (root/'retention-summary.json').write_text(json.dumps(result, indent=2)+'\n',
        encoding='utf-8', newline='\n')
    print(json.dumps({k: result[k] for k in ['mode', 'verifiedRounds', 'maxSampledRssBytes',
        'rssSampleCount', 'rssDurationMicros', 'heapObservations']}, indent=2))
