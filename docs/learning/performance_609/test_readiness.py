import unittest
from readiness import summarize


def fixture():
    return dict(failure=None,samples=[dict(stage=str(i),readyMicros=300,tapReturnedMicros=5,
        selectedObservedMicros=10,rowMountedObservedMicros=20,dialogGoneObservedMicros=290,
        dialogPresentAtReady=False,polls=20) for i in range(25)])


class ReadinessTests(unittest.TestCase):
    def test_valid(self):
        self.assertEqual(summarize(fixture())['samples'][0]['mountedToHitObservedMicros'],280)
        d=fixture();d['samples'][0].update(dialogGoneObservedMicros=None,dialogPresentAtReady=True)
        summarize(d)

    def test_invalid_order_or_missing_observation(self):
        for key,value in [('selectedObservedMicros',None),('selectedObservedMicros',301),
                ('rowMountedObservedMicros',4),('tapReturnedMicros',21),('polls',0),
                ('dialogGoneObservedMicros',None),('dialogGoneObservedMicros',301),
                ('dialogPresentAtReady',True)]:
            d=fixture();d['samples'][0][key]=value
            with self.subTest(key=key),self.assertRaises(AssertionError):summarize(d)

    def test_incomplete(self):
        d=fixture();d['samples'].pop()
        with self.assertRaises(AssertionError):summarize(d)


if __name__=='__main__':unittest.main()
