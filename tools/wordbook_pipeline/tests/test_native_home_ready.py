import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))

from verify_native_home_ready import validate_transitions


class NativeHomeReadyTest(unittest.TestCase):
    def setUp(self):
        names = [f'{prefix}-{page}' for prefix in ('warmup', *(f'repeat-{i}' for i in range(25)))
                 for page in ('study', 'practice')]
        samples, intervals, frames = [], [], []
        for index, name in enumerate(names, start=1):
            start = index * 400000
            end = start + 350000
            ready = 310000 if name == 'repeat-24-study' else 50000
            samples.append(dict(name=name, bookId=1, wordsVersion=2, startMicros=start,
                                tapReturnedMicros=50, readyMicros=ready, sameLoadedScope=True))
            intervals.append(dict(name=name, startMicros=start, endMicros=end))
            frames.append(dict(frameNumber=index, buildMicros=25, rasterMicros=33, deliveredAtMicros=end,
                               timestampsMicros=dict(vsyncStart=start, buildStart=start+5, buildFinish=start+30,
                                                     rasterStart=start+35, rasterFinish=start+68)))
        self.report = dict(bookId=1, wordsVersion=2, summaryText='Today', captureStartMicros=1,
                           warmup=samples[:2], samples=samples[2:], stageIntervals=intervals,
                           stagesMicros=dict.fromkeys(names, 350000), frames=frames)

    def test_distinguishes_percentile_from_a_single_over_budget_sample(self):
        result = validate_transitions(self.report)
        self.assertTrue(result['study']['p95UnderBudget'])
        self.assertFalse(result['study']['allUnderBudget'])
        self.assertEqual(result['study']['buildMicros']['count'], 25)

    def test_requires_frame_timing_in_every_transition(self):
        self.report['frames'].pop(20)
        with self.assertRaisesRegex(AssertionError, 'Missing frame'):
            validate_transitions(self.report)

    def test_rejects_transition_to_different_wordbook(self):
        self.report['samples'][9]['bookId'] = 2
        with self.assertRaises(AssertionError):
            validate_transitions(self.report)
