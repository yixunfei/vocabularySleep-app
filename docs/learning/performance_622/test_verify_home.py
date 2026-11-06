import unittest
from verify_home import validate


def fixture():
    names=['warmup-study','warmup-practice']+[f'repeat-{i}-{kind}' for i in range(25) for kind in ['study','practice']]
    samples=[];stages=[];frames=[]
    for i,name in enumerate(names):
        start=1000+i*1000
        stages.append(dict(name=name,startMicros=start,endMicros=start+100))
        samples.append(dict(name=name,bookId=1,wordsVersion=2,sameLoadedScope=True,startMicros=start+1,tapReturnedMicros=10,readyMicros=80))
        frames.append(dict(frameNumber=i,buildMicros=10,rasterMicros=10,deliveredAtMicros=start+50,timestampsMicros=dict(buildStart=start+10,buildFinish=start+20,rasterStart=start+30,rasterFinish=start+40)))
    return dict(failure=None,wordCount=50000,bookId=1,wordsVersion=2,warmup=samples[:2],samples=samples[2:],stageIntervals=stages,stagesMicros={s['name']:100 for s in stages},frames=frames)


class HomeValidation(unittest.TestCase):
    def test_two_complete_groups_and_separate_warmup(self):
        r=validate(fixture());self.assertTrue(r['allSamplesPass'])
        self.assertEqual(r['groups']['study']['timing']['count'],25)
        self.assertEqual(len(r['warmup']),2)

    def test_missing_sample_rejected(self):
        p=fixture();p['samples'].pop()
        with self.assertRaises(AssertionError):validate(p)

    def test_changed_scope_rejected(self):
        p=fixture();p['samples'][1]['sameLoadedScope']=False
        with self.assertRaises(AssertionError):validate(p)

    def test_wrong_version_rejected(self):
        p=fixture();p['samples'][1]['wordsVersion']=3
        with self.assertRaises(AssertionError):validate(p)

    def test_bad_timing_rejected(self):
        p=fixture();p['samples'][1]['readyMicros']=200
        with self.assertRaises(AssertionError):validate(p)

    def test_single_slow_sample_fails_max_gate(self):
        p=fixture();s=p['samples'][-1];s['readyMicros']=300000
        stage=p['stageIntervals'][-1];stage['endMicros']=stage['startMicros']+300100
        p['stagesMicros'][s['name']]=300100
        r=validate(p)
        self.assertFalse(r['allSamplesPass'])
        self.assertTrue(r['groups']['practice']['p95Under300ms'])
