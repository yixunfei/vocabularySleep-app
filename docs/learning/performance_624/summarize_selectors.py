"""Strictly pair static selector capture spans; never infer build cost."""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'performance_581'))
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'performance_617'))
from summarize_trace import learning_spans
from verify_answers import stats


def summarize(page, events, repeats=25):
    names = {f'learning.selector.{name}.capture' for name in ('study', 'practice')}
    spans = learning_spans([event for event in events if event.get('name') in names])
    groups = {}
    for name in ('study', 'practice'):
        label = f'learning.selector.{name}.capture'
        all_spans = [span for span in spans if span['name'] == label]
        assert all_spans, f'Missing selector: {name}'
        stages = [stage for stage in page['stageIntervals']
                  if stage['name'].startswith('repeat-') and stage['name'].endswith('-' + name)]
        assert len(stages) == repeats, f'Missing stages: {name}'
        rows = []
        values = []
        for stage in stages:
            selected = [span for span in all_spans
                        if stage['startMicros'] <= span['start'] < stage['endMicros']]
            assert selected, f'No capture in {stage["name"]}'
            assert all(span['end'] <= stage['endMicros'] for span in selected)
            durations = [span['end'] - span['start'] for span in selected]
            values.extend(durations)
            rows.append({'stage': stage['name'], 'durationsMicros': durations})
        groups[name] = {'allCaptureCount': len(all_spans), 'repeatCaptureStats': stats(values), 'rows': rows}
    return {'groups': groups, 'limits': 'Factory capture only; excludes Riverpod equality, build and worker cost. Static labels contain no wordbook or word content. Multiple captures per stage retained.'}


if __name__ == '__main__':
    root = Path(sys.argv[1])
    page = json.loads((root / 'home-ready-profile.json').read_text(encoding='utf-8'))
    events = json.loads((root / 'timeline.json').read_text(encoding='utf-8'))['traceEvents']
    result = summarize(page, events)
    (root / 'selector-summary.json').write_text(json.dumps(result, indent=2) + '\n', encoding='utf-8', newline='\n')
    print(json.dumps({name: {key: value for key, value in group.items() if key != 'rows'} for name, group in result['groups'].items()}, indent=2))
