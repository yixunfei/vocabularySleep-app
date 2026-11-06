"""Validate actual worker timestamps returned with successful snapshots."""
import importlib.util
import json
from pathlib import Path
import sys

spec = importlib.util.spec_from_file_location('paired',
    Path(__file__).resolve().parents[1]/'performance_581/summarize_trace.py')
paired = importlib.util.module_from_spec(spec)
spec.loader.exec_module(paired)


def summarize(page, events, records):
    assert page['failure'] is None
    assert len(records) == 2
    backups = paired.learning_spans([e for e in events
        if e.get('name') == 'learning.cold.backup'])
    assert len(backups) == 2
    phases = ['vacuum', 'integrity', 'publish']
    keys = {p+suffix for p in phases for suffix in ['StartMicros','EndMicros']}
    for record in records:
        assert set(record) == keys
        assert all(type(x) is int for x in record.values())
        ordered = [record[p+s] for p in phases for s in ['StartMicros','EndMicros']]
        assert ordered == sorted(ordered)
        assert all(record[p+'StartMicros'] < record[p+'EndMicros'] for p in phases)
    result = {}
    used = set()
    for name in ['enterFullQueue','resumeThroughSavedList']:
        stage, = [s for s in page['stageIntervals'] if s['name'] == name]
        backup, = [b for b in backups
            if stage['startMicros'] <= b['start'] <= b['end'] <= stage['endMicros']]
        index, = [i for i,r in enumerate(records)
            if backup['start'] <= r['vacuumStartMicros'] <=
            r['publishEndMicros'] <= backup['end']]
        assert index not in used
        used.add(index)
        record = records[index]
        durations = {p:record[p+'EndMicros']-record[p+'StartMicros'] for p in phases}
        wall = backup['end']-backup['start']
        result[name] = dict(backupMicros=wall, phasesMicros=durations,
            otherEnvelopeMicros=wall-sum(durations.values()), actualWorkerTimes=record)
    assert len(used) == 2
    return dict(stages=result, limits='Actual worker clock readings transported with '
        'successful result and emitted by parent Extension event; not reconstructed '
        'Timeline samples. Other envelope includes scheduling, opens, sanitization, '
        'close and cleanup; not pure transfer. Single run is not p95.')


if __name__ == '__main__':
    root = Path(sys.argv[1])
    load = lambda n: json.loads((root/n).read_text(encoding='utf-8'))
    result = summarize(load('full-queue-profile.json'),
        load('timeline.json')['traceEvents'], load('snapshot-timings.json'))
    (root/'returned-backup-summary.json').write_text(json.dumps(result,indent=2)+'\n',
        encoding='utf-8', newline='\n')
    print(json.dumps(result,indent=2))
