import unittest
from summarize_backup import summarize


def fixture():
    page=dict(failure=None,stageIntervals=[]);events=[];records=[]
    for name,offset in [('enterFullQueue',0),('resumeThroughSavedList',1000)]:
        page['stageIntervals'].append(dict(name=name,startMicros=offset,endMicros=offset+500))
        events.append(dict(name='learning.cold.backup',ph='X',ts=offset+10,dur=400))
        records.append({p+s:offset+t for p,a,b in [('vacuum',20,120),
            ('integrity',130,280),('publish',300,310)]
            for s,t in [('StartMicros',a),('EndMicros',b)]})
    return page,events,records


class ReturnedBackupTests(unittest.TestCase):
    def test_both_stages_have_actual_ordered_timestamps(self):
        result=summarize(*fixture())
        self.assertEqual(result['stages']['resumeThroughSavedList']['otherEnvelopeMicros'],140)

    def test_missing_duplicate_or_outside_record_rejected(self):
        p,e,r=fixture()
        with self.assertRaises(AssertionError):summarize(p,e,r[:1])
        with self.assertRaises(ValueError):summarize(p,e,[r[0],r[0]])
        r[1]['publishEndMicros']=1800
        with self.assertRaises(ValueError):summarize(p,e,r)

    def test_overlapping_or_non_integer_readings_rejected(self):
        p,e,r=fixture();r[0]['integrityStartMicros']=100
        with self.assertRaises(AssertionError):summarize(p,e,r)
        p,e,r=fixture();r[0]['vacuumStartMicros']='20'
        with self.assertRaises(AssertionError):summarize(p,e,r)


if __name__=='__main__':unittest.main()
