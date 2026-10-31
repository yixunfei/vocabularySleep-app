import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('trace_summary', Path(__file__).parents[1] / 'summarize_learning_trace.py')
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class TraceSummaryTests(unittest.TestCase):
    def fixture(self, root):
        # Nested async scopes share an ID, as Flutter Frame/Animate do.
        events = [
            dict(ph='b', name='learning.page.round', id='a', cat='Dart', pid=1, tid=1, ts=1),
            dict(ph='b', name='nested', id='a', cat='Dart', pid=1, tid=1, ts=2),
            dict(ph='e', name='nested', id='a', cat='Dart', pid=1, tid=1, ts=3),
            dict(ph='e', name='learning.page.round', id='a', cat='Dart', pid=1, tid=1, ts=9),
            dict(ph='X', name='learning.worker.commit_transaction', pid=1, tid=2, ts=4, dur=2),
            dict(ph='X', name='learning.cold.backup', pid=1, tid=1, ts=0, dur=1),
        ]
        (root/'timeline.json').write_text(json.dumps({'traceEvents': events}))
        (root/'page-profile.json').write_text(json.dumps({'receipts': 1, 'history': 1, 'frames': []}))

    def test_nested_async_keeps_outer_scope_and_coverage(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp); self.fixture(root)
            result = module.summarize(root)
            self.assertEqual(result['stages']['learning.page.round']['p50Micros'], 8)
            self.assertEqual(result['unmatchedEnds'], 0)
            self.assertEqual(result['unfinishedAsync'], 0)

    def test_ring_truncation_cannot_produce_successful_report(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp); self.fixture(root)
            page = json.loads((root/'page-profile.json').read_text()); page['receipts'] = 60
            (root/'page-profile.json').write_text(json.dumps(page))
            with self.assertRaisesRegex(ValueError, 'coverage incomplete'):
                module.summarize(root)

if __name__ == '__main__':
    unittest.main()
