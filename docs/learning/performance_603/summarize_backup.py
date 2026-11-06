"""Validate ordered snapshot spans within both full-queue lifecycle stages."""
import importlib.util
import json
from pathlib import Path
import sys

spec = importlib.util.spec_from_file_location('paired',
    Path(__file__).resolve().parents[1]/'performance_581/summarize_trace.py')
paired = importlib.util.module_from_spec(spec)
spec.loader.exec_module(paired)


def summarize(page, events, stage_names=None):
    assert page['failure'] is None
    stage_names = stage_names or ['enterFullQueue', 'resumeThroughSavedList']
    windows = [s for s in page['stageIntervals'] if s['name'] in stage_names]
    assert len(windows) == len(stage_names)
    # Validate only explicitly requested snapshot stages. An unrelated truncated
    # worker event must not fabricate or invalidate a complete earlier stage.
    names = {'learning.cold.backup', 'learning.snapshot.vacuum',
        'learning.snapshot.integrity', 'learning.snapshot.publish'}
    events = [e for e in events if e.get('name') in names and any(
        s['startMicros'] <= e.get('ts', -1) <= s['endMicros'] for s in windows)]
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
    duration = lambda s: s['end']-s['start']
    result = {}
    for name in stage_names:
        stage, = [s for s in page['stageIntervals'] if s['name'] == name]
        def inside(s, start, end):
            return start <= s['start'] <= s['end'] <= end
        backup, = [s for s in spans if s['name'] == 'learning.cold.backup'
            and inside(s, stage['startMicros'], stage['endMicros'])]
        parts = []
        for phase in ['vacuum', 'integrity', 'publish']:
            part, = [s for s in spans if s['name'] == 'learning.snapshot.'+phase
                and inside(s, backup['start'], backup['end'])]
            parts.append(part)
        assert len({s['thread'] for s in parts}) == 1
        assert all(a['end'] <= b['start'] for a,b in zip(parts,parts[1:]))
        result[name] = dict(stageMicros=stage['endMicros']-stage['startMicros'],
            backupMicros=duration(backup),
            phasesMicros={s['name']:duration(s) for s in parts},
            remainingEnvelopeMicros=duration(backup)-sum(map(duration,parts)))
    return dict(stages=result, eventCount=len(events),
        limits='Sequential subspans are contained in inclusive backup wall time; '
        'remaining envelope includes isolate/open/sanitize/close/cleanup overhead. '
        'It is not pure sanitization or transfer. Single run is not p95.')


if __name__ == '__main__':
    root = Path(sys.argv[1])
    page = json.loads((root/'full-queue-profile.json').read_text(encoding='utf-8'))
    events = json.loads((root/'timeline.json').read_text(encoding='utf-8'))['traceEvents']
    stages = ['enterFullQueue'] if '--entry-only' in sys.argv[2:] else None
    output = summarize(page, events, stages)
    (root/'backup-summary.json').write_text(json.dumps(output,indent=2)+'\n',
        encoding='utf-8', newline='\n')
    print(json.dumps(output,indent=2))
