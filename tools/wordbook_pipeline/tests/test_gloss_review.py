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


class GlossReviewTests(unittest.TestCase):
  def setUp(self):
    tmp = tempfile.TemporaryDirectory()
    self.addCleanup(tmp.cleanup)
    self.root = pathlib.Path(tmp.name)
    self.source = self.root/'source.xlsx'
    self.rows = [
      ('read','[riːd]','[riːd]','基本词形'), ('read','[riːd]','[riːd]','过去式'),
      ('switch',None,None,'更换；用鞭子'), ('switch',None,None,'更换；用鞭子抽打'),
      ('peer',None,None,'待核甲'), ('peer',None,None,'待核乙'),
    ]

  def workbook(self, rows):
    workbook = openpyxl.Workbook()
    sheet = workbook.active
    sheet.append(['word','英音','美音','meaning'])
    for row in rows:
      sheet.append(row)
    workbook.save(self.source)
    workbook.close()

  def profile(self, rows, *, hold=False):
    keys = ('word','ipa_uk','ipa_us','meaning')
    groups = {
      'read':{'action':'separate','rows':{}},
      'switch':{'action':'complete_prefix','rows':{}},
    }
    if hold:
      groups['peer']={'action':'hold','reason':'translation_context','rows':{}}
    for n,values in enumerate(rows, 2):
      word,*_,meaning = values
      if word not in groups: continue
      location = f'Sheet!{n}'
      group = groups[word]
      decision = {'before_sha256':sha(dict(zip(keys,values)))}
      if word=='read':
        decision['label']='past-tense' if meaning=='过去式' else 'base-verb'
        if decision['label']=='past-tense': decision['ipa_fix']='[red]'
      if word=='switch' and meaning.endswith('抽打'):
        group['donor']=location
      group['rows'][location]=decision
    return {'sha256':digest(self.source),'groups':groups}

  def test_separate_variant_prefix_completion_and_hold_preserve_original_positions(self):
    self.workbook(self.rows)
    baseline = self.root/'baseline'
    self.assertEqual(convert(self.source,baseline,'stable')['counts']['quarantined'],6)
    stage = self.root/'reviewed'
    manifest = convert(self.source,stage,'stable',gloss_profile=self.profile(self.rows,hold=True))
    self.assertEqual(validate(stage,strict=False),manifest)
    self.assertEqual(manifest['counts'],{'excluded':1,'accepted':3,'merged':1,'quarantined':2})
    _,*report = records(stage/'report.jsonl')
    old = list(records(baseline/'report.jsonl'))[1:]
    for before,after in zip(old,report,strict=True):
      self.assertEqual((after['raw'],after['location'],after['ordinal']),
                       (before['raw'],before['location'],before['ordinal']))
    self.assertNotEqual(report[0]['entry_id'],report[1]['entry_id'])
    self.assertEqual(report[2]['entry_id'],report[3]['entry_id'])
    self.assertNotEqual(report[2]['item_id'],report[3]['item_id'])
    self.assertTrue(all(r['reason']=='gloss_semantic_review' for r in report[4:]))
    output = list(records(stage/'entries.jsonl'))
    self.assertEqual(output[1]['extensions']['source']['ipa_uk'],'[red]')
    self.assertEqual(output[2]['senses'][0]['glosses'][0]['text'],'更换；用鞭子抽打')
    with self.assertRaisesRegex(ValueError,'incomplete_conversion'):
      build(stage,self.root/'package')

  def test_reviewed_identity_is_stable_across_new_row_order(self):
    rows = self.rows[:4]
    expected = {}
    for n,version in enumerate((rows,list(reversed(rows)))):
      self.workbook(version)
      stage = self.root/f'order-{n}'
      convert(self.source,stage,'stable',gloss_profile=self.profile(version))
      self.assertTrue(validate(stage)['complete'])
      reference = {}
      for r in records(stage/'report.jsonl'):
        annotation = r.get('gloss_review',{})
        if annotation.get('action')=='separate':
          reference[annotation['label']]=r['entry_id']
      if n: self.assertEqual(reference,expected)
      else: expected=reference
    self.assertEqual(expected['past-tense'],uid('entry','stable',dumps(['editorial','en','read','past-tense'])))
    package = self.root/'offline'
    self.assertEqual(build(stage,package),verify(package))
    self.assertFalse(verify(package)['release_allowed'])

  def test_wrong_preimage_and_non_prefix_donor_do_not_publish_partial_review(self):
    self.workbook(self.rows)
    for case in ('stale','wrong-donor'):
      profile = self.profile(self.rows,hold=True)
      group = profile['groups']['switch']
      if case=='stale':
        group['rows']['Sheet!5']['before_sha256']='0'*64
      else:
        group['donor']='Sheet!4'
      stage = self.root/case
      manifest = convert(self.source,stage,'stable',gloss_profile=profile)
      self.assertEqual(validate(stage,strict=False),manifest)
      self.assertEqual(manifest['counts'],{'excluded':1,'quarantined':6,'rejected':1})
      self.assertFalse(any('gloss_review' in r for r in records(stage/'report.jsonl')))

  def test_rewritten_entry_and_manifest_still_must_match_approved_content(self):
    rows = self.rows[:4]
    self.workbook(rows)
    stage = self.root/'reviewed'
    profile = self.profile(rows)
    correction = profile['groups']['read']['rows']['Sheet!2']
    correction.update(meaning='基本词形，阅读',reference='https://example.org/editorial/reading')
    manifest = convert(self.source,stage,'stable',gloss_profile=profile)
    self.assertEqual(validate(stage),manifest)
    entries = stage/'entries.jsonl'
    records_to_write = list(records(entries))
    e = records_to_write[0]
    self.assertEqual(e['senses'][0]['glosses'][0]['text'],correction['meaning'])
    self.assertEqual(records_to_write[1]['senses'][0]['glosses'][0]['text'],'过去式')
    e['senses'][0]['glosses'][0]['text']='replaced'
    e['revision']=sha({k:v for k,v in e.items() if k not in ('entry_id','revision')})
    entries.write_text(''.join(dumps(row)+'\n' for row in records_to_write),encoding='utf-8',newline='\n')
    record = next(f for f in manifest['files'] if f['path']=='entries.jsonl')
    record.update(sha256=digest(entries),bytes=entries.stat().st_size)
    write_json(stage/'manifest.json',manifest)
    with self.assertRaisesRegex(ValueError,'gloss_review_content_mismatch'):
      validate(stage)


if __name__ == '__main__':
  unittest.main()
