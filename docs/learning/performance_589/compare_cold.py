"""Compare independently verified six-route cold frame samples, not CPU time."""
import json
from pathlib import Path

here = Path(__file__).resolve().parent
before = json.loads((here.parent / 'performance_586/summary.json').read_text(encoding='utf-8'))
after = json.loads((here / 'summary.json').read_text(encoding='utf-8'))
for key in ['matchedIds', 'sourceWords', 'favorites', 'integrity', 'sourceSha256']:
    assert before[key] == after[key], key
output = {}
for name, report in [('before', before), ('after', after)]:
    stages = report['coldSubpages']
    assert [s['name'] for s in stages] == [f'cold_subpage_{i}' for i in range(6)]
    output[name] = {
        'frames': sum(s['frames'] for s in stages),
        'maxBuildMicros': [s['maxBuildMicros'] for s in stages],
        'slowBuilds': sum(s['slowBuilds'] for s in stages),
        'maxRasterMicros': max(s['maxRasterMicros'] for s in stages),
        'slowRasters': sum(s['slowRasters'] for s in stages),
        'maxBuildStartGapMicros': max(s['maxBuildStartGapMicros'] for s in stages),
        'stageWallMicros': [s['durationMicros'] for s in stages],
    }
assert output['after']['slowBuilds'] == 0
output['limits'] = (
    'Same real50k/sparse favorites, fresh scope per open; current capture waits for '
    'actual async content. First raster slow frame remains. Stage wall includes '
    '400ms settling and is not CPU time or operation p95. Windows only; homepage '
    'reload gaps and other performance/device gates remain.'
)
(here / 'comparison.json').write_text(json.dumps(output, indent=2) + '\n', encoding='utf-8', newline='\n')
print(json.dumps(output, indent=2))
