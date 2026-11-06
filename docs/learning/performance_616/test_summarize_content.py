import unittest
from summarize_content import summarize, NAMES, WORKER


def fixture():
    page = dict(failure=None, stageIntervals=[dict(name='resumeThroughSavedList',
        startMicros=0, endMicros=100)])
    events = [dict(name=WORKER, ph='X', ts=1, dur=90)]
    events += [dict(name=name, ph='X', ts=10+i*10, dur=5)
               for i, name in enumerate(NAMES)]
    return page, events


class ContentSpans(unittest.TestCase):
    def test_valid_selected_spans_ignore_unrelated_broken_snapshot(self):
        page, events = fixture()
        events.append(dict(name='learning.snapshot.integrity', ph='E', ts=50))
        result = summarize(page, events, batches=1)
        self.assertEqual(result['otherWorkerMicros'], 75)

    def test_missing_triplet_rejected(self):
        page, events = fixture()
        with self.assertRaises(AssertionError): summarize(page, events[:-1], batches=1)

    def test_unmatched_selected_event_rejected(self):
        page, events = fixture()
        events.append(dict(name=NAMES[0], ph='E', ts=60))
        with self.assertRaises(AssertionError): summarize(page, events, batches=1)

    def test_overlap_rejected(self):
        page, events = fixture()
        events[1]['dur'] = 20
        with self.assertRaises(AssertionError): summarize(page, events, batches=1)

    def test_cross_boundary_rejected(self):
        page, events = fixture()
        events[0]['dur'] = 20
        with self.assertRaises(AssertionError): summarize(page, events, batches=1)
