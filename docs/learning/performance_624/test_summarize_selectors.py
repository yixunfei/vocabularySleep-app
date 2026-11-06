import copy
import unittest
from summarize_selectors import summarize


class SelectorSummaryTest(unittest.TestCase):
    def setUp(self):
        self.page = {'stageIntervals': [
            {'name': 'repeat-0-study', 'startMicros': 0, 'endMicros': 100},
            {'name': 'repeat-0-practice', 'startMicros': 100, 'endMicros': 200}]}
        self.events = [
            {'name': 'learning.selector.' + name + '.capture', 'ph': phase,
             'ts': timestamp, 'pid': 1, 'tid': 1}
            for name, start in [('study', 10 + i * 3) for i in range(20)] + [('practice', 110 + i * 3) for i in range(20)]
            for phase, timestamp in [('B', start), ('E', start + 2)]]

    def test_complete(self):
        result = summarize(self.page, self.events, repeats=1)
        self.assertEqual(result['groups']['study']['repeatCaptureStats']['p95Micros'], 2)

    def test_missing_selector_rejected(self):
        with self.assertRaises(AssertionError):
            summarize(self.page, self.events[:2], repeats=1)

    def test_unclosed_span_rejected(self):
        with self.assertRaises((AssertionError, ValueError)):
            summarize(self.page, self.events[:-1], repeats=1)

    def test_outside_stage_rejected(self):
        events = copy.deepcopy(self.events)
        for event in events[:40]:
            event['ts'] += 800
        with self.assertRaises(AssertionError):
            summarize(self.page, events, repeats=1)

    def test_cross_boundary_rejected(self):
        events = copy.deepcopy(self.events)
        events[39]['ts'] = 101
        with self.assertRaises(AssertionError):
            summarize(self.page, events, repeats=1)

    def test_multiple_captures_retained(self):
        events = copy.deepcopy(self.events)
        extra = copy.deepcopy(events[:2])
        for event in extra:
            event['ts'] += 80
        result = summarize(self.page, sorted(events + extra, key=lambda e: e['ts']), repeats=1)
        self.assertEqual(result['groups']['study']['repeatCaptureStats']['count'], 21)


if __name__ == '__main__':
    unittest.main()
