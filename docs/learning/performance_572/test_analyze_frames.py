import unittest

from analyze_frames import frame_phase, spans_from


class AttributionTest(unittest.TestCase):
    def test_delayed_delivery_does_not_change_build_phase(self):
        intervals = [
            {'name': 'enter', 'startMicros': 100, 'endMicros': 200},
            {'name': 'resume', 'startMicros': 300, 'endMicros': 400},
        ]
        # This batch can arrive during resume; classification uses build time.
        expected = {99: 'beforeCapture', 100: 'enter', 199: 'enter',
                    200: 'betweenOrAfterStages', 300: 'resume',
                    400: 'betweenOrAfterStages'}
        for timestamp, phase in expected.items():
            with self.subTest(timestamp=timestamp):
                self.assertEqual(frame_phase(timestamp, 100, intervals), phase)

    def test_nested_and_interleaved_threads_keep_their_spans(self):
        events = [
            {'name': 'build', 'ph': 'B', 'pid': 1, 'tid': 1, 'ts': 10},
            {'name': 'raster', 'ph': 'B', 'pid': 1, 'tid': 2, 'ts': 11},
            {'name': 'layout', 'ph': 'B', 'pid': 1, 'tid': 1, 'ts': 12},
            {'ph': 'E', 'pid': 1, 'tid': 2, 'ts': 13},
            {'ph': 'E', 'pid': 1, 'tid': 1, 'ts': 14},
            {'ph': 'E', 'pid': 1, 'tid': 1, 'ts': 15},
        ]
        self.assertEqual(spans_from(events), [
            {'name': 'raster', 'start': 11, 'end': 13, 'thread': (1, 2)},
            {'name': 'layout', 'start': 12, 'end': 14, 'thread': (1, 1)},
            {'name': 'build', 'start': 10, 'end': 15, 'thread': (1, 1)},
        ])


if __name__ == '__main__':
    unittest.main()
