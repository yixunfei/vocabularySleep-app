import unittest
from summarize_study import summarize
from test_verify_home import fixture


def trace_fixture():
    page=fixture();events=[]
    for stage in page['stageIntervals']:
        if stage['name'].startswith('repeat-') and stage['name'].endswith('-study'):
            for name,offset in [('learning.today.counts',11),('learning.today.plan',15)]:
                events.append(dict(name=name,ph='X',ts=stage['startMicros']+offset,dur=2))
    return page,events


class StudyTraceValidation(unittest.TestCase):
    def test_complete_pairs_inside_build(self):
        r=summarize(*trace_fixture());self.assertTrue(r['allInsideBuild'])
        self.assertEqual(r['planStats']['count'],25)

    def test_missing_plan_rejected(self):
        p,e=trace_fixture();e.pop()
        with self.assertRaises(AssertionError):summarize(p,e)

    def test_outside_build_not_misreported(self):
        p,e=trace_fixture();e[0]['ts']+=50
        self.assertFalse(summarize(p,e)['allInsideBuild'])
