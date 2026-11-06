"""Align startup timer gaps with paired trace spans; overlaps are not additive."""
import importlib.util
import json
from pathlib import Path
import sys

base = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('paired_trace', base/'performance_581/summarize_trace.py')
paired = importlib.util.module_from_spec(spec)
spec.loader.exec_module(paired)


def summarize(data, events):
    assert data['failure'] is None and data['favoriteKeys'] == 50000
    start, end = data['startupStartedAtMicros'], data['startupEndedAtMicros']
    assert start < end
    spans = [s for s in paired.learning_spans(events) if start <= s['start'] < end]
    required = ['startup.database', 'startup.task_recovery', 'startup.parallel_services',
                'startup.settings', 'startup.wordbooks', 'startup.collections',
                'collections.persist_favorites', 'collections.notify']
    for name in required:
        assert sum(s['name'] == 'learning.'+name for s in spans) == 1, name
        assert next(s for s in spans if s['name'] == 'learning.'+name)['end'] <= end
    gaps = []
    previous = start
    for gap in data['startupGapsOver20ms']:
        a, b = gap['startMicros'], gap['endMicros']
        assert previous <= a < b <= end and b-a > 20000
        previous = b
        overlaps = [dict(name=s['name'], durationMicros=s['end']-s['start'],
                         overlapMicros=min(b, s['end'])-max(a, s['start']))
                    for s in spans if min(b, s['end']) > max(a, s['start'])]
        sync = [dict(name=e['name'], category=e.get('cat'), thread=e.get('tid'),
                     durationMicros=e['dur'],
                     overlapMicros=min(b,e['ts']+e['dur'])-max(a,e['ts']))
                for e in events if e.get('ph') == 'X' and e.get('dur',0)>1000
                and min(b,e['ts']+e['dur']) > max(a,e['ts'])]
        sync.sort(key=lambda x:x['overlapMicros'], reverse=True)
        gaps.append(dict(startOffsetMicros=a-start, durationMicros=b-a,
                         learningSpans=overlaps, topCompleteEvents=sync[:15]))
    if gaps:
        assert abs(max(g['durationMicros'] for g in gaps)-data['startupMaxTimerGapMicros']) < 2000
    frames = [f for f in data['frames'] if start <= f['timestampsMicros']['buildStart'] < end]
    assert frames
    favorite = next(s for s in spans if s['name']=='learning.collections.persist_favorites')
    save_steps=[]
    if any(s['name'].startswith('learning.string_set.') for s in spans):
        prepared=any(s['name']=='learning.string_set.write_utf8'
                     and favorite['start'] <= s['start'] <= s['end'] <= favorite['end'] for s in spans)
        for name in (['write_utf8'] if prepared else ['normalize_sort','encode','write']):
            matches=[s for s in spans if s['name']=='learning.string_set.'+name
                     and favorite['start'] <= s['start'] <= s['end'] <= favorite['end']]
            assert len(matches)==1, ('Incomplete favorite save breakdown',name)
            save_steps.append(dict(name=name,durationMicros=matches[0]['end']-matches[0]['start']))
    return dict(startupMicros=end-start, timerTicks=data['startupTimerTicks'],
                maxTimerGapMicros=data['startupMaxTimerGapMicros'],
                eventCount=len(events), startupFrames=len(frames),
                maxBuildMicros=max(f['buildMicros'] for f in frames),
                maxRasterMicros=max(f['rasterMicros'] for f in frames),
                favoriteSaveBreakdown=save_steps,
                spans=[dict(name=s['name'], startOffsetMicros=s['start']-start,
                            durationMicros=s['end']-s['start'],
                            crossesCompletion=s['end']>end) for s in spans],
                gaps=gaps,
                limits='Nested/async spans overlap. Timer gaps are not CPU duration; '
                       'events on different threads must not be summed. Trace adds overhead. '
                       'This run cannot retroactively attribute PLAN595 gap without its timestamps.')


if __name__ == '__main__':
    root = Path(sys.argv[1])
    data = json.loads((root/'dense-collection-profile.json').read_text(encoding='utf-8'))
    events = json.loads((root/'timeline.json').read_text(encoding='utf-8'))['traceEvents']
    result = summarize(data, events)
    (root/'startup-trace-summary.json').write_text(json.dumps(result,indent=2)+'\n',
                                                  encoding='utf-8', newline='\n')
    print(json.dumps(result,indent=2))
