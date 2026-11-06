"""Summarize dense page observations without treating route waits as CPU time."""
from collections import Counter, defaultdict
import json
from pathlib import Path
import sys


def stats(values):
    ordered = sorted(values)
    assert ordered
    return {'count': len(ordered), 'minMicros': ordered[0],
            'p50Micros': ordered[(len(ordered) - 1) // 2],
            'p95Micros': ordered[(len(ordered) * 95 - 1) // 100],
            'maxMicros': ordered[-1]}


def summarize(page):
    assert page['failure'] is None, page['failure']
    assert len(page['functionSamplesMicros']) == 31
    intervals = page['stageIntervals']
    groups = defaultdict(list)
    mismatches = 0
    for frame in page['frames']:
        times = frame['timestampsMicros']
        start = times['buildStart']
        assert times['buildFinish'] - start == frame['buildMicros']
        assert times['rasterFinish'] - times['rasterStart'] == frame['rasterMicros']
        assert frame['deliveredAtMicros'] >= times['rasterFinish']
        phase = 'beforeCapture' if start < page['captureStartMicros'] else 'betweenStages'
        if phase != 'beforeCapture':
            for interval in intervals:
                if interval['startMicros'] <= start < interval['endMicros']:
                    phase = interval['name']
                    break
        mismatches += phase != frame['phaseAtDelivery']
        groups[phase].append(frame)
    expected_phases = ['launchApp', 'selectDenseBook', 'directFunctionSamples',
                       *[f'return_{i}' for i in range(30)], 'startTodayQueue']
    assert Counter(x['name'] for x in intervals) == Counter(expected_phases)
    measured = [frame for i in range(5, 30) for frame in groups[f'return_{i}']]
    assert all(groups[f'return_{i}'] for i in range(5, 30))
    return {
        'stagesMicros': page['stagesMicros'],
        'visibleSummary': page['visibleSummary'],
        'firstFunctionCallMicros': page['firstFunctionCallMicros'],
        'warmFunctionStats': stats(page['functionSamplesMicros'][6:]),
        'returnStageStats': stats([page['stagesMicros'][f'return_{i}'] for i in range(5, 30)]),
        'measuredReturnFrames': {
            'build': stats([f['buildMicros'] for f in measured]),
            'raster': stats([f['rasterMicros'] for f in measured]),
            'buildsOver16667': sum(f['buildMicros'] > 16667 for f in measured),
            'rastersOver16667': sum(f['rasterMicros'] > 16667 for f in measured),
        },
        'framesByBuildStart': {name: {
            'frames': len(frames), 'maxBuildMicros': max(f['buildMicros'] for f in frames),
            'maxRasterMicros': max(f['rasterMicros'] for f in frames),
            'buildsOver16667': sum(f['buildMicros'] > 16667 for f in frames),
        } for name, frames in groups.items()},
        'deliveryPhaseMismatches': mismatches,
        'limitations': page['limitations'],
    }


if __name__ == '__main__':
    root = Path(sys.argv[1])
    result = summarize(json.loads((root / 'dense-today-profile.json').read_text()))
    (root / 'dense-today-summary.json').write_text(
        json.dumps(result, indent=2) + '\n', encoding='utf-8', newline='\n')
    print(json.dumps({k: v for k, v in result.items() if k not in
                     ['framesByBuildStart', 'stagesMicros']}, indent=2))
