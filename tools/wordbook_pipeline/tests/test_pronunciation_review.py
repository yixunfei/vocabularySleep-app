import pathlib
import sys
import tempfile
import unittest

import openpyxl

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from inventory import digest
from model import dumps, sha, uid
from package import build, verify
from pipeline import convert, records, validate, write_json
from pronunciation_review import group_evidence


class PronunciationReviewTests(unittest.TestCase):
  def setUp(self):
    directory = tempfile.TemporaryDirectory()
    self.addCleanup(directory.cleanup)
    self.root = pathlib.Path(directory.name)
    self.source = self.root/'book.xlsx'
    self.complete_ipa = ('[bʊk]', '[bʊk]')
    self.repeats = [('book', None, None, '书'), ('book', *self.complete_ipa, '书'),
                    ('book', None, None, '书')]

  def workbook(self, rows):
    workbook = openpyxl.Workbook()
    sheet = workbook.active
    sheet.append(['word', '英音', '美音', 'meaning'])
    for row in rows: sheet.append(row)
    workbook.save(self.source)
    workbook.close()

  def profile(self):
    original = [dict(zip(('word', 'ipa_uk', 'ipa_us', 'meaning'), values)) for values in self.repeats]
    members = [[f'Sheet!{n}', sha(row)] for n, row in enumerate(original, 2)]
    return dict(sha256=digest(self.source), groups=1, rows=3,
                group_sha256=sha([{'word': 'book', 'donor': 'Sheet!3', 'rows': members}]))

  def test_verified_repeat_keeps_every_arrangement_and_uses_lemma_identity(self):
    self.workbook(self.repeats + [('desk', None, None, '书桌')])
    baseline = self.root/'baseline'
    original = convert(self.source, baseline, 'same-source')
    self.assertEqual(original['counts'], {'excluded': 1, 'quarantined': 3, 'accepted': 1})
    stage = self.root/'profiled'
    manifest = convert(self.source, stage, 'same-source', pronunciation_profile=self.profile())
    self.assertEqual(validate(stage), manifest)
    self.assertEqual(manifest['counts'], {'excluded': 1, 'accepted': 2, 'merged': 2})
    entries = list(records(stage/'entries.jsonl'))
    entry_id = uid('entry', 'same-source', dumps(['lemma','en','book']))
    self.assertEqual(entries[0]['entry_id'], entry_id)
    self.assertEqual(entries[0]['extensions']['source'], {'ipa_uk': '[bʊk]', 'ipa_us': '[bʊk]'})
    self.assertEqual(entries[1], next(records(baseline/'entries.jsonl')))
    items = list(records(stage/'items.jsonl'))
    self.assertEqual([r['source_ref']['location'] for r in items],
                     ['Sheet!2', 'Sheet!3', 'Sheet!4', 'Sheet!5'])
    self.assertTrue(all(r['entry_id']==entry_id for r in items[:3]))
    self.assertEqual(items[3], next(records(baseline/'items.jsonl')))
    self.assertEqual(len({r['item_id'] for r in items}), 4)
    report = list(records(stage/'report.jsonl'))
    self.assertEqual([r['status'] for r in report[1:4]], ['accepted','merged','merged'])
    self.assertTrue(all(r['pronunciation_review']=={'donor_location': 'Sheet!3'} for r in report[1:4]))
    self.assertIsNone(report[1]['raw']['ipa_uk'])
    package = self.root/'offline-package'
    self.assertEqual(build(stage,package), verify(package))
    self.assertFalse(verify(package)['release_allowed'])

  def test_different_meanings_partial_ipa_and_competing_pairs_stay_quarantined(self):
    self.workbook(self.repeats + [
      ('plant', None, None, '工厂'), ('plant', '[p]', '[p]', '植物'),
      ('peer', None, None, '同龄人'), ('peer', '[p]', None, '同龄人'),
      ('lead', None, None, '铅'), ('lead', '[lɛd]', '[lɛd]', '铅'), ('lead', '[liːd]', '[liːd]', '铅'),
    ])
    stage = self.root/'mixed'
    manifest = convert(self.source, stage, 'book', pronunciation_profile=self.profile())
    self.assertEqual(validate(stage,strict=False),manifest)
    self.assertEqual(manifest['counts'], {'excluded': 1, 'accepted': 1, 'merged': 2, 'quarantined': 7})
    quarantined = [r for r in records(stage/'report.jsonl') if r['status']=='quarantined']
    self.assertEqual({r['reason'] for r in quarantined}, {'ambiguous_identity'})
    with self.assertRaisesRegex(ValueError, 'incomplete_conversion'):
      build(stage,self.root/'offline-package')

  def test_source_and_group_mismatch_fail_closed(self):
    self.workbook(self.repeats)
    profile = self.profile()
    out = self.root/'stale-source'
    with self.assertRaisesRegex(ValueError, 'pronunciation_profile_source_mismatch'):
      convert(self.source, out, 'book', pronunciation_profile=dict(profile,sha256='0'*64))
    self.assertFalse(out.exists())
    out = self.root/'wrong-group'
    manifest = convert(self.source, out, 'book', pronunciation_profile=dict(profile,group_sha256='0'*64))
    self.assertEqual(validate(out,strict=False),manifest)
    self.assertEqual(manifest['counts'], {'excluded': 1, 'quarantined': 3, 'rejected': 1})
    report = list(records(out/'report.jsonl'))
    self.assertIn('pronunciation_review_group_mismatch',report[-1]['reason'])
    self.assertFalse(any('pronunciation_review' in r for r in report))

  def test_group_with_other_fields_is_never_eligible(self):
    blank = {'word':'book','meaning':'书','ipa_uk':None,'ipa_us':None}
    full = dict(blank,ipa_uk='[bʊk]',ipa_us='[bʊk]')
    for added in ({'id': 5}, {'level': 'A1'}):
      self.assertIsNone(group_evidence([('Sheet!2',blank),('Sheet!3',dict(full,**added))]))

  def test_resigned_report_donor_and_content_cannot_change_review(self):
    self.workbook(self.repeats)
    for filename, error in (('report.jsonl','pronunciation_review_donor_mismatch'),
                            ('entries.jsonl','pronunciation_review_content_mismatch')):
      stage = self.root/filename
      manifest = convert(self.source, stage, 'book', pronunciation_profile=self.profile())
      path = stage/filename
      rows = list(records(path))
      if filename=='report.jsonl':
        rows[1]['pronunciation_review']['donor_location']='Sheet!2'
      else:
        entry = rows[0]
        entry['extensions']['source']['ipa_uk']='altered'
        entry['revision']=sha({k:v for k,v in entry.items() if k not in ('entry_id','revision')})
      path.write_text(''.join(dumps(row)+'\n' for row in rows),encoding='utf-8',newline='\n')
      file = next(obj for obj in manifest['files'] if obj['path']==filename)
      file.update(sha256=digest(path), bytes=path.stat().st_size)
      write_json(stage/'manifest.json',manifest)
      with self.assertRaisesRegex(ValueError,error):
        validate(stage)


if __name__ == '__main__':
  unittest.main()
