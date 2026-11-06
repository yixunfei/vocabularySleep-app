import unittest
from summarize_review_wait import summarize


def fixture():
    def event(name, start, end, thread):
        return dict(name='learning.'+name, ts=start, dur=end-start, ph='X', pid=1, tid=thread)
    data = dict(failure=None, favoriteKeys=100, reviewReadyMicros=950,
        stageIntervals=[dict(name='open_favorite_review', startMicros=0, endMicros=1000)])
    events = [event('review.load_snapshot', 10, 800, 1),
        event('collection.snapshot_worker', 20, 750, 2),
        event('collection.snapshot_batch', 30, 700, 2),
        event('full_words.select', 40, 300, 2),
        event('full_words.decode_compact', 301, 690, 2),
        event('review.prepare', 810, 900, 1)]
    return data, events


class WaitValidation(unittest.TestCase):
    def test_nested_wall_spans_remain_separate(self):
        report = summarize(*fixture())
        self.assertEqual(report['workerMicros'], 730)
        self.assertEqual(report['snapshotEnvelopeOutsideWorkerMicros'], 60)
        self.assertEqual(report['batchPhases']['select']['totalMicros'], 260)

    def test_missing_batch_or_decode_rejected(self):
        for name in ['collection.snapshot_batch', 'full_words.decode_compact']:
            data, events = fixture()
            events = [e for e in events if e['name'] != 'learning.'+name]
            with self.assertRaises(AssertionError): summarize(data, events)

    def test_cross_thread_or_overlapping_children_rejected(self):
        data, events = fixture()
        events[4]['tid'] = 3
        with self.assertRaises(AssertionError): summarize(data, events)
        data, events = fixture()
        events[4]['ts'] = 200
        with self.assertRaises(AssertionError): summarize(data, events)

    def test_incomplete_trace_rejected(self):
        data, events = fixture()
        events[0]['ph'] = 'B'
        with self.assertRaises(AssertionError): summarize(data, events)


if __name__ == '__main__': unittest.main()
