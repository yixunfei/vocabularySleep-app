import hashlib
import json
import pathlib
import sys
import tempfile
import unittest
from types import SimpleNamespace

sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[1]))
from compare_pdf_sources import compare
from pdf_layout import inline_candidate,layout_rows,line_status,pipe_candidate,validate_layout_profiles


class PdfLayoutEvidenceTests(unittest.TestCase):
  def test_inline_preserves_phrases_and_rejects_ambiguous_or_incomplete_rows(self):
    phrase = inline_candidate("switch off\u200b [swɪtʃ ɒf] (v.) 关闭")
    self.assertEqual((phrase['lemma'],phrase['pronunciation'],phrase['gloss']),
                     ('switch off','[swɪtʃ ɒf]','(v.) 关闭'))
    self.assertEqual(inline_candidate('practice /præktɪs/ v./n. 练习')['gloss'],'v./n. 练习')
    self.assertIsNone(inline_candidate('communicate /kəˈm...'))
    self.assertIsNone(inline_candidate('deal /diːl/ 交易 speak /spiːk/'))

  def test_join_uses_exact_lines_and_keeps_continuation_evidence(self):
    first,second = 'look /lʊk/ 看speak /spiːk/','v. 说'
    lines = [dict(text=raw,x0=1,top=n,x1=20,bottom=n+5) for n,raw in enumerate((first,second))]
    digest=lambda s:hashlib.sha256(s.encode()).hexdigest()
    def extract_lines(**options):
      self.assertEqual(options['y_tolerance'],5)
      return lines
    page = SimpleNamespace(extract_text_lines=extract_lines)
    profile = {'layout':'offset_baseline','joins':{'3':{
      'line':1,'split_at':first.index('speak'),'line_sha256':digest(first),'next_sha256':digest(second)}}}
    rows = layout_rows(page,3,profile)
    self.assertEqual([e['lemma'] for e in rows[0]['candidates']],['look','speak'])
    self.assertEqual([r['raw_text'] for r in rows],[first,second])
    self.assertEqual((rows[0]['through_line'],rows[1]['continued_from']),(2,1))
    lines[1]['text']='moved'
    with self.assertRaisesRegex(ValueError,'pdf_layout_join_preimage_mismatch'):
      layout_rows(page,3,profile)

  def test_layout_profile_is_bound_to_locked_blob_and_acquired_sha(self):
    item={'sha':'a'*40}
    source={'sha256':'b'*64}
    profile=dict(path='a.pdf',git_blob_sha1=item['sha'],sha256=source['sha256'],layout='inline',joins={})
    self.assertEqual(validate_layout_profiles([profile],{'a.pdf':item},{'a.pdf':source}),{'a.pdf':profile})
    with self.assertRaisesRegex(ValueError,'pdf_layout_profile_mismatch'):
      validate_layout_profiles([dict(profile,sha256='c'*64)],{'a.pdf':item},{'a.pdf':source})

  def test_pipe_roles_preserve_lexical_numerals_and_reject_row_numbers_and_headers(self):
    self.assertIsNone(pipe_candidate('7 | charming | ˈtʃɑːmɪŋ |'))
    self.assertIsNone(pipe_candidate('| 英文 | 音标 | 中文含义 |'))
    self.assertEqual(line_status('| 中文含义 | 雅思单词 | 音标 |'),'header')
    self.assertEqual(line_status('| ---- | --- | ---- |'),'separator')
    self.assertEqual(pipe_candidate('| 98 | 666 | six six six | 弹幕 |')['lemma'],'666')
    swapped = pipe_candidate('| 1 | electric | 带电的 | /ɪˈlektrɪk/ |','gloss_then_ipa_pipe')
    self.assertEqual((swapped['lemma'],swapped['gloss'],swapped['source_number']),('electric','带电的',1))
    gloss_first = pipe_candidate('| 伪造 | forgery | /ˈfɔːdʒəri/ |','gloss_first_pipe')
    self.assertEqual(gloss_first['lemma'],'forgery')
    self.assertEqual(pipe_candidate('| 1 | exchange /ɪksˈtʃeɪndʒ/ | 交换 |',
                                    'numbered_inline_pipe')['source_number'],1)

  def test_numbered_wrapped_gloss_stays_tied_to_the_original_ordinal(self):
    first,second = '77 | full phrase | fʊl freɪz','| 完整释义'
    lines = [dict(text=raw,x0=1,top=n,x1=20,bottom=n+5) for n,raw in enumerate((first,second))]
    digest=lambda s:hashlib.sha256(s.encode()).hexdigest()
    page = SimpleNamespace(extract_text_lines=lambda **options:lines)
    profile = {'layout':'numbered_offset_pipe','joins':{'4':{
      'line':1,'line_sha256':digest(first),'next_sha256':digest(second)}}}
    rows=layout_rows(page,4,profile)
    self.assertEqual(rows[0]['candidates'][0]['source_number'],77)
    self.assertEqual(rows[0]['candidates'][0]['gloss'],'完整释义')
    self.assertEqual(rows[1]['status'],'continuation')

  def test_reviewed_numbered_table_recovers_empty_tail_and_bound_transposed_row(self):
    layout = 'numbered_with_notes_pipe'
    empty_tail = '| 5 | accumulate | əˈkjuː mjəleɪt | 积累（疲劳） | |'
    self.assertIsNone(pipe_candidate(empty_tail))
    self.assertEqual(pipe_candidate(empty_tail,layout)['lemma'],'accumulate')
    self.assertIsNone(pipe_candidate('| 65 | 桃源 | ˈtaɪˈpeɪ | peach garden | 彩蛋词 |',layout))
    self.assertIsNone(pipe_candidate('| term | tɜːm | 术语 | |',layout))
    self.assertEqual(line_status('| 序 号 | 单 词 | 音 标 | 中 文 释 义'), 'header')

    first,second = '| 64 | 对面的 | opposite | ˈɒpəzɪt | 对面的小','姐姐 |'
    lines = [dict(text=raw,x0=1,top=n,x1=20,bottom=n+5) for n,raw in enumerate((first,second))]
    digest = lambda s: hashlib.sha256(s.encode()).hexdigest()
    page = SimpleNamespace(extract_text_lines=lambda **options:lines)
    profile = {'layout': layout, 'joins': {'3': {
      'line':1,'line_sha256':digest(first),'next_sha256':digest(second)}}}
    rows = layout_rows(page,3,profile)
    candidate, = rows[0]['candidates']
    self.assertEqual((candidate['source_number'],candidate['lemma'],candidate['gloss']), (64,'opposite','对面的'))
    self.assertEqual([r['raw_text'] for r in rows],[first,second])
    self.assertEqual((rows[0]['through_line'],rows[1]['continued_from']),(2,1))
    lines[1]['text']='另一行 |'
    with self.assertRaisesRegex(ValueError,'pdf_layout_join_preimage_mismatch'):
      layout_rows(page,3,profile)


