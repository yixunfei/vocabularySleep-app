import csv
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from build_real_50k_wordbook import build, select_rows, REPOSITORY


class RealSampleTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.source = self.root / 'data.csv'
        self.meta = self.root / 'source.json'
        self.meta.write_text(json.dumps({'repository': REPOSITORY, 'commit': 'a' * 40}))
        self.license = self.root / 'LICENSE'
        self.license.write_text('fixture license')
        self.output = self.root / 'sample.json'

    def rows(self, values):
        with self.source.open('w', encoding='utf-8', newline='') as f:
            writer = csv.DictWriter(f, fieldnames=['word', 'translation', 'phonetic', 'definition', 'bnc', 'frq'])
            writer.writeheader()
            for row in values:
                writer.writerow({'translation': 'meaning', **row})

    def test_deduplicates_real_rows_and_preserves_source_payload(self):
        self.rows([{'word': 'Apple', 'bnc': '10'}, {'word': 'apple', 'frq': '2'},
                   {'word': 'pear', 'translation': 'line1\\nline2'}, {'word': 'a phrase'},
                   {'word': 'blank', 'translation': ''}])
        result = build(self.source, self.meta, self.license, self.output, 2)
        data = json.loads(self.output.read_text())
        self.assertEqual([e['word'] for e in data['entries']], ['apple', 'pear'])
        self.assertEqual(data['entries'][1]['source_entry']['translation'], 'line1\\nline2')
        self.assertEqual(data['entries'][1]['meaning'], 'line1\nline2')
        self.assertEqual(data['entries'][0]['source']['csvRecord'], 2)
        self.assertEqual(result['duplicateNormalizedRows'], 1)
        self.assertEqual(result['ineligibleRows'], 2)

    def test_insufficient_distinct_words_never_filled_or_written(self):
        self.rows([{'word': 'one'}, {'word': 'ONE'}])
        with self.assertRaisesRegex(ValueError, 'distinct real words'):
            build(self.source, self.meta, self.license, self.output, 2)
        self.assertFalse(self.output.exists())

    def test_selection_and_serialization_are_deterministic(self):
        self.rows([{'word': 'one'}, {'word': 'two'}, {'word': 'three', 'bnc': '1'}])
        first = build(self.source, self.meta, self.license, self.output, 2)
        other = self.root / 'other.json'
        second = build(self.source, self.meta, self.license, other, 2)
        self.assertEqual(first['outputSha256'], second['outputSha256'])
        self.assertIn('three', [e['word'] for e in json.loads(other.read_text())['entries']])

    def test_existing_output_and_unpinned_source_are_rejected(self):
        self.output.write_text('user data')
        with self.assertRaises(FileExistsError):
            build(self.source, self.meta, self.license, self.output)
        self.assertEqual(self.output.read_text(), 'user data')
        self.meta.write_text('{}')
        with self.assertRaisesRegex(ValueError, 'provenance'):
            build(self.source, self.meta, self.license, self.root / 'other.json')

    def test_malformed_csv_and_invalid_count_are_rejected(self):
        self.source.write_text('word,translation,phonetic,definition,bnc,frq\none,meaning\n')
        with self.assertRaisesRegex(ValueError, 'Malformed'):
            select_rows(self.source, 1)
        with self.assertRaises(ValueError):
            select_rows(self.source, 0)
