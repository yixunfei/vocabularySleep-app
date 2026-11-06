import unittest
from summarize_cpu import CONTENT, summarize


def fixture():
    return dict(wordCount=50000, fullContentSha256=CONTENT, round=0,
        startedAtMicros=100, endedAtMicros=200, limits='fixture',
        profile=dict(sampleCount=1, samplePeriod=1000,
            samples=[dict(timestamp=150, stack=[0], vmTag='RegExp_ExecuteMatch')],
            functions=[dict(function={'name':'native'}, resolvedUrl='',
                inclusiveTicks=1, exclusiveTicks=1)]))


class CpuValidation(unittest.TestCase):
    def test_native_tag_is_not_lost_when_no_dart_stack(self):
        result = summarize(fixture())
        self.assertEqual(result['vmTags']['RegExp_ExecuteMatch'], 1)
        self.assertEqual(result['regexStackDepths'], {1:1})
        self.assertEqual(result['applicationInclusive'], [])

    def test_invalid_stack_or_time_is_rejected(self):
        for key, value in [('stack', [5]), ('timestamp', 201)]:
            data = fixture()
            data['profile']['samples'][0][key] = value
            with self.assertRaises(AssertionError): summarize(data)

    def test_partial_content_or_missing_samples_is_rejected(self):
        data = fixture()
        data['wordCount'] = 100
        with self.assertRaises(AssertionError): summarize(data)
        data = fixture()
        data['profile']['samples'] = []
        with self.assertRaises(AssertionError): summarize(data)


if __name__ == '__main__': unittest.main()
