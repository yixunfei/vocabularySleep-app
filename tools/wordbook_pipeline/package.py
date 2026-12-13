"""Deterministic gzip chunks and isolated SQLite content prototype."""
import gzip, hashlib, json, pathlib, sqlite3, zlib
from inventory import digest
from model import VERSION, dumps
from pipeline import validate, records, write_json, new_dir
import validation
import package_media
CHUNK=2*1024*1024
ROW_LIMIT=4*1024*1024
DDL='''
PRAGMA foreign_keys=ON;
CREATE TABLE entries(entry_id TEXT PRIMARY KEY, revision TEXT NOT NULL, lemma TEXT NOT NULL, language TEXT NOT NULL, detail TEXT NOT NULL);
CREATE INDEX entry_lemma ON entries(language,lemma);
CREATE TABLE books(book_id TEXT PRIMARY KEY, detail TEXT NOT NULL);
CREATE TABLE book_items(item_id TEXT PRIMARY KEY,book_id TEXT NOT NULL REFERENCES books(book_id),entry_id TEXT NOT NULL REFERENCES entries(entry_id),ordinal INTEGER NOT NULL,source_ref TEXT NOT NULL);
CREATE INDEX book_order ON book_items(book_id,ordinal);
'''
def _encode_row(value, packed):
  raw = dumps(value)
  if packed:
    text = raw.encode('utf-8')
    payload = len(text).to_bytes(4, 'big') + zlib.compress(text, 6)
    if len(payload) < len(text):
      return payload
  return raw


def _decode_row(value, packed):
  if isinstance(value, str) and len(value.encode('utf-8')) <= ROW_LIMIT:
    return value
  if not packed or not isinstance(value, bytes) or len(value) <= 4:
    raise ValueError('sqlite_json_storage')
  size = int.from_bytes(value[:4], 'big')
  if not len(value) < size <= ROW_LIMIT:
    raise ValueError('sqlite_json_decoded_size')
  decoder = zlib.decompressobj()
  result = decoder.decompress(value[4:], size + 1)
  if len(result) != size or not decoder.eof or decoder.unused_data:
    raise ValueError('sqlite_json_decompression')
  return result.decode('utf-8')


def build(source,out, *, compact_sqlite=False, packed_sqlite=False, media_root=None):
  m=validate(source); source=pathlib.Path(source); out=new_dir(out); files=[]
  for name in ('entries','items'):
    chunk=bytearray(); index=0; count=0
    def flush():
      filename=f'{name}-{index:05d}.jsonl.gz'; raw=gzip.compress(bytes(chunk),compresslevel=9,mtime=0); (out/filename).write_bytes(raw)
      files.append(dict(path=filename,sha256=hashlib.sha256(raw).hexdigest(),bytes=len(raw),uncompressed_bytes=len(chunk),records=count,kind=name))
    with (source/f'{name}.jsonl').open('rb') as f:
      for line in f:
        if chunk and len(chunk)+len(line)>CHUNK:
          flush(); index+=1; chunk=bytearray(); count=0
        chunk.extend(line); count+=1
      if chunk: flush()
  db=sqlite3.connect(out/'content.sqlite'); db.executescript(DDL)
  db.execute('insert into books values(?,?)',(m['book']['book_id'],dumps(m['book'])))
  media_names = set()
  for e in records(source/'entries.jsonl'):
    media_names.update(package_media.references(e))
    if len(media_names) > 10000:
      raise ValueError('media_count_limit')
    detail = {k:v for k,v in e.items() if k not in ('entry_id','revision','lemma','language')}
    db.execute('insert into entries values(?,?,?,?,?)',
               (e['entry_id'], e['revision'], e['lemma'], e['language'], _encode_row(detail, packed_sqlite)))
  for i in records(source/'items.jsonl'):
    db.execute('insert into book_items values(?,?,?,?,?)',
               (i['item_id'],i['book_id'],i['entry_id'],i['ordinal'],_encode_row(i['source_ref'], packed_sqlite)))
  db.commit()
  if compact_sqlite:
    db.execute('PRAGMA page_size=32768')
    db.execute('VACUUM')
    if db.execute('PRAGMA page_size').fetchone() != (32768,):
      raise RuntimeError('compact_sqlite_page_size')
  assert db.execute('pragma integrity_check').fetchone()[0]=='ok'
  assert not db.execute('pragma foreign_key_check').fetchall()
  db.close()
  files.append(dict(path='content.sqlite',sha256=digest(out/'content.sqlite'),bytes=(out/'content.sqlite').stat().st_size,kind='sqlite'))
  if media_names or media_root is not None:
    if len(media_names) + len(files) > 10000:
      raise ValueError('media_count_limit')
    remaining = package_media.PACKAGE_LIMIT - sum(info['bytes'] for info in files)
    files.extend(package_media.build_members(media_root, out, media_names, remaining))
  schema = package_media.SCHEMA if media_names else VERSION
  manifest = dict(schema=schema,tool_version=m['tool_version'],source=m['source'],book=m['book'],entries=m['entries'],items=m['items'],release_allowed=False,files=files,chunk_target=CHUNK)
  if packed_sqlite:
    manifest['sqlite_row_codec'] = 'zlib-v1'
  write_json(out/'manifest.json', manifest)
  return verify(out)