class PdfStructuredComparisonTests(unittest.TestCase):
  def setUp(self):
    tmp=tempfile.TemporaryDirectory()
    self.addCleanup(tmp.cleanup)
    self.root=pathlib.Path(tmp.name)
    self.commit='f'*40
    self.source_pdf='words.pdf'
    self.lock={'commit':self.commit,'files':[
      dict(path=self.source_pdf,sha='f'*40,classification='pdf_wordlist_candidate')]}
    self.pdf_file=self.root/'page.jsonl'
    def entry(lemma,gloss):
      return dict(lemma=lemma,gloss=gloss,status='unreviewed')
    extracted=[entry('cafe\u0301','咖啡'),entry('book','书'),entry('Polish','擦亮'),entry('unknown','未知')]
    page=dict(page=1,source_id='lilinji/English:'+self.source_pdf,git_blob_sha1='f'*40,source_sha256='f'*64,
              rows=[dict(candidate_entry=e,bbox=[1,2,3,4]) for e in extracted])
    self.write_lines(self.pdf_file,[page])
    self.extraction=self.ledger([dict(path=self.source_pdf,git_blob_sha1='f'*40,sha256='f'*64,
      source_unchanged=True,status='extracted_pending_review',output=str(self.pdf_file),
      candidate_rows=4,pages=1,release_allowed=False)])
    self.governance=self.ledger([
      self.structured('partial','a',False,[('book','书')]),
      self.structured('complete','b',True,[('café','咖啡'),('book','预订'),('polish','擦亮')]),
    ])

  def ledger(self,rows):
    return {'commit':self.commit,'expected':len(rows),'processed':len(rows),'files':rows}

  def write_lines(self,path,rows):
    path.write_text(''.join(json.dumps(r,ensure_ascii=False)+'\n' for r in rows),encoding='utf-8',newline='\n')

  def structured(self,name,character,complete,entries):
    directory=self.root/name
    directory.mkdir()
    path=name+'.xlsx'
    self.lock['files'].append(dict(path=path,sha=character*40,classification='structured'))
    files,items,lexicon=[],[],[]
    for index,(lemma,text) in enumerate(entries,1):
      lexicon.append(dict(entry_id=str(index),lemma=lemma,language='en',
                          senses=[{'glosses':[{'language':'zh','text':text}]}]))
      items.append(dict(entry_id=str(index),item_id=f'{name}-{index}',
        source_ref=dict(source_id='lilinji/English:'+path,sha256=character*64,location=f'Sheet!{index}')))
    for filename,data in (('entries.jsonl',lexicon),('items.jsonl',items)):
      stream=directory/filename
      self.write_lines(stream,data)
      raw=stream.read_bytes()
      files.append(dict(path=filename,sha256=hashlib.sha256(raw).hexdigest(),bytes=len(raw)))
    manifest=dict(files=files,complete=complete,release_allowed=False,entries=len(entries),items=len(items),
                  source=dict(source_id='lilinji/English:'+path,sha256=character*64))
    (directory/'manifest.json').write_text(json.dumps(manifest),encoding='utf-8')
    return dict(path=path,git_blob_sha1=character*40,sha256=character*64,output=str(directory),
      status='structure_complete' if complete else 'quarantined',entries=len(entries),items=len(items),
      release_allowed=False)

  def test_separates_exact_lemma_and_gloss_casefold_and_partial_witnesses(self):
    output=self.root/'comparison'
    summary=compare(self.extraction,self.governance,self.lock,output)
    self.assertEqual(summary['relation_counts'],{
      'exact_lemma_and_gloss:structure_complete':1,'exact_lemma_and_gloss:quarantined':1,
      'folded_lemma_and_gloss:structure_complete':1,'no_accepted_witness':1,
    })
    self.assertFalse(summary['release_allowed'])
    rows=[json.loads(line) for line in (output/'candidates.jsonl').read_text('utf-8').splitlines()]
    example=rows[1]['witnesses']
    self.assertEqual(example['structure_complete']['exact_lemma']['location'],'Sheet!2')
    self.assertEqual(example['quarantined']['exact_lemma_and_gloss']['location'],'Sheet!1')

  def test_wrong_staging_hash_or_incomplete_ledger_refuses_output(self):
    out=self.root/'incomplete'
    with self.assertRaisesRegex(ValueError,'comparison_ledger_scope_mismatch'):
      compare(self.extraction,dict(self.governance,processed=1),self.lock,out)
    source=self.root/'partial'/'entries.jsonl'
    source.write_text(source.read_text('utf-8').replace('书','图书'),encoding='utf-8')
    with self.assertRaisesRegex(ValueError,'comparison_stage_file_changed'):
      compare(self.extraction,self.governance,self.lock,out)
    self.assertFalse(out.exists())


if __name__=='__main__': unittest.main()
