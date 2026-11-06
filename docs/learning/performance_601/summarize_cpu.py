"""Retain VM tags and incomplete native stacks alongside Dart function ticks."""
from collections import Counter
import hashlib
import json
from pathlib import Path
import sys

CONTENT = '5e2103c88123702583fcb6eb78012ac493506d0fa341b716b90b8810df7dbffa'


def summarize(data):
    assert data['wordCount'] == 50000 and data['fullContentSha256'] == CONTENT
    profile = data['profile']
    samples, functions = profile['samples'], profile['functions']
    assert len(samples) == profile['sampleCount'] > 0
    tags, regex_depths = Counter(), Counter()
    for sample in samples:
        assert data['startedAtMicros'] <= sample['timestamp'] <= data['endedAtMicros']
        assert all(0 <= index < len(functions) for index in sample['stack'])
        tags[sample.get('vmTag', 'unknown')] += 1
        if sample.get('vmTag') == 'RegExp_ExecuteMatch':
            regex_depths[len(sample['stack'])] += 1
    def row(function):
        return dict(name=function['function'].get('name'), url=function['resolvedUrl'],
            selfTicks=function['exclusiveTicks'], inclusiveTicks=function['inclusiveTicks'])
    active = [f for f in functions if f['inclusiveTicks'] > 0 or f['exclusiveTicks'] > 0]
    application = [f for f in active if '/vocabularySleep-app/lib/' in f['resolvedUrl']]
    return dict(round=data['round'], fullContentSha256=CONTENT,
        wallMicros=data['endedAtMicros']-data['startedAtMicros'],
        sampleCount=len(samples), samplePeriodMicros=profile['samplePeriod'],
        vmTags=dict(tags), regexStackDepths=dict(regex_depths),
        truncatedSamples=sum(bool(s.get('truncated')) for s in samples),
        topSelf=[row(f) for f in sorted(active, key=lambda f:f['exclusiveTicks'], reverse=True)[:40]],
        applicationInclusive=[row(f) for f in sorted(application,
            key=lambda f:f['inclusiveTicks'], reverse=True)[:30]],
        limits=data['limits']+' Native one-frame stacks cannot be attributed to a Dart caller. '
        'Do not omit native VM tags or sum inclusive ticks.')


if __name__ == '__main__':
    root, output = Path(sys.argv[1]), Path(sys.argv[2])
    result = {'root': str(root), 'runs': [], 'rawArtifacts': []}
    for index in range(2):
        path = root/f'decode-cpu-{index}.json'
        raw = path.read_bytes()
        result['runs'].append(summarize(json.loads(raw)))
        result['rawArtifacts'].append(dict(name=path.name, bytes=len(raw),
            sha256=hashlib.sha256(raw).hexdigest()))
    output.write_text(json.dumps(result, indent=2)+'\n', encoding='utf-8', newline='\n')
    print([(r['wallMicros'], r['sampleCount'], r['vmTags'].get('RegExp_ExecuteMatch', 0))
           for r in result['runs']])
