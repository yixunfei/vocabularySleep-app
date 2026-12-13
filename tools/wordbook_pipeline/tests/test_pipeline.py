import json,pathlib,sqlite3,sys,tempfile,unittest
from contextlib import closing
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[1]))
from pipeline import convert,validate,records
from package import build,verify
from model import apply_overlay
from inventory import digest
from verify_local_capacity import check_matching_fixtures, eligible_books
class PipelineTests(unittest.TestCase):
  def setUp(self):
    self.temp=tempfile.TemporaryDirectory(); self.p=pathlib.Path(self.temp.name)
  def tearDown(self): self.temp.cleanup()
  def source(self,rows,name='source.json'):
    p=self.p/name;p.write_text(json.dumps({'entries':rows},ensure_ascii=False),encoding='utf-8');return p
  def run_convert(self,rows,name='one',source_id='test'):
    return convert(self.source(rows),self.p/name,source_id)

  def test_local_capacity_admits_the_historical_and_full_inventory(self):
    reviewed = ['en_zh_15000_wordbook', '中文-希腊语_12000']
    names = reviewed + [f'sample {i}' for i in range(30)]
    rows = [dict(name=name, bookId=str(i), entries=15000 if i == 0 else 12000,
                 items=15000 if i == 0 else 12000, package=f'p/{i}') for i, name in enumerate(names)]
    manifest = dict(format='wordbook.local-capacity.v1', releaseAllowed=False, books=rows)
    self.assertEqual(len(eligible_books(manifest)), 32)
    held = [dict(name=row['name'], bookId=row['bookId'], holdReasons={'input': 1}) for row in rows[:2]]
    self.assertEqual(len(eligible_books(dict(manifest, books=held + rows[2:]))), 30)
    with self.assertRaisesRegex(ValueError, 'unexpected 32-book capacity scope'):
      eligible_books(dict(manifest, books=held[:1] + rows[1:]))
    with self.assertRaisesRegex(ValueError, 'unexpected capacity book or occurrence count'):
      eligible_books(dict(manifest, books=[dict(rows[0], items=12000)] + rows[1:]))

  def test_stability_and_diff(self):
    self.run_convert([{'word':'bank','meaning':'银行'},{'word':'cat','meaning':'猫'}])
    before={e['lemma']:e for e in records(self.p/'one/entries.jsonl')}
    self.run_convert([{'word':'cat','meaning':'猫咪'},{'word':'bank','meaning':'银行'}],'two')
    after={e['lemma']:e for e in records(self.p/'two/entries.jsonl')}
    self.assertEqual(before['cat']['entry_id'],after['cat']['entry_id']);self.assertNotEqual(before['cat']['revision'],after['cat']['revision'])
    bi={i['entry_id']:i for i in records(self.p/'one/items.jsonl')};ai={i['entry_id']:i for i in records(self.p/'two/items.jsonl')}
    eid=before['cat']['entry_id'];self.assertEqual(bi[eid]['item_id'],ai[eid]['item_id']);self.assertNotEqual(bi[eid]['ordinal'],ai[eid]['ordinal'])
  def test_ambiguity_pollution_duplicates(self):
    m=self.run_convert([{'word':'a','meaning':'一'},{'word':'a','meaning':'一'},{'word':'bank','meaning':'河岸'},{'word':'bank','meaning':'银行'},{'word':'bad','meaning':'[object Object]'},{}])
    self.assertEqual(m['counts'],{'accepted':1,'merged':1,'quarantined':4});self.assertFalse(m['complete'])
    with self.assertRaises(ValueError): build(self.p/'one',self.p/'pkg')
  def test_extensions_and_overlay(self):
    extra={'null':None,'zero':0,'false':False,'empty':[],'fields':[{'type':'audio','style':{'color':'red'},'media':'https://example.test/a'}]}
    self.run_convert([dict(word='x',meaning='义',custom=extra)])
    e=next(records(self.p/'one/entries.jsonl'));self.assertEqual(e['extensions']['source']['custom'],extra)
    self.assertEqual(apply_overlay({'a':1,'b':2},[{'op':'clear','path':['a']},{'op':'set','path':['b'],'value':None}]),{'b':None})
  def test_reproducible_and_tamper(self):
    self.run_convert([{'word':'cat','meaning':'猫'}]); build(self.p/'one',self.p/'a');build(self.p/'one',self.p/'b')
    self.assertEqual({p.name:p.read_bytes() for p in (self.p/'a').iterdir()},{p.name:p.read_bytes() for p in (self.p/'b').iterdir()})
    self.assertTrue(verify(self.p/'a')['verified']);(self.p/'a/entries-00000.jsonl.gz').write_bytes(b'bad')
    with self.assertRaises(ValueError):verify(self.p/'a')
  def test_compact_sqlite_preserves_records_and_is_reproducible(self):
    self.run_convert([{'word':'cat','meaning':'猫','extra':{'original':False}}])
    stage = self.p / 'one'
    normal, first, second = (self.p / name for name in ('normal','compact-a','compact-b'))
    expected = build(stage, normal)
    self.assertEqual(build(stage, first, compact_sqlite=True), expected)
    self.assertEqual(build(stage, second, compact_sqlite=True), expected)
    self.assertEqual({p.name:p.read_bytes() for p in first.iterdir()},
                     {p.name:p.read_bytes() for p in second.iterdir()})
    with closing(sqlite3.connect(first/'content.sqlite')) as db:
      self.assertEqual(db.execute('PRAGMA page_size').fetchone(), (32768,))
    for shard in normal.glob('*.jsonl.gz'):
      self.assertEqual(shard.read_bytes(), (first/shard.name).read_bytes())

  def test_packed_sqlite_is_deterministic_and_rejects_false_length(self):
    self.run_convert([{'word': 'cat', 'meaning': '猫', 'extra': 'original ' * 100}])
    stage = self.p / 'one'
    normal, first, second = (self.p / name for name in ('normal', 'packed-a', 'packed-b'))
    expected = build(stage, normal)
    self.assertEqual(build(stage, first, compact_sqlite=True, packed_sqlite=True), expected)
    self.assertEqual(build(stage, second, compact_sqlite=True, packed_sqlite=True), expected)
    self.assertEqual({p.name: digest(p) for p in first.iterdir()},
                     {p.name: digest(p) for p in second.iterdir()})
    for shard in normal.glob('*.jsonl.gz'):
      self.assertEqual(digest(shard), digest(first/shard.name))
    database = first / 'content.sqlite'
    with closing(sqlite3.connect(database)) as db:
      packed = db.execute('SELECT detail FROM entries').fetchone()[0]
      self.assertIsInstance(packed, bytes)
      length = int.from_bytes(packed[:4], 'big')
      db.execute('UPDATE entries SET detail=?', ((length - 1).to_bytes(4, 'big') + packed[4:],))
      db.commit()
    manifest_path = first / 'manifest.json'
    manifest = json.loads(manifest_path.read_bytes())
    next(f for f in manifest['files'] if f['kind'] == 'sqlite')['sha256'] = digest(database)
    manifest_path.write_text(json.dumps(manifest), encoding='utf-8')
    with self.assertRaisesRegex(ValueError, 'sqlite_json_decompression'):
      verify(first)

  def test_capacity_comparison_accepts_only_physical_package_changes(self):
    row = dict(bookId='book', sourceSha256='source', packageSha256='old', packageBytes=120)
    old = dict(governanceSha256='ledger', books=[row])
    compact = dict(old, books=[dict(row, packageSha256='compact', packageBytes=80)])
    def inputs(payload):
      return {'book': dict(words=['cat'], normalized=['cat'],
                           files={'entries-00000.jsonl.gz':payload})}
    check_matching_fixtures(compact, inputs('first'), old, inputs('first'))
    with self.assertRaises(AssertionError):
      check_matching_fixtures(compact, inputs('changed'), old, inputs('first'))
    compact['books'][0]['sourceSha256'] = 'unrelated'
    with self.assertRaises(AssertionError):
      check_matching_fixtures(compact, inputs('first'), old, inputs('first'))
  def test_csv_multiline_bom_and_tsv(self):
    for ext,content in [('csv','\ufeffword,meaning\n"a b","义一\n义二"\n'),('tsv','word\tmeaning\na b\t义\n')]:
      p=self.p/f'a.{ext}';p.write_text(content,encoding='utf-8');m=convert(p,self.p/ext,'test');self.assertTrue(m['complete'])
  def test_invalid_encoding_json_no_overwrite(self):
    p=self.p/'bad.json';p.write_bytes(b'{bad');m=convert(p,self.p/'bad','test');self.assertFalse(m['complete'])
    with self.assertRaises(FileExistsError): convert(p,self.p/'bad','test')
    p=self.p/'bad.txt';p.write_bytes(b'\xff');self.assertFalse(convert(p,self.p/'txt','test')['complete'])
  def test_multilingual_homographs(self):
    m=self.run_convert([{'entry_id':'1','lemma':{'text':'gift','language':'en'},'glosses':[{'lang':'zh','text':'礼物'}]},{'entry_id':'2','lemma':{'text':'Gift','language':'de'},'glosses':[{'lang':'zh','text':'毒'}]},{'entry_id':'3','lemma':{'text':'gift','language':'en'},'glosses':[{'lang':'zh','text':'赋予'}]}]);self.assertEqual(m['entries'],3)
  def test_xlsx_all_sheets_formula(self):
    import openpyxl
    w=openpyxl.Workbook();s=w.active;s.append(['单词','释义']);s.append(['cat','猫']);s=w.create_sheet('second');s.append(['单词','释义']);s.append(['dog','=1+2']);p=self.p/'a.xlsx';w.save(p);w.close()
    m=convert(p,self.p/'xlsx','test');self.assertEqual(m['counts'],{'excluded':2,'accepted':1,'quarantined':1})
  def test_identity_scoped_to_book(self):
    self.run_convert([{'word':'cat','meaning':'猫'}]);self.run_convert([{'word':'cat','meaning':'猫'}],'two','other')
    a=next(records(self.p/'one/items.jsonl'));b=next(records(self.p/'two/items.jsonl'));self.assertNotEqual(a['item_id'],b['item_id'])
  def test_dynamic_fields_and_v1_pos_labels(self):
    self.run_convert([{'word':'x','entryUid':'stable','fields':[{'key':'meaning','value':'释义','style':{'color':'red'},'media':[]}]}])
    e=next(records(self.p/'one/entries.jsonl'));self.assertEqual(e['senses'][0]['glosses'][0]['text'],'释义');self.assertIn('fields',e['extensions']['source'])
    self.run_convert([{'lemma':{'text':'行','language':'zh'},'parts_of_speech':['verb'],'glosses':[{'lang':'en','text':'walk'}]}],'two')
    self.assertEqual(next(records(self.p/'two/entries.jsonl'))['extensions']['source']['pos_labels'],['verb'])
  def test_headerless_and_unknown_manifest(self):
    p=self.p/'a.csv';p.write_text('method,方法\n',encoding='utf-8')
    m=convert(p,self.p/'one','test',columns=['word','meaning']);self.assertEqual(m['entries'],1)
    mp=self.p/'one/manifest.json';m['unknown']=True;mp.write_text(json.dumps(m),encoding='utf-8')
    with self.assertRaises(ValueError):validate(self.p/'one')
  def test_word_is_valid_headerless_data(self):
    p=self.p/'a.csv';p.write_text('word,单词\n',encoding='utf-8')
    self.assertEqual(convert(p,self.p/'one','test',columns=['word','meaning'])['entries'],1)
  def test_no_example_truncation(self):
    examples=[{'text':str(i)} for i in range(200)]
    self.run_convert([{'word':'cat','meaning':'猫','examples':examples}])
    self.assertEqual(next(records(self.p/'one/entries.jsonl'))['examples'],examples)
if __name__=='__main__':unittest.main()
