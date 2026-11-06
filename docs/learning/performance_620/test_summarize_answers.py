import unittest
from summarize_answers import summarize


def fixture():
    page={'samples':[],'stageIntervals':[]};events=[]
    for i in range(100):
        start=i*1000
        page['samples'].append(dict(index=i,startMicros=start,readyMicros=90))
        page['stageIntervals'].append(dict(name=f'answer-{i}',startMicros=start,endMicros=start+100))
        for name,offset,duration in [('writer.acquire',1,9),('submit.roundtrip',20,40),('worker.commit_transaction',21,38),('publish.practice',70,5)]:
            events.append(dict(name='learning.'+name,ph='X',ts=start+offset,dur=duration))
    return page,events


class TraceValidation(unittest.TestCase):
    def test_complete_groups_keep_nested_commit_separate(self):
        result=summarize(*fixture())
        self.assertEqual(result['selectedPairedSpans'],400)
        self.assertEqual(result['stats']['roundtripMicros']['p95Micros'],40)
        self.assertEqual(result['stats']['commitMicros']['p95Micros'],38)

    def test_missing_span_rejected(self):
        p,e=fixture();e.pop()
        with self.assertRaises(AssertionError):summarize(p,e)

    def test_commit_outside_roundtrip_rejected(self):
        p,e=fixture();e[2]['dur']=50
        with self.assertRaises(AssertionError):summarize(p,e)

    def test_stage_boundary_crossing_rejected(self):
        p,e=fixture();e[3]['dur']=40
        with self.assertRaises(AssertionError):summarize(p,e)
