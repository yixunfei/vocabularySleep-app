"""Strictly validate full-content spans; never repair missing snapshot events."""
import importlib.util
import json
from pathlib import Path
import sys

spec = importlib.util.spec_from_file_location(
    'paired', Path(__file__).resolve().parents[1] / 'performance_581/summarize_trace.py')
paired = importlib.util.module_from_spec(spec)
spec.loader.exec_module(paired)
NAMES = ['learning.full_words.select', 'learning.full_words.field_fallback',
         'learning.full_words.decode_compact']
WORKER = 'learning.worker.read_recovery'


def summarize(page, events, batches=500):
    assert page['failure'] is None
    stage, = [s for s in page['stageIntervals'] if s['name'] == 'resumeThroughSavedList']
    selected = [e for e in events if e.get('name') in NAMES + [WORKER]]
    spans = paired.learning_spans(selected)
    worker, = [s for s in spans if s['name'] == WORKER]
    assert stage['startMicros'] <= worker['start'] < worker['end'] <= stage['endMicros']
    content = sorted([s for s in spans if s['name'] in NAMES], key=lambda s: s['start'])
    assert len(content) == batches * 3
    assert [s['name'] for s in content] == NAMES * batches
    assert all(worker['start'] <= s['start'] < s['end'] <= worker['end'] for s in content)
    assert all(a['end'] <= b['start'] for a, b in zip(content, content[1:]))
    groups = {}
    for name in NAMES:
        durations = [s['end'] - s['start'] for s in content if s['name'] == name]
        assert len(durations) == batches
        groups[name] = dict(count=len(durations), sumMicros=sum(durations),
                            maxMicros=max(durations))
    wall = worker['end'] - worker['start']
    return dict(batches=batches, workerReadMicros=wall, phases=groups,
                otherWorkerMicros=wall-sum(g['sumMicros'] for g in groups.values()),
                limits='Selected 500 SQL/field/decode triplets are strictly paired, ordered, '
                'non-overlapping and contained in the worker and recovery stage. '
                'This does not validate the full raw Timeline, which has an unmatched '
                'snapshot event. Backup times come from separate actual worker records; '
                'no missing timestamps are invented. Single sample is not p95.')


if __name__ == '__main__':
    root = Path(sys.argv[1])
    page = json.loads((root / 'full-queue-profile.json').read_text(encoding='utf-8'))
    events = json.loads((root / 'timeline.json').read_text(encoding='utf-8'))['traceEvents']
    result = summarize(page, events)
    (root / 'content-stage-summary.json').write_text(
        json.dumps(result, indent=2) + '\n', encoding='utf-8', newline='\n')
    print(json.dumps(result, indent=2))
