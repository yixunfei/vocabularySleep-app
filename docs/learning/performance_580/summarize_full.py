"""Summarize full-queue stages by frame timestamps, not delivery labels."""
from collections import defaultdict
import json
from pathlib import Path
import sys


def stats(values):
    values = sorted(values)
    assert values
    return dict(count=len(values), p50=values[(len(values)-1)//2],
                p95=values[(len(values)*95-1)//100], maximum=values[-1])


def summarize(data):
    assert data['failure'] is None
    assert data['rows'] == 50000
    intervals = data['stageIntervals']
    assert len({s['name'] for s in intervals}) == len(intervals)
    for s in intervals:
        assert s['endMicros'] >= s['startMicros']
    groups = defaultdict(list)
    mismatches = 0
    for frame in data['frames']:
        t = frame['timestampsMicros']
        assert t['buildFinish']-t['buildStart'] == frame['buildMicros']
        assert t['rasterFinish']-t['rasterStart'] == frame['rasterMicros']
        assert frame['deliveredAtMicros'] >= t['rasterFinish']
        phase = 'beforeCapture' if t['buildStart'] < data['captureStartMicros'] else 'betweenStages'
        if phase != 'beforeCapture':
            for s in intervals:
                if s['startMicros'] <= t['buildStart'] < s['endMicros']:
                    phase = s['name']
                    break
        groups[phase].append(frame)
        mismatches += phase != frame['phaseAtDelivery']
    return dict(stagesMicros=data['stagesMicros'], framesByBuildStart={
        phase: dict(buildMicros=stats([f['buildMicros'] for f in frames]),
                    rasterMicros=stats([f['rasterMicros'] for f in frames]),
                    buildOver16667=sum(f['buildMicros'] > 16667 for f in frames),
                    rasterOver16667=sum(f['rasterMicros'] > 16667 for f in frames))
        for phase, frames in groups.items()}, deliveryPhaseMismatches=mismatches,
        baselineRssBytes=data['baselineRssBytes'],
        sampledMaxRssBytes=max(s['rssBytes'] for s in data['rssSamples']),
        processMaxRssBytes=data['endProcessMaxRssBytes'],
        limitations='Single Windows Profile lifecycle, real words; first two answers only. '
            'Frame distribution is not repeated-operation/device p95. RSS is sampled, '
            'not exact peak or Dart heap; process maximum includes startup/import. '
            'Engine/VM clock follows PLAN572 validation, without a per-run trace match.')


if __name__ == '__main__':
    root = Path(sys.argv[1])
    result = summarize(json.loads((root/'full-queue-profile.json').read_text(encoding='utf-8')))
    (root/'full-queue-summary.json').write_text(json.dumps(result, indent=2)+'\n',
        encoding='utf-8', newline='\n')
    print(json.dumps(result, indent=2))
