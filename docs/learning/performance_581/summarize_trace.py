"""Summarize paired learning spans, retaining nested wall time separately."""
import json
from pathlib import Path
import sys


def learning_spans(events):
    pending, spans = {}, []
    for event in sorted(events, key=lambda e: e.get('ts', 0)):
        name = event.get('name', '')
        if not name.startswith('learning.'):
            continue
        phase = event.get('ph')
        key = (event.get('pid'), event.get('cat'), name,
               event.get('id') if phase in ('b', 'e') else event.get('tid'))
        if phase == 'X':
            spans.append(dict(name=name, start=event['ts'], end=event['ts']+event['dur']))
        elif phase in ('b', 'B'):
            pending.setdefault(key, []).append(event['ts'])
        elif phase in ('e', 'E'):
            assert pending.get(key), ('Unmatched end', event)
            spans.append(dict(name=name, start=pending[key].pop(), end=event['ts']))
    assert not any(pending.values()), 'Unfinished learning spans'
    assert all(s['end'] >= s['start'] for s in spans)
    return spans


def summarize(page, events):
    assert page['failure'] is None
    spans = learning_spans(events)
    assert spans
    stages = {}
    for stage in page['stageIntervals']:
        start, end = stage['startMicros'], stage['endMicros']
        selected = []
        for span in spans:
            overlap = min(end, span['end'])-max(start, span['start'])
            if overlap > 0:
                selected.append(dict(name=span['name'],
                    startOffsetMicros=span['start']-start,
                    durationMicros=span['end']-span['start'],
                    overlapMicros=overlap,
                    crossesBoundary=span['start'] < start or span['end'] > end))
        stages[stage['name']] = dict(durationMicros=end-start, spans=selected)
    return dict(eventCount=len(events), pairedLearningSpans=len(spans), stages=stages,
        limits='Nested spans overlap: do not add durations. Trace adds overhead; '
               'single Windows lifecycle is not operation p95 or CPU percentage.')


if __name__ == '__main__':
    root = Path(sys.argv[1])
    page = json.loads((root/'full-queue-profile.json').read_text(encoding='utf-8'))
    events = json.loads((root/'timeline.json').read_text(encoding='utf-8'))['traceEvents']
    result = summarize(page, events)
    (root/'learning-stage-summary.json').write_text(json.dumps(result, indent=2)+'\n',
        encoding='utf-8', newline='\n')
    print(json.dumps(result, indent=2))
