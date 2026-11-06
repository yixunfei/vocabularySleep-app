"""Validate every UI sample against the final SQLite ledger; keep all samples."""
import hashlib
import json
import math
from pathlib import Path
import sqlite3
import sys


def stats(values):
    values = sorted(values)
    assert len(values) >= 20
    return dict(count=len(values), minMicros=values[0],
                p50Micros=values[math.ceil(.5*len(values))-1],
                p95Micros=values[math.ceil(.95*len(values))-1], maxMicros=values[-1])


def validate_samples(page, ids):
    assert page['failure'] is None
    assert page['expectedCount'] == 100 and page['wordCount'] == 50000
    samples = page['samples']
    assert len(samples) == 100 and len(ids) >= 101
    intervals = {s['name']: s for s in page['stageIntervals']}
    assert len(intervals) == len(page['stageIntervals'])
    mode = page.get('questionType', 'flashcard')
    assert mode in ('flashcard', 'meaning_choice')
    expected = {'entry', 'exit'} | {f'answer-{i}' for i in range(100)}
    if mode == 'meaning_choice': expected |= {f'feedback-{i}' for i in range(100)}
    assert set(intervals) == expected
    sessions = {s['sessionId'] for s in samples}
    assert len(sessions) == 1 and next(iter(sessions))
    for i, sample in enumerate(samples):
        assert sample['index'] == i
        assert (sample['wordId'], sample['nextWordId']) == (ids[i], ids[i+1])
        assert sample['observedCursor'] == sample['observedReceipts'] == i+1
        times = [sample[k] for k in ['tapReturnedMicros', 'readyMicros',
                                    'submissionWaitReturnedMicros']]
        assert all(type(v) is int and v >= 0 for v in times)
        assert times == sorted(times)
        interval = intervals[f'answer-{i}']
        start, end = interval['startMicros'], interval['endMicros']
        assert start <= sample['startMicros'] <= end
        assert times[-1] <= end-start
        assert page['stagesMicros'][f'answer-{i}'] == end-start
        if i: assert intervals[f'answer-{i-1}']['endMicros'] <= start
        if mode == 'meaning_choice':
            feedback = intervals[f'feedback-{i}']
            fs, fe = feedback['startMicros'], feedback['endMicros']
            assert fs <= sample['feedbackStartMicros'] <= fe <= start
            if i: assert intervals[f'answer-{i-1}']['endMicros'] <= fs
            rendered, ready = sample['feedbackRenderedMicros'], sample['feedbackReadyMicros']
            assert type(rendered) is int and type(ready) is int
            assert 0 <= rendered <= ready <= fe-fs
            assert page['stagesMicros'][f'feedback-{i}'] == fe-fs
            assert times[0] <= sample['renderedMicros'] <= times[1]
    ready = stats([s['readyMicros'] for s in samples])
    feedback = stats([s['feedbackReadyMicros'] for s in samples]) if mode == 'meaning_choice' else None
    return dict(sessionId=next(iter(sessions)), questionType=mode, ready=ready,
                feedback=feedback, feedbackP95Pass=feedback['p95Micros'] < 100000 if feedback else None,
                submissionWaitReturned=stats([s['submissionWaitReturnedMicros'] for s in samples]),
                thresholdMicros=100000, desktopSampleP95Pass=ready['p95Micros'] < 100000,
                firstSample=samples[0], pageBoundarySamples=samples[58:62],
                limits='Nearest-rank statistics, no warmup removal. Windows/no-dialog; flashcard '
                'or meaning_choice according to questionType; no physical Android claim. 16ms readiness '
                'polling is an observation upper bound; wait return is not exact commit time.')


def validate_frames(page):
    seen = set(); frames = []
    intervals = [s for s in page['stageIntervals'] if s['name'].startswith('answer-')]
    for frame in page['frames']:
        key = frame['frameNumber']; assert key not in seen; seen.add(key)
        t = frame['timestampsMicros']
        assert t['buildFinish']-t['buildStart'] == frame['buildMicros']
        assert t['rasterFinish']-t['rasterStart'] == frame['rasterMicros']
        assert frame['deliveredAtMicros'] >= t['rasterFinish']
        matching = [s for s in intervals if s['startMicros'] <= t['buildStart'] < s['endMicros']]
        assert len(matching) <= 1
        if matching: frames.append(frame)
    assert frames
    return dict(count=len(frames), slowBuild=sum(f['buildMicros']>16667 for f in frames),
                slowRaster=sum(f['rasterMicros']>16667 for f in frames),
                maxBuildMicros=max(f['buildMicros'] for f in frames),
                maxRasterMicros=max(f['rasterMicros'] for f in frames))


def verify(root, source):
    page = json.loads((root/'answer-repeat-profile.json').read_text(encoding='utf-8'))
    db = sqlite3.connect((root/'support/vocabulary.db').as_uri()+'?mode=ro', uri=True)
    try:
        ids = [r[0] for r in db.execute('SELECT id FROM words ORDER BY sort_index,id')]
        assert len(ids) == 50000
        result = validate_samples(page, ids)
        sid = result['sessionId']
        assert db.execute('SELECT session_id,total,cursor FROM practice_sessions').fetchall() == [(sid,50000,100)]
        queue = [r[0] for r in db.execute('SELECT word_id FROM practice_session_queue ORDER BY question_index')]
        assert queue == ids
        definition, status = db.execute('SELECT definition_json,status FROM practice_session_recovery').fetchone()
        assert status == 'paused' and [w['id'] for w in json.loads(definition)['queue']] == ids
        receipts = db.execute('SELECT session_id,question_index,payload FROM practice_answer_receipts ORDER BY question_index').fetchall()
        assert len(receipts) == 100
        for i,(owner,index,payload) in enumerate(receipts):
            data = json.loads(payload)
            assert owner == sid and index == i and data['entry']['id'] == ids[i]
            assert data['remembered'] is True
            assert data['questionType'] == result['questionType']
            if result['questionType'] == 'meaning_choice': assert data['objectiveCorrect'] is True
        events = db.execute('SELECT word_id FROM word_memory_events ORDER BY id').fetchall()
        assert [e[0] for e in events] == ids[:100]
        assert db.execute('SELECT count(*) FROM practice_writer_lease').fetchone() == (0,)
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
    finally: db.close()
    sha = hashlib.sha256(source.read_bytes()).hexdigest()
    assert sha == page['sourceSha256'] == '33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d'
    if result['questionType'] == 'meaning_choice':
        feedback_page = dict(page, stageIntervals=[dict(s, name=s['name'].replace('feedback-', 'answer-'))
            for s in page['stageIntervals'] if s['name'].startswith('feedback-')])
        result['feedbackFrames'] = validate_frames(feedback_page)
    result.update(answerFrames=validate_frames(page), sourceSha256=sha,
                  durableAnswers=100, completeQueue=50000, integrity='ok',
                  viewport=page['viewport'], initialRetainedWords=page['initialRetainedWords'],
                  finalRetainedWords=page['finalRetainedWords'])
    return result


if __name__ == '__main__':
    root = Path(sys.argv[1]); result = verify(root, Path(sys.argv[2]))
    (root/'answer-repeat-summary.json').write_text(json.dumps(result,indent=2)+'\n',
        encoding='utf-8', newline='\n')
    print(json.dumps(result,indent=2))
