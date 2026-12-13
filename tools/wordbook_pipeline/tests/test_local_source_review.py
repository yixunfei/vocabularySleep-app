import json
import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from inventory import digest
from model import sha
from review_local import GLOSS, POSITIONS, materialize


class LocalSourceReviewTests(unittest.TestCase):
  def setUp(self):
    temporary = tempfile.TemporaryDirectory()
    self.addCleanup(temporary.cleanup)
    root = pathlib.Path(temporary.name)
    self.source = root / 'source.json'
    self.out = root / 'reviewed'
    self.out.mkdir()

  def source_profile(self, action, document):
    self.source.write_text(json.dumps(document, ensure_ascii=False), encoding='utf-8')
    return dict(book=self.source.name, source_sha256=digest(self.source),
                expected_rows=1, action=action)

  def test_pinned_usage_cleanup_preserves_other_notes_and_source(self):
    original = {'word': 'park', 'parts_of_speech': [{'pos': 'noun'}, {'pos': 'verb'}],
                'notes': {'usage': '词性：[object Object], [object Object]', 'memory': '保留'}}
    profile = self.source_profile(POSITIONS, {'entries': [original]})
    result = materialize(self.source, profile, self.out)
    reviewed = json.loads(pathlib.Path(result['path']).read_bytes())
    self.assertEqual(reviewed['entries'], [dict(original, notes={'usage': '', 'memory': '保留'})])
    audit = pathlib.Path(result['row_review_path'])
    self.assertEqual(json.loads(audit.read_bytes())['before_sha256'], sha(original))
    self.assertEqual(reviewed['metadata']['local_source_review']['row_review_sha256'], digest(audit))
    self.assertEqual(digest(self.source), profile['source_sha256'])

  def test_preserves_usage_that_contains_reviewable_text(self):
    profile = self.source_profile(POSITIONS, {'entries': [
      {'parts_of_speech': [{'pos': 'verb'}], 'notes': {'usage': '词性：[object Object]。原备注'}}
    ]})
    with self.assertRaisesRegex(ValueError, 'local_review_expected_generated_usage'):
      materialize(self.source, profile, self.out)
    self.assertFalse(any(self.out.iterdir()))

  def test_missing_gloss_review_rejects_wrong_source_and_row(self):
    row = {'entry_id': 'el-δοκιμή', 'glosses': [{'lang': 'zh-Hans', 'text': '', 'type': 'primary'}],
           'notes': {'etymology': 'old', 'roots': 'old', 'extra': 'preserved'}}
    profile = self.source_profile(GLOSS, {'schema_version': 'wordbook.v1', 'entries': [row]})
    decision = dict(entry_id=row['entry_id'], before_sha256='0' * 64, language='zh-Hans',
                    meaning='试验', notes={'etymology': '已核词源', 'roots': ''},
                    reference='https://example.test/lexicon')
    profile['edits'] = {'/entries/0': decision}
    with self.assertRaisesRegex(ValueError, 'local_review_row_mismatch'):
      materialize(self.source, profile, self.out)
    with self.assertRaisesRegex(ValueError, 'local_review_source_mismatch'):
      materialize(self.source, dict(profile, source_sha256='0' * 64), self.out)
    decision['before_sha256'] = sha(row)
    result = materialize(self.source, profile, self.out)
    updated = json.loads(pathlib.Path(result['path']).read_bytes())['entries'][0]
    self.assertEqual(updated['glosses'], [dict(row['glosses'][0], text='试验')])
    self.assertEqual(updated['notes']['extra'], 'preserved')
