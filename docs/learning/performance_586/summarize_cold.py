"""Cold free-practice route stages; reuse independent source/collection checks."""
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/'performance_584'))
from summarize_page import summarize

root = Path(sys.argv[1])
result = summarize(root, Path(sys.argv[2]))
data = json.loads((root/'collection-page-profile.json').read_text(encoding='utf-8'))
assert data['coldSubpageOpens'] == 6
stages = [s for s in data['stageIntervals'] if s['name'].startswith('cold_subpage_')]
assert [s['name'] for s in stages] == [f'cold_subpage_{i}' for i in range(6)]
groups = []
for stage in stages:
    frames = [f for f in data['frames'] if stage['startMicros'] <=
              f['timestampsMicros']['buildStart'] < stage['endMicros']]
    assert frames
    starts = sorted(f['timestampsMicros']['buildStart'] for f in frames)
    slow = [f for f in frames if f['buildMicros'] > 16667 or f['rasterMicros'] > 16667]
    groups.append(dict(name=stage['name'], frames=len(frames),
        durationMicros=stage['endMicros']-stage['startMicros'],
        maxBuildMicros=max(f['buildMicros'] for f in frames),
        maxRasterMicros=max(f['rasterMicros'] for f in frames),
        slowBuilds=sum(f['buildMicros'] > 16667 for f in frames),
        slowRasters=sum(f['rasterMicros'] > 16667 for f in frames),
        maxBuildStartGapMicros=max((b-a for a, b in zip(starts, starts[1:])), default=0),
        slowFrames=slow))
result['coldSubpages'] = groups
result['limits'] = 'Six real freePractice route opens after scope reload; no direct collection '
result['limits'] += 'getter before first route build. Includes 400ms animation wait; not pure CPU '
result['limits'] += 'or operation p95. No Timeline cause attribution; Windows is not Android acceptance.'
(root/'collection-cold-summary.json').write_text(json.dumps(result, indent=2)+'\n',
    encoding='utf-8', newline='\n')
print(json.dumps(result, indent=2))
