import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from inventory import digest
from pipeline import convert, write_json
from revise_local_direction import revise_book


class LocalDirectionRevisionTests(unittest.TestCase):
  def setUp(self):
    temporary = tempfile.TemporaryDirectory()
    self.addCleanup(temporary.cleanup)
    self.root = Path(temporary.name)
    self.source = self.root / 'fixture.json'
    self.document = {
      'schema_version': 'wordbook.v1',
      'book': dict(source_language='zh-Hans', target_language='en',
                   direction='source_to_target', entry_count=1, extra={'label': 'original'}),
      'entries': [{
        'entry_id': 'stable',
        'lemma': {'text': 'pear', 'language': 'en'},
        'glosses': [{'lang': 'zh-Hans', 'text': '梨'}],
        'fields': [{'key': 'custom', 'value': [None, False, 0, []], 'style': {'color': 'green'}}],
        'media': [{'type': 'image', 'source': 'file:///retained.png'}],
      }],
    }

  def prior_stage(self):
    write_json(self.source, self.document)
    sha256 = digest(self.source)
    stage = self.root / 'before'
    manifest = convert(self.source, stage, 'local-corrected:fixture.json', 'en', 'zh-Hans')
    return dict(book=self.source.name, sha256=sha256, source=self.source, output=stage,
                entries=manifest['entries'], counts=manifest['counts'], release_allowed=False)

  def test_reverse_labels_create_only_a_source_revision(self):
    prior = self.prior_stage()
    result = revise_book(prior, prior['sha256'], self.root / 'revised')
    self.assertEqual(result['status'], 'revised')
    self.assertEqual(result['explicit_row_pair'], ('en', 'zh-Hans'))
    output = self.root / 'revised' / result['book_id']
    candidate = json.loads((output / self.source.name).read_bytes())
    self.assertEqual(candidate['book'], dict(self.document['book'], source_language='en', target_language='zh-Hans'))
    self.assertEqual(candidate['entries'], self.document['entries'])
    self.assertEqual(digest(self.source), prior['sha256'])

  def test_mixed_gloss_language_keeps_the_previous_source(self):
    self.document['entries'][0]['glosses'].append({'lang': 'de', 'text': 'Birne'})
    prior = self.prior_stage()
    with self.assertRaisesRegex(ValueError, 'ambiguous_v1_language_pair'):
      revise_book(prior, prior['sha256'], self.root / 'revised')
    self.assertFalse((self.root / 'revised').exists())
    self.assertEqual(digest(self.source), prior['sha256'])
