import hashlib
import io
import json
import pathlib
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from fetch_locked import fetch_one
from govern_local import audit_book
from govern_upstream import convert_one
from inventory import digest
from model import sha
from package import build, verify
from pipeline import convert, records, validate, write_json
from reconvert_profiled import checked_profiles

class GovernanceTests(unittest.TestCase):
  def test_download_checks_blob_and_size(self):
    data = b'word,meaning\ncat,animal\n'
    blob = hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest()
    item = dict(path='words.csv', sha=blob, size=len(data), commit='fixed')
    with tempfile.TemporaryDirectory() as tmp:
      root = pathlib.Path(tmp)
      for payload, expected in [(data, 'verified'), (b'bad', 'failed'), (b'x'*len(data), 'failed')]:
        with patch('urllib.request.urlopen', return_value=io.BytesIO(payload)):
          result = fetch_one(item, root)
        self.assertEqual(result['status'], expected)
      self.assertEqual((root / (blob + '.csv')).read_bytes(), data)

  def test_governance_never_promotes_structure_to_semantics(self):
    with tempfile.TemporaryDirectory() as tmp:
      root = pathlib.Path(tmp)
      source = root / 'source.json'
      write_json(source, {'entries': [{'word': 'cat', 'meaning': '猫'}]})
      book = dict(corrected=dict(path=str(source), sha256=digest(source)),
                  book_filename='sample', language_evidence={}, local_original_status='not_located')
      result = audit_book(book, root)
      self.assertTrue(result['complete_structure'])
      self.assertEqual(result['semantic_review'], 'pending')
      self.assertFalse(result['release_allowed'])
      self.assertEqual(result['sample_count'], 1)

  def test_changed_source_refused_before_conversion(self):
    with tempfile.TemporaryDirectory() as tmp:
      root = pathlib.Path(tmp)
      source = root / 'source.json'
      write_json(source, {})
      with self.assertRaisesRegex(ValueError, 'source_changed'):
        audit_book({'corrected': {'path': str(source), 'sha256': '0'*64}}, root)
      self.assertEqual(list(root.iterdir()), [source])

  def test_upstream_lock_and_row_conservation(self):
    with tempfile.TemporaryDirectory() as tmp:
      root = pathlib.Path(tmp)
      source = root / 'source.csv'
      source.write_text('word,meaning\ncat,猫\ncat,猫\n', encoding='utf-8')
      data = source.read_bytes()
      blob = hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest()
      item = dict(path='source.csv', sha=blob, size=len(data))
      acquisition = dict(status='verified', local=str(source), sha256=digest(source))
      result = convert_one(item, acquisition, root, set())
      self.assertEqual(result['status'], 'structure_complete')
      self.assertEqual((result['entries'], result['items']), (1, 2))
      self.assertEqual(result['counts'], {'excluded': 1, 'accepted': 1, 'merged': 1})
      result = convert_one(dict(item, sha='0'*40), acquisition, root, set())
      self.assertEqual(result['status'], 'failed')
      self.assertIn('source_blob_mismatch', result['error'])
      self.assertEqual(convert_one(item, None, root, set())['status'], 'source_unavailable')

  def test_reviewed_text_decodes_strictly_and_preserves_physical_rows(self):
    with tempfile.TemporaryDirectory() as tmp:
      root = pathlib.Path(tmp)
      source = root / 'source.txt'
      data = 'pen n. 笔\r\n \t\r\nair conditioner phrase. 空调\rbad int. 内容可疑\n'.encode('gb18030')
      source.write_bytes(data)
      profile = dict(sha256=digest(source), encoding='gb18030', pos_lines={'3': 'phrase'},
                     blank_lines=[2], quarantine_lines={'4': 'suspected_source_corruption'})
      default = convert(source, root / 'default', 'test')
      self.assertEqual(default['counts'], {'rejected': 1})
      stage = root / 'reviewed'
      manifest = convert(source, stage, 'test', text_profile=profile)
      self.assertEqual(manifest['counts'], {'accepted': 2, 'excluded': 1, 'quarantined': 1})
      self.assertEqual(validate(stage, strict=False), manifest)
      report = list(records(stage / 'report.jsonl'))
      self.assertEqual([r['location'] for r in report], ['line:1', 'line:2', 'line:3', 'line:4'])
      self.assertEqual((report[1]['reason'], report[1]['raw']), ('source_blank_line', {'raw': ' \t'}))
      self.assertEqual(report[3]['raw']['raw'], 'bad int. 内容可疑')
      self.assertEqual([e['lemma'] for e in records(stage / 'entries.jsonl')], ['pen', 'air conditioner'])
      with self.assertRaisesRegex(ValueError, 'incomplete_conversion'):
        build(stage, root / 'package')
      self.assertEqual(source.read_bytes(), data)

  def test_unreviewed_pos_is_not_recovered_and_complete_staging_builds(self):
    with tempfile.TemporaryDirectory() as tmp:
      root = pathlib.Path(tmp)
      source = root / 'source.txt'
      source.write_text('air conditioner phrase. 空调\ncheers int. 干杯\n', encoding='utf-8')
      profile = dict(sha256=digest(source), encoding='utf-8-sig', pos_lines={'1': 'phrase'},
                     blank_lines=[], quarantine_lines={})
      partial = root / 'partial'
      self.assertEqual(convert(source, partial, 'test', text_profile=profile)['counts'],
                       {'accepted': 1, 'quarantined': 1})
      completed = root / 'complete'
      profile['pos_lines']['2'] = 'int'
      manifest = convert(source, completed, 'test', text_profile=profile)
      self.assertTrue(validate(completed)['complete'])
      package = root / 'package'
      build(completed, package)
      self.assertFalse(verify(package)['release_allowed'])
      self.assertEqual(manifest['counts'], {'accepted': 2})

  def test_invalid_text_profile_refuses_or_records_failure(self):
    with tempfile.TemporaryDirectory() as tmp:
      root = pathlib.Path(tmp)
      source = root / 'source.txt'
      source.write_text('cat n. animal\n', encoding='utf-8')
      profile = dict(sha256=digest(source), encoding='utf-8-sig', pos_lines={},
                     blank_lines=[], quarantine_lines={})
      for change, error in (
          ({'sha256': '0'*64}, 'text_profile_source_mismatch'),
          ({'encoding': 'latin1'}, 'invalid_text_profile_encoding'),
          ({'blank_lines': [1], 'pos_lines': {'1': 'n'}}, 'overlapping_text_profile_lines')):
        with self.subTest(error=error), self.assertRaisesRegex(ValueError, error):
          convert(source, root / 'blocked', 'test', text_profile=dict(profile, **change))
        self.assertFalse((root / 'blocked').exists())
      for n, (change, error) in enumerate((
          ({'blank_lines': [1]}, 'text_profile_expected_blank'),
          ({'pos_lines': {'1': 'n'}}, 'text_profile_pos_mismatch'),
          ({'pos_lines': {'2': 'phrase'}}, 'text_profile_location_missing'))):
        with self.subTest(error=error):
          stage = root / str(n)
          manifest = convert(source, stage, 'test', text_profile=dict(profile, **change))
          self.assertFalse(validate(stage, strict=False)['complete'])
          self.assertEqual(manifest['counts']['rejected'], 1)
          self.assertIn(error, list(records(stage / 'report.jsonl'))[-1]['reason'])

  def test_text_exclusion_report_requires_blank_and_approved_position(self):
    with tempfile.TemporaryDirectory() as tmp:
      root = pathlib.Path(tmp)
      source = root / 'source.txt'
      source.write_text('cat n. animal\n\n', encoding='utf-8')
      profile = dict(sha256=digest(source), encoding='utf-8-sig', pos_lines={},
                     blank_lines=[2], quarantine_lines={})
      stage = root / 'staging'
      manifest = convert(source, stage, 'test', text_profile=profile)
      report_path = stage / 'report.jsonl'
      file_info = next(f for f in manifest['files'] if f['path'] == 'report.jsonl')
      accepted, blank = list(records(report_path))
      for forged in (
          dict(blank, raw={'raw': 'hidden content'}),
          dict(blank, location='line:3', ordinal=3),
          dict(blank, reason='source_header')):
        with self.subTest(forged=forged):
          report_path.write_text(''.join(json.dumps(r)+'\n' for r in (accepted, forged)), encoding='utf-8')
          file_info.update(sha256=digest(report_path), bytes=report_path.stat().st_size)
          write_json(stage / 'manifest.json', manifest)
          with self.assertRaisesRegex(ValueError, 'invalid_exclusion'):
            validate(stage)

  def test_text_profile_requires_locked_blob_and_path(self):
    path = 'source.txt'
    sha256 = 'a'*64
    locked = {path: {'sha': 'b'*40}}
    sources = {path: {'sha256': sha256, 'status': 'verified'}}
    config = dict(sha256=sha256, encoding='utf-8-sig', pos_lines={}, blank_lines=[], quarantine_lines={})
    profile = dict(path=path, git_blob_sha1=locked[path]['sha'], sha256=sha256,
                   review_status='text_rows_reviewed', text_profile=config)
    self.assertEqual(checked_profiles([profile], locked, sources)[path], (set(), {'text_profile': config}))
    with self.assertRaisesRegex(ValueError, 'profile_not_reviewed_or_changed'):
      checked_profiles([dict(profile, git_blob_sha1='0'*40)], locked, sources)
    with self.assertRaisesRegex(ValueError, 'duplicate_or_unknown_profile'):
      checked_profiles([profile, profile], locked, sources)

  def test_reviewed_text_correction_binds_lemma_and_original_line(self):
    with tempfile.TemporaryDirectory() as tmp:
      root = pathlib.Path(tmp)
      source = root/'word.txt'
      raw = 'bye int. 再见串行  '
      source.write_bytes((raw+'\r\n').encode())
      decision = dict(before_sha256=sha(raw), word='bye', meaning='int. 再见',
                      reference='https://dictionary.cambridge.org/dictionary/english/bye')
      profile = dict(sha256=digest(source), encoding='utf-8-sig', pos_lines={}, blank_lines=[],
                     quarantine_lines={}, corrected_lines={'1':decision})
      stage = root/'corrected'
      self.assertTrue(convert(source,stage,'txt-word',text_profile=profile)['complete'])
      report, = records(stage/'report.jsonl')
      self.assertEqual((report['raw'],report['text_review'],report['location']),(raw,decision,'line:1'))
      package = root/'package'
      self.assertEqual(build(stage,package),verify(package))
      with self.assertRaisesRegex(ValueError,'overlapping_text_profile_lines'):
        convert(source,root/'overlap','txt-word',text_profile=dict(profile,blank_lines=[1]))
      for n,fields in enumerate(({'before_sha256':sha(raw.rstrip())},{'word':'by'})):
        stale = root/f'stale-{n}'
        config = dict(profile,corrected_lines={'1':dict(decision,**fields)})
        self.assertFalse(convert(source,stale,'txt-word',text_profile=config)['complete'])
        self.assertFalse(validate(stale,strict=False)['complete'])
        rejected, = records(stale/'report.jsonl')
        self.assertIn('text_review_original_mismatch',rejected['reason'])

if __name__ == '__main__': unittest.main()
