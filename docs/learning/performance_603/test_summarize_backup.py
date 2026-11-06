import unittest
from summarize_backup import summarize


def fixture():
    page = dict(failure=None,stageIntervals=[])
    events=[]
    for name,offset in [('enterFullQueue',0),('resumeThroughSavedList',1000)]:
        page['stageIntervals'].append(dict(name=name,startMicros=offset,endMicros=offset+500))
        for label,start,duration,tid in [('cold.backup',10,400,1),
            ('snapshot.vacuum',20,100,2),('snapshot.integrity',130,150,2),
            ('snapshot.publish',300,10,2)]:
            events.append(dict(name='learning.'+label,ts=offset+start,dur=duration,
                ph='X',pid=1,tid=tid))
    return page,events


class BackupSummaryTests(unittest.TestCase):
    def test_retains_envelope_without_double_counting(self):
        result=summarize(*fixture())
        self.assertEqual(result['stages']['enterFullQueue']['remainingEnvelopeMicros'],140)

    def test_missing_or_outside_span_rejected(self):
        page,events=fixture()
        with self.assertRaises(ValueError): summarize(page,events[1:])
        events[1]['ts']=450
        with self.assertRaises(ValueError): summarize(page,events)

    def test_cross_thread_and_overlap_rejected(self):
        page,events=fixture();events[2]['tid']=3
        with self.assertRaises(AssertionError): summarize(page,events)

    def test_partial_export_requires_explicit_scope(self):
        page,events=fixture();events=events[:4]+events[4:5]
        with self.assertRaises(ValueError): summarize(page,events)
        self.assertEqual(list(summarize(page,events,['enterFullQueue'])['stages']),
            ['enterFullQueue'])
        page,events=fixture();events[2]['ts']=110
        with self.assertRaises(AssertionError): summarize(page,events)


if __name__ == '__main__': unittest.main()
