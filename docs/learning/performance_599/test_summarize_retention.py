import copy
import unittest
from summarize_retention import CONTENT, summarize


def fixture():
    stages, frames = [], []
    for index, name in enumerate(['free', 'review', 'close']):
        start = index * 1000
        stages.append(dict(name=f'round_1_{name}', startMicros=start, endMicros=start+900))
        frames.append(dict(frameNumber=index, buildMicros=100, rasterMicros=100,
            deliveredAtMicros=start+400, timestampsMicros=dict(buildStart=start+100,
            buildFinish=start+200, rasterStart=start+200, rasterFinish=start+300)))
    return dict(failure=None, requestedRounds=1, mode='profile',
        samples=[dict(round=1, wordCount=50000, fullContentSha256=CONTENT,
                      freeReadyMicros=200, reviewReadyMicros=300)],
        stageIntervals=stages, frames=frames,
        heapObservations=[dict(round=r, rssBytes=1000) for r in [0, 1]],
        rssSamples=[dict(phase='round_1', elapsedMicros=t, rssBytes=1000) for t in [0, 50]],
        initialProcessMaxRssBytes=2000, processMaxRssBytes=2000, limits='fixture')


class RetentionValidation(unittest.TestCase):
    def test_complete_profile_has_no_forced_gc_claim(self):
        self.assertEqual(summarize(fixture())['verifiedRounds'], 1)

    def test_missing_round_or_changed_content_rejected(self):
        for change in ['missing', 'content']:
            data = fixture()
            if change == 'missing': data['samples'] = []
            else: data['samples'][0]['fullContentSha256'] = 'wrong'
            with self.assertRaises(AssertionError): summarize(data)

    def test_duplicate_or_inconsistent_frames_rejected(self):
        data = fixture()
        data['frames'].append(copy.deepcopy(data['frames'][0]))
        with self.assertRaises(AssertionError): summarize(data)
        data = fixture()
        data['frames'][0]['rasterMicros'] += 1
        with self.assertRaises(AssertionError): summarize(data)

    def test_debug_retained_page_rejected(self):
        data = fixture()
        data['mode'] = 'debug'
        for heap in data['heapObservations']:
            heap.update(heapBytesAfterGc=100, classesAfterGc={'_ReviewSessionPageState': 0})
        summarize(data)
        data['heapObservations'][-1]['classesAfterGc']['_ReviewSessionPageState'] = 1
        with self.assertRaises(AssertionError): summarize(data)


if __name__ == '__main__': unittest.main()
