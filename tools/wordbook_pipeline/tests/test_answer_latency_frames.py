import copy
import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))

from verify_real50k_answer_latency import _engine_frame
from verify_real50k_profile_repeats import summarize_rounds


class AnswerFrameTest(unittest.TestCase):
  def setUp(self):
    self.scope = [dict(name='learning.pinned.question_build', ts=135)]
    self.frame = dict(
      frameNumber=7, deliveredAtMicros=300, buildMicros=20, rasterMicros=30,
      timestampsMicros=dict(vsyncStart=110, buildStart=120, buildFinish=140,
                            rasterStart=150, rasterFinish=180),
    )
    self.capture = dict(captureStartMicros=90, frames=[self.frame])

  def test_uses_frame_containing_the_question_build(self):
    unrelated = dict(self.frame, frameNumber=6, timestampsMicros=dict(
      self.frame['timestampsMicros'], buildStart=105, buildFinish=110,
    ))
    self.capture['frames'].insert(0, unrelated)
    result = _engine_frame(self.capture, self.scope, 100, 147, 170, set())
    self.assertEqual(result, dict(
      engineFrameNumber=7, publishToBuildMicros=20, engineVsyncToBuildMicros=10,
      engineBuildMicros=20, engineBuildToRasterMicros=10, engineRasterMicros=30,
      publishToRasterFinishMicros=80, rasterFinishToObservedInteractiveMicros=-10,
    ))

  def test_rejects_missing_ambiguous_or_reused_frames(self):
    for frames in ([], [self.frame, dict(self.frame, frameNumber=6)]):
      with self.subTest(frames=frames), self.assertRaises(ValueError):
        _engine_frame(dict(self.capture, frames=frames), self.scope, 100, 147, 190, set())
    with self.assertRaises(AssertionError):
      _engine_frame(self.capture, self.scope, 100, 147, 190, {7})

  def test_rejects_raster_finish_after_report_delivery(self):
    broken = copy.deepcopy(self.capture)
    broken['frames'][0]['deliveredAtMicros'] = 170
    with self.assertRaises(AssertionError):
      _engine_frame(broken, self.scope, 100, 147, 190, set())


class ProfileRepeatTest(unittest.TestCase):
  def test_independent_rounds_keep_initial_answer_out_of_following_distribution(self):
    def run(label):
      device = dict(avd='profile', api='37', abi='x86_64', runtimeCommit='fixed', bootId=label)
      database = dict(queue=50000, receipts=31, events=31,
                      applicationSha256=label, orderedItemIdentitySha256='fixed')
      measurements = dict(interactiveMicros=80, rasterFinishMicros=85, commitMicros=20,
                          buildMicros=10, rasterMicros=5)
      first = dict(measurements, interactiveMicros=1000)
      return dict(device=device, closedDatabase=database, sessionId=label,
                  traceSha256=label, samples=[first, *(dict(measurements) for _ in range(29))])

    first, second = run('one'), run('two')
    for sample in second['samples'][-3:]:
      sample['interactiveMicros'] = 200
    result = summarize_rounds([first, second])
    self.assertEqual(result['interactiveMicros']['count'], 58)
    self.assertEqual(result['interactiveMicros']['p95Micros'], 200)
    self.assertEqual(result['interactiveMicros']['maxMicros'], 200)
    with self.assertRaises(AssertionError):
      summarize_rounds([first, first])
    second['closedDatabase']['orderedItemIdentitySha256'] = 'different'
    with self.assertRaises(AssertionError):
      summarize_rounds([first, second])
