import unittest
from summarize_startup import summarize


class StartupTraceTest(unittest.TestCase):
    def fixture(self):
        names = ['startup.database', 'startup.task_recovery', 'startup.parallel_services',
                 'startup.settings', 'startup.wordbooks', 'startup.collections',
                 'collections.persist_favorites', 'collections.notify']
        events = [dict(name='learning.'+name,ph='X',ts=100+i*100,dur=50,tid=1)
                  for i,name in enumerate(names)]
        events[-2].update(ts=1000,dur=25000)
        data = dict(failure=None,favoriteKeys=50000,startupStartedAtMicros=0,
                    startupEndedAtMicros=40000,startupTimerTicks=2,
                    startupMaxTimerGapMicros=30000,
                    startupGapsOver20ms=[dict(startMicros=500,endMicros=30500)],
                    frames=[dict(timestampsMicros=dict(buildStart=100),
                                 buildMicros=100,rasterMicros=200)])
        return data,events

    def test_crossing_spans_keep_overlap_separate_from_duration(self):
        data,events=self.fixture()
        events.append(dict(name='GC',ph='X',ts=0,dur=40000,tid=2))
        result=summarize(data,events)
        gap=result['gaps'][0]
        self.assertEqual(gap['durationMicros'],30000)
        self.assertEqual(gap['topCompleteEvents'][0]['overlapMicros'],30000)
        self.assertEqual(gap['topCompleteEvents'][0]['thread'],2)
        self.assertEqual(gap['topCompleteEvents'][1]['overlapMicros'],25000)

    def test_missing_trace_phase_is_not_valid_evidence(self):
        data,events=self.fixture()
        with self.assertRaises(AssertionError):
            summarize(data,events[1:])

    def test_independent_background_load_can_cross_completion(self):
        data,events=self.fixture()
        events.append(dict(name='learning.wordbook.load',ph='X',ts=39000,dur=5000,tid=1))
        result=summarize(data,events)
        self.assertTrue(result['spans'][-1]['crossesCompletion'])

    def test_outside_startup_gap_is_rejected(self):
        data,events=self.fixture()
        data['startupGapsOver20ms'][0]['endMicros']=41000
        with self.assertRaises(AssertionError):
            summarize(data,events)

    def test_partial_settings_breakdown_is_rejected(self):
        data,events=self.fixture()
        events.append(dict(name='learning.string_set.write',ph='X',ts=1500,dur=300,tid=1))
        with self.assertRaises(AssertionError):
            summarize(data,events)

    def test_prepared_utf8_write_is_reported_without_invented_encode_time(self):
        data,events=self.fixture()
        events.append(dict(name='learning.string_set.write_utf8',ph='X',ts=1500,dur=300,tid=1))
        result=summarize(data,events)
        self.assertEqual(result['favoriteSaveBreakdown'],[dict(name='write_utf8',durationMicros=300)])


if __name__=='__main__':
    unittest.main()
