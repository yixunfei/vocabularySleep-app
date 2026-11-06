import unittest
from summarize_scattered import summarize, OFFSETS


def fixture():
    data=dict(failure=None,targetSet='scattered',scope='deferred',query='',mode='word',scopeCount=50000,
        samples=[],stageIntervals=[],frames=[],captureStartMicros=0,limits='fixture')
    for i,offset in enumerate(OFFSETS):
        name=f'jump_0_{offset}';start=i*100
        data['samples'].append(dict(stage=name,offset=offset,referenceOffset=offset,actualOffset=offset,
            round=0,prefix=str(i),id=i,observedId=i,readyMicros=10+i,retainedWords=None,bookLoaded=False,mainWordCount=0))
        data['stageIntervals'].append(dict(name=name,startMicros=start,endMicros=start+50))
        data['frames'].append(dict(frameNumber=i,buildMicros=1,rasterMicros=1,deliveredAtMicros=start+5,
            timestampsMicros=dict(buildStart=start+1,buildFinish=start+2,rasterStart=start+3,rasterFinish=start+4)))
    return data


class ScatteredTests(unittest.TestCase):
    def test_valid(self):
        self.assertEqual(summarize(fixture())['readyMicros'],dict(n=25,p50=22,p95=33,maximum=34))

    def test_bad_targets_or_loading(self):
        for key,value in [('id',1),('actualOffset',15000),('offset',0),('referenceOffset',1564),
                ('mainWordCount',1),('bookLoaded',True),('round',1)]:
            d=fixture();d['samples'][0][key]=value
            with self.subTest(key=key),self.assertRaises(AssertionError):summarize(d)
        d=fixture();d['samples'][1].update(id=0,observedId=0)
        with self.assertRaises(AssertionError):summarize(d)

    def test_close_regions(self):
        d=fixture();s=d['samples'][1];s.update(offset=1600,referenceOffset=1600,actualOffset=1600)
        with self.assertRaises(AssertionError):summarize(d)

    def test_bad_frames(self):
        for mutate in [lambda d:d['frames'].clear(),lambda d:d['stageIntervals'].pop(),
                lambda d:d['frames'][0].update(buildMicros=2)]:
            d=fixture();mutate(d)
            with self.assertRaises(AssertionError):summarize(d)
        d=fixture();del d['frames'][0]['timestampsMicros']
        with self.assertRaises(KeyError):summarize(d)


if __name__=='__main__':unittest.main()
