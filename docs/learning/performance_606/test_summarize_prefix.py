import unittest
from summarize_prefix import summarize


def fixture():
    data=dict(failure=None,samples=[],stageIntervals=[],frames=[],captureStartMicros=0,limits='fixture')
    for i in range(40):
        offset=[0,49000][i%2];name=f'jump_{i//2}_{offset}';start=i*100
        data['samples'].append(dict(stage=name,offset=offset,id=1,observedId=1,readyMicros=10,retainedWords=60))
        data['stageIntervals'].append(dict(name=name,startMicros=start,endMicros=start+50))
        data['frames'].append(dict(frameNumber=i,buildMicros=1,rasterMicros=1,deliveredAtMicros=start+5,
            timestampsMicros=dict(buildStart=start+1,buildFinish=start+2,rasterStart=start+3,rasterFinish=start+4)))
    return data


class PrefixSummaryTests(unittest.TestCase):
    def test_valid_sequence_and_p95(self):
        self.assertEqual(summarize(fixture())['readyMicros']['49000']['p95'],10)

    def test_wrong_target_or_unbounded_retention(self):
        for key,value in [('observedId',2),('retainedWords',241),('readyMicros',51)]:
            d=fixture();d['samples'][0][key]=value
            with self.assertRaises(AssertionError):summarize(d)

    def test_missing_stage_or_invalid_frame(self):
        d=fixture();d['stageIntervals'].pop()
        with self.assertRaises(AssertionError):summarize(d)
        d=fixture();d['frames'][0]['buildMicros']=2
        with self.assertRaises(AssertionError):summarize(d)


if __name__=='__main__':unittest.main()
