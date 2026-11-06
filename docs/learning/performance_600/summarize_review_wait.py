"""Attribute the complete Review wait without adding nested/threaded spans."""
import importlib.util
import json
import math
from pathlib import Path
import sys

spec = importlib.util.spec_from_file_location('paired',
    Path(__file__).resolve().parents[1]/'performance_581/summarize_trace.py')
paired = importlib.util.module_from_spec(spec)
spec.loader.exec_module(paired)


def summarize(data, events):
    assert data['failure'] is None
    spans = paired.learning_spans(events)
    origins = {}
    for event in events:
        if event.get('ph') in ('B', 'b', 'X'):
            origins.setdefault((event.get('name'), event.get('ts')), []).append(
                (event.get('pid'), event.get('tid')))
    for span in spans:
        matches = origins[(span['name'], span['start'])]
        assert len(matches) == 1
        span['thread'] = matches[0]
    stage = next(s for s in data['stageIntervals'] if s['name'] == 'open_favorite_review')
    def within(span, parent):
        return parent['start'] <= span['start'] <= span['end'] <= parent['end']
    window = dict(start=stage['startMicros'], end=stage['endMicros'])
    def matching(name, parent, thread=None):
        return [s for s in spans if s['name'] == 'learning.'+name and within(s, parent)
                and (thread is None or s['thread'] == thread)]
    loads = matching('review.load_snapshot', window)
    assert len(loads) == 1
    load = loads[0]
    workers = matching('collection.snapshot_worker', load)
    assert len(workers) == 1
    worker = workers[0]
    batches = matching('collection.snapshot_batch', worker, worker['thread'])
    assert len(batches) == math.ceil(data['favoriteKeys']/100)
    phases = {name: [] for name in ['select', 'decode_compact', 'field_fallback']}
    previous = worker['start']
    for batch in sorted(batches, key=lambda s: s['start']):
        assert previous <= batch['start']
        previous = batch['end']
        children = []
        for name in phases:
            found = matching('full_words.'+name, batch, worker['thread'])
            assert len(found) == 1 if name != 'field_fallback' else len(found) <= 1
            phases[name].extend(found)
            children.extend(found)
        ordered = sorted(children, key=lambda s: s['start'])
        assert all(a['end'] <= b['start'] for a, b in zip(ordered, ordered[1:]))
    preparation = matching('review.prepare', window)
    assert preparation and all(s['start'] >= load['end'] for s in preparation)
    duration = lambda s: s['end']-s['start']
    aggregates = {name: dict(count=len(rows), totalMicros=sum(map(duration, rows)),
        maxMicros=max(map(duration, rows), default=0)) for name, rows in phases.items()}
    return dict(reviewReadyMicros=data['reviewReadyMicros'],
        loadSnapshotMicros=duration(load), workerMicros=duration(worker),
        snapshotEnvelopeOutsideWorkerMicros=duration(load)-duration(worker),
        batchCount=len(batches), batchTotalMicros=sum(map(duration, batches)),
        batchPhases=aggregates, preparationMicros=list(map(duration, preparation)),
        eventCount=len(events), limits='Inclusive wall spans, not CPU samples. '
        'Worker nests inside snapshot; SQL/decode nest inside batches. '
        'Envelope outside worker includes scheduling/transfer/order validation; '
        'it is not a direct measurement of transfer alone. Stage includes settle; '
        'reviewReadyMicros excludes settle. Trace overhead and single runs are not p95.')


if __name__ == '__main__':
    root = Path(sys.argv[1])
    data = json.loads((root/'dense-collection-profile.json').read_text(encoding='utf-8'))
    events = json.loads((root/'timeline.json').read_text(encoding='utf-8'))['traceEvents']
    result = summarize(data, events)
    (root/'review-wait-summary.json').write_text(json.dumps(result, indent=2)+'\n',
        encoding='utf-8', newline='\n')
    print(json.dumps(result, indent=2))
