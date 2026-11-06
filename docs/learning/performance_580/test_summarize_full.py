import unittest
from summarize_full import summarize


def fixture():
    frames = []
    for start in [9, 10, 19, 20]:
        frames.append(dict(phaseAtDelivery='enter', deliveredAtMicros=30,
            timestampsMicros=dict(buildStart=start, buildFinish=start+1,
                                  rasterStart=start+2, rasterFinish=start+3),
            buildMicros=1, rasterMicros=1))
    return dict(failure=None, rows=50000, frames=frames, captureStartMicros=10,
        stageIntervals=[dict(name='enter', startMicros=10, endMicros=20)],
        stagesMicros={'enter': 10}, baselineRssBytes=100,
        endProcessMaxRssBytes=300, rssSamples=[dict(rssBytes=200)])


class FrameSummaryTest(unittest.TestCase):
    def test_start_inclusive_end_exclusive_and_before_capture(self):
        result = summarize(fixture())
        groups = result['framesByBuildStart']
        self.assertEqual(groups['beforeCapture']['buildMicros']['count'], 1)
        self.assertEqual(groups['enter']['buildMicros']['count'], 2)
        self.assertEqual(groups['betweenStages']['buildMicros']['count'], 1)
        self.assertEqual(result['deliveryPhaseMismatches'], 2)

    def test_rejects_inconsistent_raw_duration(self):
        data = fixture()
        data['frames'][0]['buildMicros'] = 2
        with self.assertRaises(AssertionError):
            summarize(data)


if __name__ == '__main__':
    unittest.main()
