import unittest
from verify_answers import validate_samples, validate_frames, stats


def fixture():
    samples=[]; intervals=[dict(name='entry',startMicros=0,endMicros=10)]
    for i in range(100):
        start=100+i*1000
        intervals.append(dict(name=f'answer-{i}',startMicros=start,endMicros=start+100))
        samples.append(dict(index=i,wordId=i+1,nextWordId=i+2,sessionId='s',
            observedCursor=i+1,observedReceipts=i+1,startMicros=start+1,
            tapReturnedMicros=2,readyMicros=50+i//10,submissionWaitReturnedMicros=90))
    intervals.append(dict(name='exit',startMicros=100100,endMicros=100200))
    return dict(failure=None,expectedCount=100,wordCount=50000,samples=samples,
        stageIntervals=intervals,stagesMicros={s['name']:s['endMicros']-s['startMicros'] for s in intervals})


class AnswerValidation(unittest.TestCase):
    def test_all_samples_and_nearest_rank(self):
        result=validate_samples(fixture(),list(range(1,102)))
        self.assertEqual(result['ready']['count'],100)
        self.assertEqual(result['ready']['p95Micros'],59)
        self.assertEqual(stats(list(range(1,101)))['p95Micros'],95)

    def test_missing_sample_rejected(self):
        p=fixture();p['samples'].pop()
        with self.assertRaises(AssertionError):validate_samples(p,list(range(1,102)))

    def test_wrong_identity_rejected(self):
        p=fixture();p['samples'][60]['wordId']=1
        with self.assertRaises(AssertionError):validate_samples(p,list(range(1,102)))

    def test_receipt_mismatch_rejected(self):
        p=fixture();p['samples'][4]['observedReceipts']=4
        with self.assertRaises(AssertionError):validate_samples(p,list(range(1,102)))

    def test_invalid_timing_rejected(self):
        p=fixture();p['samples'][2]['readyMicros']=500
        with self.assertRaises(AssertionError):validate_samples(p,list(range(1,102)))


class FrameValidation(unittest.TestCase):
    def page(self):
        return dict(stageIntervals=[dict(name='answer-0',startMicros=100,endMicros=200)],
            frames=[dict(frameNumber=1,phaseAtDelivery='entry',deliveredAtMicros=150,
                buildMicros=10,rasterMicros=12,timestampsMicros=dict(
                    buildStart=110,buildFinish=120,rasterStart=125,rasterFinish=137))])

    def test_build_timestamp_overrides_delivery_label(self):
        result=validate_frames(self.page())
        self.assertEqual(result['count'],1)
        self.assertEqual(result['maxRasterMicros'],12)

    def test_duplicate_frame_rejected(self):
        p=self.page();p['frames'].append(p['frames'][0])
        with self.assertRaises(AssertionError):validate_frames(p)

    def test_inconsistent_duration_rejected(self):
        p=self.page();p['frames'][0]['buildMicros']=11
        with self.assertRaises(AssertionError):validate_frames(p)

    def test_early_delivery_rejected(self):
        p=self.page();p['frames'][0]['deliveredAtMicros']=130
        with self.assertRaises(AssertionError):validate_frames(p)
