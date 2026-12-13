import json
import pathlib
import sys
import tempfile
import unittest
from types import SimpleNamespace

import openpyxl

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from inventory import digest
from model import dumps, sha
from package import build, verify
from pipeline import convert, records, validate, write_json
from reconvert_profiled import spreadsheet_config
from table_review import apply_table_review


class SpreadsheetReviewTests(unittest.TestCase):
  def setUp(self):
    temporary = tempfile.TemporaryDirectory()
    self.addCleanup(temporary.cleanup)
    self.root = pathlib.Path(temporary.name)
    self.source = self.root/'source.xlsx'
    workbook = openpyxl.Workbook()
    sheet = workbook.active
    sheet.title = 'Vocabulary'
    sheet.append(['word','meaning'])
    sheet.append(["they're",'= they are'])
    sheet.append(['','无效的'])
    sheet.append(['ambiguous','= SUM(A1:A2)'])
    sheet.append(['plain text','=they are'])
    sheet['B5'].data_type = 's'
    workbook.save(self.source)
    workbook.close()
    baseline = self.root/'baseline'
    manifest = convert(self.source, baseline, 'book')
    self.assertEqual(manifest['counts'], {'excluded':1,'quarantined':4})
    self.original = {r['location']:r['raw'] for r in records(baseline/'report.jsonl')}
    self.profile = {'sha256':digest(self.source),'rows':{}}

  def decide(self, row, action, column, **fields):
    location = f'Vocabulary!{row}'
    self.profile['rows'][location] = dict(action=action,column=column,
        before_sha256=sha(self.original[location]),**fields)

  def test_reviewed_cells_retain_originals_and_uncertain_formulas_are_held(self):
    self.decide(2,'restore_literal_gloss',2,language='en')
    self.decide(3,'restore_inline_lemma',1,lemma='null')
    self.decide(4,'hold_formula',2)
    stage = self.root/'reviewed'
    manifest = convert(self.source,stage,'book',table_profile=self.profile)
    self.assertEqual(validate(stage,strict=False),manifest)
    self.assertEqual(manifest['counts'], {'excluded':1,'accepted':2,'quarantined':2})
    entries = list(records(stage/'entries.jsonl'))
    self.assertEqual([e['lemma'] for e in entries], ["they're",'null'])
    self.assertEqual(entries[0]['senses'][0]['glosses'], [{'language':'en','text':'= they are'}])
    report = {r['location']:r for r in records(stage/'report.jsonl')}
    for location,decision in self.profile['rows'].items():
      self.assertEqual(report[location]['raw'],self.original[location])
      self.assertEqual(report[location]['table_review'],decision)
    self.assertEqual(report['Vocabulary!4']['reason'],'formula_semantic_review')
    self.assertEqual(report['Vocabulary!5']['reason'],'formula_not_evaluated')
    with self.assertRaisesRegex(ValueError,'incomplete_conversion'):
      build(stage,self.root/'package')

  def test_stale_source_wrong_cell_type_and_missing_location_are_rejected(self):
    self.decide(2,'restore_literal_gloss',2,language='en')
    with self.assertRaisesRegex(ValueError,'table_profile_source_mismatch'):
      convert(self.source,self.root/'wrong-source','book',
              table_profile=dict(self.profile,sha256='0'*64))
    self.assertFalse((self.root/'wrong-source').exists())
    self.profile['rows']['Vocabulary!2']['before_sha256'] = '0'*64
    other_reviews = (
        (self.profile['rows'],'table_review_original_mismatch'),
        ({'Vocabulary!5':dict(self.profile['rows']['Vocabulary!2'],
          before_sha256=sha(self.original['Vocabulary!5']))},'table_review_expected_formula_gloss'),
        ({'Vocabulary!6':self.profile['rows']['Vocabulary!2']},'table_review_location_missing'),
    )
    for n,(reviews,error) in enumerate(other_reviews):
      with self.subTest(error=error):
        stage = self.root/f'wrong-{n}'
        convert(self.source,stage,'book',table_profile=dict(self.profile,rows=reviews))
        self.assertFalse(validate(stage,strict=False)['complete'])
        self.assertIn(error,list(records(stage/'report.jsonl'))[-1]['reason'])

  def test_boolean_repair_requires_biff_boolean_type_and_matching_value(self):
    original = {'word':1,'meaning':'符合事实的'}
    decision = dict(action='restore_boolean_lemma',column=1,lemma='true',before_sha256=sha(original))
    word = SimpleNamespace(value=1,ctype=4)
    meaning = SimpleNamespace(value=original['meaning'],ctype=1)
    def repair(chosen):
      return apply_table_review(original,['word','meaning'],[word,meaning],chosen,lambda c: ('xls',c.ctype))
    restored = repair(decision)
    self.assertEqual(restored['word'],'true')
    self.assertEqual(restored.original,original)
    with self.assertRaisesRegex(ValueError,'table_review_expected_boolean_lemma'):
      repair(dict(decision,lemma='false'))
    word.ctype = 2
    with self.assertRaisesRegex(ValueError,'table_review_expected_boolean_lemma'):
      repair(decision)

  def test_empty_gloss_supplement_preserves_the_preimage_and_verifies_the_entry(self):
    self.source = self.root/'blank-gloss.xlsx'
    workbook = openpyxl.Workbook()
    workbook.active.title = 'Vocabulary'
    workbook.active.append(['word', 'meaning'])
    workbook.active.append(['mountain', None])
    workbook.active['B2'].number_format = '0'
    workbook.save(self.source)
    workbook.close()
    self.profile['sha256'] = digest(self.source)
    self.original['Vocabulary!2'] = {'word': 'mountain', 'meaning': None}
    self.decide(2, 'supplement_empty_gloss', 2, meaning='山，山岳', reference='https://example.org/dict/mountain')
    stage = self.root/'supplemented'
    manifest = convert(self.source, stage, 'book', table_profile=self.profile)
    self.assertTrue(validate(stage)['complete'])
    entry, = records(stage/'entries.jsonl')
    self.assertEqual(entry['senses'], [{'glosses': [{'language': 'zh', 'text': '山，山岳'}]}])
    original_report = stage/'report.jsonl'
    header, item = records(original_report)
    self.assertEqual(item['raw'], self.original['Vocabulary!2'])
    self.assertEqual(item['table_review'], self.profile['rows']['Vocabulary!2'])
    item['table_review']['meaning'] = '已改写的释义'
    manifest['adapter_config']['table_profile']['rows']['Vocabulary!2']['meaning'] = '已改写的释义'
    original_report.write_text('\n'.join(map(dumps, (header, item)))+'\n', encoding='utf-8', newline='\n')
    next(f for f in manifest['files'] if f['path'] == 'report.jsonl').update(
        bytes=original_report.stat().st_size, sha256=digest(original_report))
    write_json(stage/'manifest.json', manifest)
    with self.assertRaisesRegex(ValueError, 'source_correction_content_mismatch'):
      validate(stage)

  def test_empty_gloss_supplement_rejects_nonblank_cells_and_missing_fields(self):
    for fields, cell, original in (
        (['meaning'], SimpleNamespace(value='已有释义', data_type='s'), {'meaning': '已有释义'}),
        (['meaning'], SimpleNamespace(value=None, data_type='f'), {'meaning': None}),
        (['meaning'], SimpleNamespace(value=None, data_type='n'), {}),
        (['word'], SimpleNamespace(value=None, data_type='n'), {'word': None}),
    ):
      with self.subTest(cell=cell, fields=fields):
        decision = dict(action='supplement_empty_gloss', column=1, before_sha256=sha(original), meaning='补编')
        with self.assertRaisesRegex(ValueError, 'table_review_expected_empty_gloss'):
          apply_table_review(original, fields, [cell], decision, lambda c: ('xlsx', c.data_type))

  def test_reviewed_ipa_replaces_the_identical_source_pair_and_retains_the_preimage(self):
    original = {'word':None,'meaning':'无效的','ipa_uk':'[nʌn]','ipa_us':'[nʌn]'}
    decision = dict(action='restore_inline_lemma',column=1,lemma='null',ipa_fix='[nʌl]',
                    before_sha256=sha(original))
    word = SimpleNamespace(value=None, data_type='inlineStr')
    restored = apply_table_review(original,['word'],[word],decision,lambda c: ('xlsx',c.data_type))
    self.assertEqual((restored['word'],restored['ipa_uk'],restored['ipa_us']),('null','[nʌl]','[nʌl]'))
    self.assertEqual(restored.original,original)
    self.assertEqual(original['ipa_uk'],'[nʌn]')
    mismatch = dict(original,ipa_us='[nəl]')
    with self.assertRaisesRegex(ValueError,'table_review_expected_matching_ipa'):
      apply_table_review(mismatch,['word'],[word],dict(decision,before_sha256=sha(mismatch)),
                         lambda c: ('xlsx',c.data_type))

  def test_fully_reviewed_table_builds_but_tampered_preimage_is_refused(self):
    self.source = self.root/'small.xlsx'
    workbook = openpyxl.Workbook()
    workbook.active.title = 'Vocabulary'
    workbook.active.append(['word','meaning'])
    workbook.active.append(["they're",'= they are'])
    workbook.save(self.source)
    workbook.close()
    self.profile['sha256'] = digest(self.source)
    self.decide(2,'restore_literal_gloss',2,language='en')
    stage = self.root/'complete'
    manifest = convert(self.source,stage,'book',table_profile=self.profile)
    package = self.root/'package'
    self.assertEqual(build(stage,package),verify(package))
    self.assertFalse(verify(package)['release_allowed'])
    report = stage/'report.jsonl'
    header, entry = records(report)
    entry['raw']['meaning'] = 'forged'
    report.write_text('\n'.join(map(json.dumps,(header,entry)))+'\n',encoding='utf-8',newline='\n')
    meta = next(item for item in manifest['files'] if item['path'] == 'report.jsonl')
    meta.update(sha256=digest(report),bytes=report.stat().st_size)
    write_json(stage/'manifest.json',manifest)
    with self.assertRaisesRegex(ValueError,'table_review_report_mismatch'):
      validate(stage)

  def test_formula_correction_requires_native_formula_and_matching_output_revision(self):
    reference = 'https://example.org/editorial/grammar'
    self.decide(5,'correct_formula_gloss',2,meaning='他们是',reference=reference)
    fake_formula = self.root/'fake-formula'
    self.assertFalse(convert(self.source,fake_formula,'book',table_profile=self.profile)['complete'])
    self.assertIn('table_review_expected_formula_gloss',list(records(fake_formula/'report.jsonl'))[-1]['reason'])

    self.profile['rows'].clear()
    self.decide(2,'correct_formula_gloss',2,meaning='他们是',reference=reference)
    stage = self.root/'formula-correction'
    manifest = convert(self.source,stage,'book',table_profile=self.profile)
    self.assertEqual(validate(stage,strict=False),manifest)
    entry, = records(stage/'entries.jsonl')
    self.assertEqual(entry['senses'][0]['glosses'][0]['text'],'他们是')
    entry['senses'][0]['glosses'][0]['text'] = '伪造释义'
    entry['revision'] = sha({key:value for key,value in entry.items() if key not in ('entry_id','revision')})
    output = stage/'entries.jsonl'
    output.write_text(dumps(entry)+'\n',encoding='utf-8',newline='\n')
    file = next(record for record in manifest['files'] if record['path'] == output.name)
    file.update(sha256=digest(output),bytes=output.stat().st_size)
    write_json(stage/'manifest.json',manifest)
    with self.assertRaisesRegex(ValueError,'source_correction_content_mismatch'):
      validate(stage,strict=False)

  def test_placeholder_correction_keeps_original_row_and_entry_identity(self):
    workbook = openpyxl.Workbook()
    sheet = workbook.active
    sheet.title = 'Vocabulary'
    sheet.append(['word','meaning'])
    sheet.append(['walking the dog','无'])
    sheet.append(['outside','外面'])
    workbook.save(self.source)
    workbook.close()
    self.profile['sha256'] = digest(self.source)
    self.original['Vocabulary!2'] = {'word':'walking the dog','meaning':'无'}
    self.original['Vocabulary!3'] = {'word':'outside','meaning':'外面'}
    reference = 'https://example.org/source/workbook'
    self.decide(3,'correct_placeholder_gloss',2,meaning='室外',reference=reference)
    rejected = self.root/'not-a-placeholder'
    self.assertFalse(convert(self.source,rejected,'book',table_profile=self.profile)['complete'])
    self.assertEqual(list(records(rejected/'report.jsonl'))[-1]['reason'],
                     'ValueError:table_review_expected_placeholder_gloss')
    self.profile['rows'].clear()
    self.decide(2,'correct_placeholder_gloss',2,meaning='遛狗',reference=reference)
    original, repaired = self.root/'original-marker', self.root/'repaired-marker'
    convert(self.source,original,'book')
    manifest = convert(self.source,repaired,'book',table_profile=self.profile)
    self.assertEqual(validate(repaired),manifest)
    self.assertEqual((original/'items.jsonl').read_bytes(),(repaired/'items.jsonl').read_bytes())
    entry = next(records(repaired/'entries.jsonl'))
    self.assertEqual(entry['entry_id'],next(records(original/'entries.jsonl'))['entry_id'])
    self.assertEqual(entry['senses'][0]['glosses'][0]['text'],'遛狗')
    row = next(row for row in records(repaired/'report.jsonl') if row['location']=='Vocabulary!2')
    self.assertEqual(row['raw'], self.original['Vocabulary!2'])
    package = self.root/'repaired-package'
    self.assertEqual(build(repaired,package),verify(package))

  def test_followup_keeps_prior_row_and_headerless_mapping(self):
    workbook = openpyxl.Workbook()
    sheet = workbook.active
    sheet.title = 'Vocabulary'
    sheet.append(['café', '无'])
    sheet.append(['refrain from doing sth.', '找不到解释'])
    workbook.save(self.source)
    workbook.close()
    self.profile['sha256'] = digest(self.source)
    self.original['Vocabulary!1'] = {'word':'café','meaning':'无'}
    self.original['Vocabulary!2'] = {'word':'refrain from doing sth.','meaning':'找不到解释'}
    reference = 'https://example.org/editorial/vocabulary'
    self.decide(1,'correct_placeholder_gloss',2,meaning='咖啡馆',reference=reference)
    item = {'path': 'source.xlsx', 'sha': '0'*40}
    source_id = 'lilinji/English:' + item['path']
    previous = self.root/'prior'
    columns = ['word','meaning']
    convert(self.source,previous,source_id,columns=columns,table_profile=self.profile)
    self.profile['rows'].clear()
    self.decide(2,'correct_placeholder_gloss',2,meaning='避免做某事',reference=reference)
    selected, options = spreadsheet_config({'output':previous}, item, self.profile['sha256'],
        set(), {'table_profile':self.profile})
    self.assertEqual(selected, {item['sha']})
    after = self.root/'followup'
    convert(self.source,after,source_id,columns=columns,**options)
    self.assertTrue(validate(after)['complete'])
    self.assertEqual((previous/'items.jsonl').read_bytes(), (after/'items.jsonl').read_bytes())
    glosses = [r['senses'][0]['glosses'][0]['text'] for r in records(after/'entries.jsonl')]
    self.assertEqual(glosses, ['咖啡馆', '避免做某事'])
    self.profile['rows']['Vocabulary!2']['meaning'] = '找不到解释'
    with self.assertRaisesRegex(ValueError, 'invalid_corrected_meaning'):
      convert(self.source,self.root/'still-placeholder',source_id,columns=columns,table_profile=self.profile)


if __name__ == '__main__':
  unittest.main()
