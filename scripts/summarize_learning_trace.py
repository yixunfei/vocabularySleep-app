"""Summarize opt-in native learning traces; inclusive spans are not additive."""
import argparse
import json
from collections import defaultdict
from pathlib import Path


def stats(values):
    ordered = sorted(values)
    def percentile(q):
        return ordered[int((len(ordered) - 1) * q + .5)]
    return dict(count=len(values), minMicros=ordered[0], p50Micros=percentile(.5),
                p95Micros=percentile(.95), maxMicros=ordered[-1])


def summarize(root):
    events = json.loads((root / 'timeline.json').read_text(encoding='utf-8'))['traceEvents']
    events.sort(key=lambda event: event.get('ts', 0))
    page = json.loads((root / 'page-profile.json').read_text(encoding='utf-8'))
    stacks, asynchronous = defaultdict(list), defaultdict(list)
    spans = []
    unmatched = 0
    for event in events:
        phase = event.get('ph')
        thread = (event.get('pid'), event.get('tid'))
        if phase == 'X':
            spans.append(dict(name=event['name'], start=event['ts'], end=event['ts'] + event['dur'], thread=thread))
        elif phase == 'B':
            stacks[thread].append(event)
        elif phase == 'E':
            if stacks[thread]:
                start = stacks[thread].pop()
                spans.append(dict(name=start['name'], start=start['ts'], end=event['ts'], thread=thread))
            else:
                unmatched += 1
        elif phase == 'b':
            asynchronous[(event.get('pid'), event.get('cat'), event.get('id'))].append(event)
        elif phase == 'e':
            pending = asynchronous[(event.get('pid'), event.get('cat'), event.get('id'))]
            start = pending.pop() if pending else None
            if start:
                spans.append(dict(name=start['name'], start=start['ts'], end=event['ts'], thread=thread))
            else:
                unmatched += 1
    grouped = defaultdict(list)
    for span in spans:
        grouped[span['name']].append(span['end'] - span['start'])
    stages = {name: stats(values) for name, values in grouped.items() if name.startswith('learning.')}
    if not stages:
        raise ValueError('Missing learning stages; compile with LEARNING_PERFORMANCE_TRACE=true')
    unfinished_learning = [event['name']
                           for pending in [*stacks.values(), *asynchronous.values()]
                           for event in pending
                           if event.get('name', '').startswith('learning.')]
    if unfinished_learning:
        raise ValueError(f'Unfinished learning stages: {unfinished_learning}')
    coverage = {name: stages.get(name, {}).get('count', 0) for name in ['learning.worker.commit_transaction', 'learning.page.round', 'learning.cold.backup']}
    expected = [page['receipts'], page['history'], page['history'] if page.get('coldCycles') else 1]
    if list(coverage.values()) != expected:
        raise ValueError(f'Trace coverage incomplete: {coverage}; expected {expected}')
    warm_rounds = sorted((s for s in spans if s['name'] == 'learning.page.round'), key=lambda s: s['start'])[5:]
    warm = defaultdict(list)
    for span in spans:
        if span['name'].startswith('learning.') and any(span['start'] >= r['start'] and span['end'] <= r['end'] for r in warm_rounds):
            warm[span['name']].append(span['end'] - span['start'])
    frames = sorted(page['frames'], key=lambda f: f['buildMicros'], reverse=True)[:10]
    for frame in frames:
        overlaps = [s for s in spans if s['start'] >= frame['buildStart'] and s['end'] <= frame['buildEnd']]
        frame['containedSpans'] = sorted(overlaps, key=lambda s: s['end'] - s['start'], reverse=True)[:15]
    top = sorted(grouped, key=lambda n: sum(grouped[n]), reverse=True)[:30]
    return {'coverage': coverage, 'events': len(events), 'unmatchedEnds': unmatched,
            'unfinishedLearningStages': unfinished_learning,
            'unfinishedSync': sum(map(len, stacks.values())), 'unfinishedAsync': sum(map(len, asynchronous.values())),
            'stages': stages, 'stagesAfterFiveWarmupRounds': {n: stats(v) for n, v in warm.items()}, 'topInclusiveSpans': {n: {**stats(grouped[n]), 'totalMicros': sum(grouped[n])} for n in top},
            'slowBuildFrames': frames,
            'note': 'Inclusive nested spans overlap; do not sum them as exclusive CPU costs. Frame matches require the same monotonic clock.'}


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('root', type=Path)
    args = parser.parse_args()
    result = summarize(args.root)
    (args.root / 'trace-summary.json').write_text(json.dumps(result, indent=2), encoding='utf-8')
    print(json.dumps({'events': result['events'], 'stages': result['stages'],
                      'unmatchedEnds': result['unmatchedEnds']}, indent=2))
