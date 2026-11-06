import unittest
from summarize_trace import learning_spans, summarize


class TraceTest(unittest.TestCase):
    def test_pair_ids_and_nested_overlap(self):
        events = [dict(name='learning.outer', ph='b', ts=5, id=1),
                  dict(name='learning.inner', ph='X', ts=12, dur=2),
                  dict(name='learning.outer', ph='e', ts=25, id=1)]
        page = dict(failure=None, stageIntervals=[
            dict(name='resume', startMicros=10, endMicros=20)])
        result = summarize(page, events)['stages']['resume']
        self.assertEqual(result['durationMicros'], 10)
        self.assertEqual(sorted(s['overlapMicros'] for s in result['spans']), [2, 10])
        self.assertEqual(sum(s['crossesBoundary'] for s in result['spans']), 1)

    def test_rejects_incomplete_and_wrong_id(self):
        begin = dict(name='learning.read', ph='b', ts=1, id=1)
        with self.assertRaises(AssertionError):
            learning_spans([begin])
        with self.assertRaises(AssertionError):
            learning_spans([begin, dict(name='learning.read', ph='e', ts=2, id=2)])


if __name__ == '__main__':
    unittest.main()
