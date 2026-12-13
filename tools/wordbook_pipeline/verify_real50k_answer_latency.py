"""Independently check a repeated canonical 50k answer-latency run."""

import argparse
import hashlib
import json
from pathlib import Path

from verify_projected_real50k import PACKAGE_SHA, SOURCE_SHA, inspect_run, load_fixture


def _stats(samples):
    ordered = sorted(samples)
    end = len(ordered) - 1
    return dict(count=len(ordered), minMicros=ordered[0],
                p50Micros=ordered[int(end * .5 + .5)],
                p95Micros=ordered[int(end * .95 + .5)], maxMicros=ordered[end])


def review_samples(practice, resume_answers, first_elapsed):
    samples = practice['answerSamples']
    assert len(samples) == resume_answers
    fields = ('tapReturnedMicros', 'headwordBuiltMicros', 'viewportWorkMicros', 'answerScrollRequired')
    split = any(set(fields) & row.keys() for row in samples)
    for position, row in enumerate(samples, start=1):
        assert row['questionIndex'] == position
        interactive, settled = row['interactiveMicros'], row['settledMicros']
        assert type(interactive) is int and type(settled) is int and 0 < interactive <= settled
        if split:
            tap, word, viewport, scrolled = (row[key] for key in fields)
            assert all(type(value) is int for value in (tap, word, viewport))
            assert 0 <= tap <= word and 0 <= viewport <= interactive-word
            assert type(scrolled) is bool and (scrolled or viewport == 0)
    assert samples[0]['settledMicros'] <= first_elapsed
    later = samples[1:]
    result = dict(firstAfterReopen=samples[0], followingInteractive=_stats([r['interactiveMicros'] for r in later]),
                  followingSettled=_stats([r['settledMicros'] for r in later]),
                  followingWaitAfterInteractive=_stats([r['settledMicros'] - r['interactiveMicros'] for r in later]),
                  allInteractive=_stats([r['interactiveMicros'] for r in samples]))
    if split:
        result['followingReadiness'] = dict(
            tap=_stats([r['tapReturnedMicros'] for r in later]),
            tapReturnToHeadword=_stats([r['headwordBuiltMicros'] - r['tapReturnedMicros'] for r in later]),
            headwordToInteractive=_stats([r['interactiveMicros'] - r['headwordBuiltMicros'] for r in later]),
            viewportWork=_stats([r['viewportWorkMicros'] for r in later]),
            answersRequiringScroll=sum(r['answerScrollRequired'] for r in later),
        )
    return result


def _trace_intervals(events, name):
    starts = {}
    intervals = []
    for event in events:
        if event['name'] != name:
            continue
        task = event['id']
        if event['ph'] == 'b':
            assert task not in starts
            starts[task] = event
        elif event['ph'] == 'e':
            begin = starts.pop(task)
            assert begin['ts'] <= event['ts']
            intervals.append((begin, event))
    assert not starts, name
    return sorted(intervals, key=lambda pair: pair[0]['ts'])


def _engine_frame(capture, scope, published, post_frame, interactive, used_frames):
    (marker,) = [event['ts'] for event in scope if event['name'] == 'learning.pinned.question_build']
    assert capture['captureStartMicros'] <= published <= marker <= post_frame
    frames = capture['frames']
    (frame,) = [
        row for row in frames
        if row['timestampsMicros']['buildStart'] <= marker <= row['timestampsMicros']['buildFinish']
    ]
    number = frame['frameNumber']
    assert type(number) is int and number not in used_frames
    used_frames.add(number)
    stamps = frame['timestampsMicros']
    vsync, start, finish, raster_start, raster_finish = (
        stamps[key] for key in ('vsyncStart', 'buildStart', 'buildFinish', 'rasterStart', 'rasterFinish')
    )
    assert all(type(value) is int for value in (vsync, start, finish, raster_start, raster_finish))
    assert published <= start and vsync <= start <= marker <= finish <= raster_start <= raster_finish
    assert raster_finish <= frame['deliveredAtMicros']
    assert finish - start == frame['buildMicros'] and raster_finish - raster_start == frame['rasterMicros']
    return dict(
        engineFrameNumber=number,
        publishToBuildMicros=start-published,
        engineVsyncToBuildMicros=start-vsync,
        engineBuildMicros=finish-start,
        engineBuildToRasterMicros=raster_start-finish,
        engineRasterMicros=raster_finish-raster_start,
        publishToRasterFinishMicros=raster_finish-published,
        rasterFinishToObservedInteractiveMicros=interactive-raster_finish,
    )


