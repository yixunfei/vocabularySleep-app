import unittest
from verify_answers import validate_samples, validate_frames, stats, validate_receipt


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


def meaning_fixture():
    p = fixture(); p['questionType'] = 'meaning_choice'
    for i, sample in enumerate(p['samples']):
        start = sample['startMicros']-1
        p['stageIntervals'].append(dict(name=f'feedback-{i}', startMicros=start-50,endMicros=start-10))
        p['stagesMicros'][f'feedback-{i}'] = 40
        sample.update(feedbackStartMicros=start-49,feedbackRenderedMicros=20,
                      feedbackReadyMicros=30,renderedMicros=40)
    return p


class MeaningValidation(unittest.TestCase):
    def test_separate_feedback_and_next(self):
        result=validate_samples(meaning_fixture(),list(range(1,102)))
        self.assertEqual(result['feedback']['count'],100)
        self.assertEqual(result['feedback']['p95Micros'],30)
        self.assertTrue(result['feedbackP95Pass'])

    def test_missing_feedback_rejected(self):
        p=meaning_fixture();p['stageIntervals'].pop()
        with self.assertRaises(AssertionError):validate_samples(p,list(range(1,102)))

    def test_feedback_after_next_rejected(self):
        p=meaning_fixture();p['stageIntervals'][-1]['endMicros'] += 100
        with self.assertRaises(AssertionError):validate_samples(p,list(range(1,102)))

    def test_feedback_time_outside_stage_rejected(self):
        p=meaning_fixture();p['samples'][1]['feedbackReadyMicros']=41
        with self.assertRaises(AssertionError):validate_samples(p,list(range(1,102)))

    def test_render_after_ready_rejected(self):
        p=meaning_fixture();p['samples'][1]['renderedMicros']=80
        with self.assertRaises(AssertionError):validate_samples(p,list(range(1,102)))

    def test_threshold_strict_and_outlier_retained(self):
        p=meaning_fixture()
        for i in range(6):
            p['samples'][i]['feedbackRenderedMicros']=100000
            p['samples'][i]['feedbackReadyMicros']=100000
        # Statistics must retain all slow samples rather than trimming them.
        self.assertEqual(stats([s['feedbackReadyMicros'] for s in p['samples']])['p95Micros'],100000)


class SpellingValidation(unittest.TestCase):
    def test_spelling_has_separate_feedback(self):
        p=meaning_fixture();p['questionType']='spelling'
        result=validate_samples(p,list(range(1,102)))
        self.assertEqual(result['questionType'],'spelling')
        self.assertEqual(result['feedback']['count'],100)

    def test_spelling_without_feedback_rejected(self):
        p=fixture();p['questionType']='spelling'
        with self.assertRaises(AssertionError):validate_samples(p,list(range(1,102)))

    def test_unknown_type_rejected(self):
        p=meaning_fixture();p['questionType']='unknown'
        with self.assertRaises(AssertionError):validate_samples(p,list(range(1,102)))


def mixed_fixture():
    p=meaning_fixture();p['questionType']='mixed'
    types=('flashcard','meaning_choice','spelling')
    for i,s in enumerate(p['samples']):
        s.update(resolvedQuestionType=types[i%3],nextQuestionType=types[(i+1)%3])
        if i%3 == 0:
            for k in ['feedbackStartMicros','feedbackRenderedMicros','feedbackReadyMicros']: del s[k]
            p['stageIntervals']=[a for a in p['stageIntervals'] if a['name'] != f'feedback-{i}']
            del p['stagesMicros'][f'feedback-{i}']
    return p


class MixedValidation(unittest.TestCase):
    def test_each_transition_group_has_enough_samples(self):
        r=validate_samples(mixed_fixture(),list(range(1,102)))
        self.assertEqual(r['feedback']['count'],66)
        self.assertEqual([g['ready']['count'] for g in r['bySourceType'].values()],[34,33,33])
        self.assertEqual(r['bySourceType']['spelling']['nextType'],'flashcard')

    def test_wrong_resolved_type_rejected(self):
        p=mixed_fixture();p['samples'][1]['resolvedQuestionType']='flashcard'
        with self.assertRaises(AssertionError):validate_samples(p,list(range(1,102)))

    def test_wrong_next_type_rejected(self):
        p=mixed_fixture();p['samples'][1]['nextQuestionType']='flashcard'
        with self.assertRaises(AssertionError):validate_samples(p,list(range(1,102)))

    def test_receipt_resolved_type_and_preference(self):
        for i,kind in enumerate(['flashcard','meaning_choice','spelling']):
            p=dict(entry=dict(id=4),remembered=True,questionType=kind,
                   objectiveCorrect=None if i==0 else True,
                   recoveryView=dict(defaultQuestionType='mixed'))
            validate_receipt(p,'mixed',i,4)

    def test_receipt_cannot_store_mixed_as_actual_type(self):
        p=dict(entry=dict(id=4),remembered=True,questionType='mixed',
               objectiveCorrect=True,recoveryView=dict(defaultQuestionType='mixed'))
        with self.assertRaises(AssertionError):validate_receipt(p,'mixed',1,4)

    def test_wrong_objective_result_rejected(self):
        p=dict(entry=dict(id=4),remembered=True,questionType='spelling',
               objectiveCorrect=False,recoveryView=dict(defaultQuestionType='mixed'))
        with self.assertRaises(AssertionError):validate_receipt(p,'mixed',2,4)