def verify(folder):
  p=pathlib.Path(folder); m=json.loads((p/'manifest.json').read_text(encoding='utf-8'))
  validation.manifest(m,package=True)
  declared_media = {f['path'] for f in m['files'] if f['kind'] == 'media'}
  outstanding_media = declared_media.copy()
  packed = m.get('sqlite_row_codec') == 'zlib-v1'
  db=sqlite3.connect(f'{(p/"content.sqlite").resolve().as_uri()}?mode=ro',uri=True)
  try:
    if db.execute('pragma integrity_check').fetchone()[0]!='ok' or db.execute('pragma foreign_key_check').fetchall(): raise ValueError('sqlite_integrity')
    for table, column in (('books', 'detail'), ('entries', 'detail'), ('book_items', 'source_ref')):
      storage = "NOT IN ('text','blob')" if packed and table != 'books' else "!= 'text'"
      if db.execute(f'SELECT 1 FROM {table} WHERE typeof({column}) {storage} '
                    f'OR length(CAST({column} AS BLOB))>? LIMIT 1', (ROW_LIMIT,)).fetchone():
        raise ValueError('sqlite_json_storage')
    if db.execute('select book_id,detail from books').fetchall()!=[(m['book']['book_id'],dumps(m['book']))]: raise ValueError('sqlite_book_parity')
    totals={'entries':0,'items':0}; seen={'entries':set(),'items':set()}
    names=[f['path'] for f in m['files']]
    if len(names)!=len(set(names)) or names.count('content.sqlite')!=1: raise ValueError('duplicate_package_files')
    for info in m['files']:
      name=info['path']
      if pathlib.PurePosixPath(name).name!=name or '\\' in name: raise ValueError('unsafe_path')
      if info['kind'] == 'media':
        package_media.checked_file(p/name, expected_bytes=info['bytes'])
        continue
      if digest(p/name)!=info['sha256'] or (p/name).stat().st_size!=info['bytes']: raise ValueError('file_integrity')
      if info['kind']=='sqlite': continue
      n=0; size=0
      with gzip.open(p/name,'rb') as f:
        while line:=f.readline(ROW_LIMIT+1):
          size+=len(line)
          if len(line)>ROW_LIMIT or size>CHUNK+ROW_LIMIT: raise ValueError('decompression_limit')
          e=json.loads(line); n+=1
          identity=e['entry_id'] if info['kind']=='entries' else e['item_id']
          if identity in seen[info['kind']]: raise ValueError('duplicate_package_record')
          seen[info['kind']].add(identity)
          if info['kind']=='entries':
            from model import validate_entry
            validate_entry(e)
            if declared_media:
              media = set(package_media.references(e))
              if not media <= declared_media:
                raise ValueError('undeclared_package_media')
              outstanding_media.difference_update(media)
            row=db.execute('select revision,lemma,language,detail from entries where entry_id=?',(e['entry_id'],)).fetchone()
            expected=(e['revision'],e['lemma'],e['language'],dumps({k:v for k,v in e.items() if k not in ('entry_id','revision','lemma','language')}))
          else:
            validation.item(e,m)
            row=db.execute('select book_id,entry_id,ordinal,source_ref from book_items where item_id=?',(e['item_id'],)).fetchone()
            expected=(e['book_id'],e['entry_id'],e['ordinal'],dumps(e['source_ref']))
          if row is None or (*row[:-1], _decode_row(row[-1], packed)) != expected:
            raise ValueError('sqlite_jsonl_parity')
      if n!=info['records'] or size!=info['uncompressed_bytes']: raise ValueError('chunk_count')
      totals[info['kind']]+=n
    for kind,table in [('entries','entries'),('items','book_items')]:
      if totals[kind]!=m[kind] or db.execute(f'select count(*) from {table}').fetchone()[0]!=m[kind]: raise ValueError('count_mismatch')
    if outstanding_media:
      raise ValueError('unreferenced_package_media')
  finally: db.close()
  return {'verified':True,'entries':m['entries'],'items':m['items'],'release_allowed':False}