def review_trace(raw, samples, pid, *, profile_frames=False):
    trace = json.loads(raw)
    if trace.get('collector') == 'dart_isolate':
        assert trace['pid'] == pid
        events = trace['traceEvents']
    else:
        events = [event for event in trace['traceEvents'] if event['pid'] == pid]
    capture = trace.get('engineFrames')
    assert (capture is not None) is profile_frames
    if profile_frames:
        assert trace['collector'] == 'dart_isolate'
    used_frames = set()
    traces = _trace_intervals(events, 'learning.probe.answer')
    assert len(traces) == len(samples)
    timings = []
    for index, (sample, (start, end)) in enumerate(zip(samples, traces)):
        assert str(start['args']['questionIndex']) == str(sample['questionIndex'])
        began, ended = start['ts'], end['ts']
        if index:
            assert traces[index - 1][1]['ts'] <= began
        scope = [event for event in events if began <= event.get('ts', -1) <= ended]
        ((commit_start, commit_end),) = _trace_intervals(scope, 'learning.pinned.answer_commit')
        ((read_start, read_end),) = _trace_intervals(scope, 'learning.pinned.prepare_question')
        (tapped,) = [event['ts'] for event in scope if event['name'] == 'learning.probe.tap_returned']
        (published,) = [event['ts'] for event in scope if event['name'] == 'learning.pinned.question_published']
        (frame,) = [event['ts'] for event in scope if event['name'] == 'learning.pinned.question_frame']
        (interactive,) = [event['ts'] for event in scope if event['name'] == 'learning.probe.interactive']
        cs, ce, rs, re = (event['ts'] for event in (commit_start, commit_end, read_start, read_end))
        assert began <= cs <= ce <= rs <= re <= published <= frame <= interactive <= ended
        assert began <= tapped <= interactive
        engine = _engine_frame(capture, scope, published, frame, interactive, used_frames) if profile_frames else {}
        if profile_frames:
            engine['answerToRasterFinishMicros'] = published - began + engine['publishToRasterFinishMicros']
        timings.append(dict(questionIndex=sample['questionIndex'],
                            beforeCommitMicros=cs-began, commitMicros=ce-cs,
                            afterCommitToReadMicros=rs-ce, readMicros=re-rs,
                            afterReadToPublishMicros=published-re,
                            publishToFrameMicros=frame-published,
                            frameToObservedInteractiveMicros=interactive-frame,
                            tracedInteractiveMicros=interactive-began, **engine))
    return dict(sha256=hashlib.sha256(raw).hexdigest(), samples=timings, firstAfterReopen=timings[0],
                following={key: _stats([row[key] for row in timings[1:]])
                           for key in timings[0] if key not in ('questionIndex', 'engineFrameNumber')})


def main():
    if not __debug__:
        raise RuntimeError('run verification with Python assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    for argument in ('source', 'package', 'run', 'out'):
        parser.add_argument(f'--{argument}', type=Path, required=True)
    parser.add_argument('--platform', choices=('windows', 'android'), required=True)
    parser.add_argument('--answers', type=int, choices=range(2, 33), required=True)
    parser.add_argument('--timeline', type=Path)
    parser.add_argument('--profile-frames', action='store_true')
    args = parser.parse_args()
    if args.profile_frames and (args.platform != 'android' or not args.timeline):
        parser.error('--profile-frames requires Android and a timeline')
    build_mode = 'profile' if args.profile_frames else 'debug'
    source, package, root = (path.resolve(strict=True) for path in (args.source, args.package, args.run))
    manifest, expected = load_fixture(source, package)
    run = inspect_run(root, args.platform, package, manifest, expected, 'canonical',
                      resume_answers=args.answers, build_mode=build_mode)
    reopen = run['phases']['reopen']
    distribution = review_samples(reopen['practice'], args.answers,
                                  reopen['elapsedMicros']['answerAndNextQuestion'])
    result = dict(format='wordbook.real50k.native-answer-latency.v1', platform=args.platform,
                  sourceSha256=SOURCE_SHA, packageSha256=PACKAGE_SHA, isolated=True,
                  buildMode=build_mode, physicalAndroidDeviceTested=False,
                  releaseAllowed=False, realUserMigrationAllowed=False,
                  distribution=distribution, **run)
    if args.timeline:
        result['answerTrace'] = review_trace(args.timeline.read_bytes(), reopen['practice']['answerSamples'],
                                             reopen['pid'], profile_frames=args.profile_frames)
    with args.out.open('x', encoding='utf-8', newline='\n') as stream:
        json.dump(result, stream, ensure_ascii=False, indent=2, sort_keys=True)
        stream.write('\n')
    print(json.dumps(result['answerTrace']['following'] if args.timeline else distribution))


if __name__ == '__main__':
    main()
