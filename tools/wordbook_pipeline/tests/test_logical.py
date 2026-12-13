import json
import pathlib
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from logical import CONTENT, compact, expand
from model import dumps
from package import build
from pipeline import convert, validate


class CompactLogicalTests(unittest.TestCase):
  def setUp(self):
    temporary = tempfile.TemporaryDirectory()
    self.addCleanup(temporary.cleanup)
    self.root = pathlib.Path(temporary.name)
    self.stage = self.root / 'stage'
    source = self.root / 'source.json'
    extra = {
      '$0': ['$literal', '$0', '$$', True, False, None, 0, -0.0, [], {}],
      'repeated': ['頻出 multilingual field'] * 6,
    }
    cat = dict(word='猫', meaning='猫科动物', extra=extra)
    source.write_text(dumps({'entries': [cat, cat, dict(word='鳥', meaning='鸟')]}), encoding='utf-8')
    convert(source, self.stage, 'compact-test', lang='ja')

  def test_round_trip_with_repeated_occurrences_and_types(self):
    first, repeat, restored = (self.root / name for name in ('first', 'repeat', 'restored'))
    counts = compact(self.stage, first)
    self.assertEqual((counts['entries'], counts['items']), (2, 3))
    self.assertEqual(compact(self.stage, repeat), counts)
    self.assertEqual((first / CONTENT).read_bytes(), (repeat / CONTENT).read_bytes())
    expand(first, restored)
    for original in ('manifest.json', 'entries.jsonl', 'items.jsonl', 'report.jsonl', 'identity_registry.json'):
      self.assertEqual((restored / original).read_bytes(), (self.stage / original).read_bytes())
    self.assertEqual(validate(restored), validate(self.stage))
    self.assertEqual(build(restored, self.root / 'restored-package'), build(self.stage, self.root / 'package'))

  def test_corrupt_compact_rows_and_audit_are_rejected_before_publication(self):
    encoded, restored = self.root / 'encoded', self.root / 'restored'
    compact(self.stage, encoded)
    content = encoded / CONTENT
    original = content.read_bytes().splitlines(keepends=True)
    item = json.loads(original[-1])
    item[1] = -1
    corrupt_cases = (
      b''.join(original[:-1]),
      b''.join(original[:-1]) + (dumps(item) + '\n').encode('utf-8'),
      b''.join(original) + b'[]\n',
      b''.join(original).replace(b'canonical-lexicon-jsonl-v1', b'canonical-lexicon-jsonl-v9', 1),
    )
    for bad in corrupt_cases:
      with self.subTest(size=len(bad)):
        content.write_bytes(bad)
        with self.assertRaises(ValueError):
          expand(encoded, restored)
        self.assertFalse(restored.exists())
    content.write_bytes(b''.join(original))
    (encoded / 'report.jsonl').write_bytes(b'')
    with self.assertRaisesRegex(ValueError, 'file_integrity'):
      expand(encoded, restored)
    self.assertFalse(restored.exists())

  def test_existing_output_is_preserved(self):
    encoded = self.root / 'encoded'
    compact(self.stage, encoded)
    original = (encoded / CONTENT).read_bytes()
    with self.assertRaises(FileExistsError):
      compact(self.stage, encoded)
    with self.assertRaises(FileExistsError):
      expand(encoded, encoded)
    self.assertEqual((encoded / CONTENT).read_bytes(), original)

  def test_expanded_reference_size_is_bounded(self):
    encoded, restored = self.root / 'encoded', self.root / 'restored'
    compact(self.stage, encoded)
    content = encoded / CONTENT
    rows = [json.loads(line) for line in content.read_bytes().splitlines()]
    rows[0][3] = ['長' * 100]
    rows[1][1] = {'0': ['$0'] * 3}
    content.write_bytes(''.join(dumps(row) + '\n' for row in rows).encode('utf-8'))
    with patch('logical.MAX_ROW', 512):
      with self.assertRaisesRegex(ValueError, 'logical_decoded_row_size_limit'):
        expand(encoded, restored)
    self.assertFalse(restored.exists())
