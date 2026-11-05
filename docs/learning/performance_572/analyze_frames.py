"""Correlate raw frame timestamps with stages and captured engine spans."""
from collections import Counter, defaultdict
import json
from pathlib import Path
import sys


def frame_phase(start, capture_start, intervals):
    if start < capture_start:
        return 'beforeCapture'
    for interval in intervals:
        if interval['startMicros'] <= start < interval['endMicros']:
            return interval['name']
    return 'betweenOrAfterStages'


def spans_from(events):
    stacks, asyncs, spans = defaultdict(list), defaultdict(list), []
    for event in sorted(events, key=lambda e: e.get('ts', 0)):
        phase = event.get('ph')
        thread = (event.get('pid'), event.get('tid'))
        if phase == 'X':
            spans.append(dict(name=event['name'], start=event['ts'],
                              end=event['ts'] + event['dur'], thread=thread))
        elif phase == 'B':
            stacks[thread].append(event)
        elif phase == 'b':
            asyncs[(event.get('pid'), event.get('cat'), event.get('id'))].append(event)
        elif phase in ('E', 'e'):
            pending = (stacks[thread] if phase == 'E' else
                       asyncs[(event.get('pid'), event.get('cat'), event.get('id'))])
            if pending:
                begin = pending.pop()
                spans.append(dict(name=begin['name'], start=begin['ts'],
                                  end=event['ts'], thread=(begin.get('pid'), begin.get('tid'))))
    return spans


def analyze(root):
    page = json.loads((root / 'full-queue-profile.json').read_text())
    assert page['failure'] is None
    events = json.loads((root / 'timeline.json').read_text())['traceEvents']
    spans = spans_from(events)
    # FrameTiming starts at the engine boundary, before Dart's Frame event.
    # Match the actual frame number instead of a nearest-event heuristic.
    engine_frames = {}
    for event in events:
        if event.get('name') == 'Animator::BeginFrame' and event.get('ph') == 'B':
            number = int(event['args']['frame_number'])
            assert number not in engine_frames, ('Duplicate frame number', number)
            engine_frames[number] = event
    assert engine_frames
    groups = defaultdict(list)
    slow = []
    mismatches = 0
    deltas = []
    for frame in page['frames']:
        times = frame['timestampsMicros']
        start, end = times['buildStart'], times['buildFinish']
        assert end - start == frame['buildMicros']
        assert times['rasterFinish'] - times['rasterStart'] == frame['rasterMicros']
        assert frame['deliveredAtMicros'] >= times['rasterFinish']
        phase = frame_phase(start, page['captureStartMicros'], page['stageIntervals'])
        groups[phase].append(frame)
        mismatches += phase != frame['phaseAtDelivery']
        engine = engine_frames[frame['frameNumber']]
        delta = engine['ts'] - start
        thread = (engine.get('pid'), engine.get('tid'))
        deltas.append(abs(delta))
        if max(frame['buildMicros'], frame['rasterMicros']) <= 16667:
            continue
        # Inclusive overlap is diagnostic, not a causal claim or additive cost.
        overlaps = Counter()
        for span in spans:
            if span['thread'] == thread:
                overlap = min(end, span['end']) - max(start, span['start'])
                if overlap > 0:
                    overlaps[span['name']] += overlap
        slow.append({**frame, 'phaseAtBuildStart': phase,
                     'engineFrameStartDeltaMicros': delta,
                     'sameThreadInclusiveOverlapMicros': dict(overlaps.most_common(16))})
    deltas.sort()
    # Check engine / VM monotonic alignment empirically, not by wall clock.
    assert deltas[-1] <= 10, ('Engine timestamp alignment failed', deltas[-1])
    return {
        'frames': len(page['frames']), 'deliveryPhaseMismatches': mismatches,
        'maxFrameStartDeltaMicros': deltas[-1],
        'p95FrameStartDeltaMicros': deltas[(len(deltas) * 95 - 1) // 100],
        'byBuildStart': {name: {
            'frames': len(values),
            'maxBuildMicros': max(f['buildMicros'] for f in values),
            'maxRasterMicros': max(f['rasterMicros'] for f in values),
            'buildsOver16667': sum(f['buildMicros'] > 16667 for f in values),
        } for name, values in groups.items()},
        'slowFrames': slow,
        'limitations': 'Exact Animator frame-number match validates clock alignment. '
            'Phase uses build start; a frame can cross a boundary. '
            'Inclusive same-thread spans overlap and cannot be added. Other-thread GC '
            'and GPU causes are not established. Tracing adds overhead; not p95 proof.',
    }


if __name__ == '__main__':
    root = Path(sys.argv[1])
    result = analyze(root)
    (root / 'frame-attribution.json').write_text(
        json.dumps(result, indent=2) + '\n', encoding='utf-8', newline='\n')
    print(json.dumps({k: v for k, v in result.items() if k != 'slowFrames'}, indent=2))
