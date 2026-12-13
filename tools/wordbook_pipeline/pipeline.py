"""Conversion engine. Staging database bounds duplicate detection memory."""
import collections, json, pathlib, sqlite3
from adapters import corrected_text_fields, read_rows, metadata, MAX_ROW, SourceBlankLine, SourceHeader
from gloss_review import resolve_gloss_reviews, validate_gloss_reviews
from model import VERSION, ReviewedSourceRow, dumps, sha, uid, normalize, validate_entry
from inventory import digest
from pronunciation_review import resolve_reviewed_pronunciations, validate_pronunciation_reviews
from table_review import corrected_formula_fields, corrected_placeholder_fields, supplemented_empty_gloss_fields
import validation
TOOL='0.2.0'
def write_json(p,obj): p.write_text(dumps(obj)+'\n',encoding='utf-8',newline='\n')
def new_dir(p):
  p=pathlib.Path(p); p.mkdir(parents=True,exist_ok=False); return p

def convert(source,out,source_id,lang='en',gloss_lang='zh',registry=None,columns=None,*,
            text_profile=None,table_profile=None,pronunciation_profile=None,gloss_profile=None):
  validation.text(source_id)
  previous=json.loads(pathlib.Path(registry).read_text(encoding='utf-8')) if registry else {}
  if registry: validation.registry(previous, source_id)
  source=pathlib.Path(source)
  source_hash=digest(source)
  adapter=dict(language=lang,gloss_language=gloss_lang,columns=columns)
  if text_profile is not None:
    if source.suffix.lower() != '.txt' or columns is not None:
      raise ValueError('text_profile_requires_txt')
    validation.text_profile(text_profile, source_hash)
    adapter['text_profile']=text_profile
  if table_profile is not None:
    validation.table_profile(table_profile, source_hash, source.suffix.lower())
    adapter['table_profile']=table_profile
  if pronunciation_profile is not None:
    validation.pronunciation_profile(pronunciation_profile, source_hash, source.suffix.lower())
    adapter['pronunciation_profile']=pronunciation_profile
  if gloss_profile is not None:
    validation.gloss_profile(gloss_profile, source_hash, source.suffix.lower())
    adapter['gloss_profile']=gloss_profile
  out=new_dir(out)
  counts=collections.Counter(); fatal=None; exclusions={}
  db=sqlite3.connect(out/'staging.sqlite')
  db.execute('create table rows(n integer primary key, loc text, raw text, content text, identity text, reason text, merged text, review text)')
  identities=previous.get('identities',{})
  try:
    for n,(loc,raw) in enumerate(read_rows(source,columns,text_profile,table_profile),1):
      reason=None; content=None; key=None; merged=[]
      original=raw.original if isinstance(raw,ReviewedSourceRow) else raw
      review=raw.review if isinstance(raw,ReviewedSourceRow) else None
      try:
        if isinstance(raw,(SourceHeader,SourceBlankLine)):
          is_header=isinstance(raw,SourceHeader)
          exclusions[loc]='source_header' if is_header else 'source_blank_line'
          raise ValueError('adapter_header' if is_header else 'source_blank_line')
        encoded=dumps(raw)
        if len(encoded.encode())>MAX_ROW or (review is not None and len(dumps(original).encode())>MAX_ROW):
          raise ValueError('row_size_limit')
        content,merged=normalize(raw,lang,gloss_lang)
        # Validate while still inside per-row disposition, so malformed senses
        # cannot abort output generation or leak an open staging connection.
        validate_entry(dict(content,entry_id=uid('validation'),revision=sha(content)))
        explicit=raw.get('entry_id',raw.get('entryUid',raw.get('id')))
        if explicit is not None and (type(explicit) not in (str,int) or not str(explicit).strip()): raise ValueError('invalid_source_id')
        key=dumps(['explicit',str(explicit)]) if explicit is not None else dumps(['lemma',content['language'],content['lemma']])
      except (ValueError,TypeError,RecursionError) as ex: reason=str(ex)
      db.execute('insert into rows values(?,?,?,?,?,?,?,?)',
                 (n,loc,dumps(original),dumps(content) if content else None,key,reason,dumps(merged),dumps(review) if review else None))
    db.commit()
  except Exception as ex:
    fatal=f'{type(ex).__name__}:{ex}'
    db.commit()
  db.execute('create index identities on rows(identity)')
  conflicts={r[0] for r in db.execute('select identity from rows where reason is null group by identity having count(distinct content)>1')}
  pronunciation_donors={}
  gloss_reviews={}
  if fatal is None:
    try:
      if pronunciation_profile is not None:
        resolved,pronunciation_donors=resolve_reviewed_pronunciations(db,conflicts,pronunciation_profile)
        conflicts.difference_update(resolved)
      if gloss_profile is not None:
        resolved,gloss_reviews=resolve_gloss_reviews(db,conflicts,gloss_profile,lang,gloss_lang)
        conflicts.difference_update(resolved)
    except ValueError as ex:
      fatal=f'{type(ex).__name__}:{ex}'
  book_id=uid('book',source_id); seen=set(); occurrences=collections.Counter(); entries=0; items=0
  with (out/'entries.jsonl').open('w',encoding='utf-8',newline='\n') as ef, (out/'items.jsonl').open('w',encoding='utf-8',newline='\n') as bf, (out/'report.jsonl').open('w',encoding='utf-8',newline='\n') as rf:
    for n,loc,raw,content,key,reason,merged,review in db.execute('select * from rows order by n'):
      report=dict(source_sha256=source_hash,location=loc,ordinal=n,merged_fields=json.loads(merged))
      if review: report.update(json.loads(review),raw=json.loads(raw))
      if loc in pronunciation_donors:
        report.update(pronunciation_review={'donor_location':pronunciation_donors[loc]},raw=json.loads(raw))
      gloss_review=gloss_reviews.get(loc)
      if gloss_review is not None: report.update(gloss_review=gloss_review,raw=json.loads(raw))
      if any(t in raw for t in ('常与冠词','常需结合搭配','常置于名词前')): report['warnings']=['template_text_review_required']
      if loc in exclusions:
        status='excluded'; report.update(reason=exclusions[loc],raw=json.loads(raw))
      elif reason or key in conflicts:
        status='quarantined'; report['reason']=reason or 'ambiguous_identity'; report['raw']=json.loads(raw)
        if gloss_review is not None and gloss_review['action']=='hold': report['reason']='gloss_semantic_review'
      elif key in seen:
        status='merged'; report['reason']='exact_duplicate_same_source_identity'; report['entry_id']=identities[key]
      else:
        seen.add(key); status='accepted'; eid=identities.setdefault(key,uid('entry',source_id,key))
        c=json.loads(content); e=dict(c,entry_id=eid,revision=sha(c)); validate_entry(e)
        ef.write(dumps(e)+'\n'); entries+=1
        report.update(entry_id=eid,reason='mapped')
      if status in ('accepted','merged'):
        eid=identities[key]; occurrences[eid]+=1
        # Identical occurrences share lexical content, never the arrangement.
        # Rank is among this exact identity's occurrences, not a source row ID.
        iid=uid('item',book_id,eid) if occurrences[eid]==1 else uid('item',book_id,eid,'occurrence',occurrences[eid])
        item=dict(item_id=iid,book_id=book_id,entry_id=eid,ordinal=n,source_ref={'source_id':source_id,'sha256':source_hash,'location':loc})
        bf.write(dumps(item)+'\n'); items+=1; report['item_id']=iid
      report['status']=status; counts[status]+=1; rf.write(dumps(report)+'\n')
    if fatal:
      counts['rejected']+=1; rf.write(dumps(dict(status='rejected',reason=fatal,location='file',source_sha256=source_hash))+'\n')
  db.close()
  write_json(out/'identity_registry.json',dict(schema=VERSION,source_id=source_id,identities=identities))
  manifest=dict(schema=VERSION,tool_version=TOOL,source=dict(source_id=source_id,sha256=source_hash,name=source.name,metadata=metadata(source) if not fatal else {},license_status='unresolved'),book=dict(book_id=book_id,revision=source_hash,source_language=lang,gloss_language=gloss_lang),adapter_config=adapter,counts=dict(counts),entries=entries,items=items,complete=not fatal and not counts['quarantined'] and entries>0,release_allowed=False)
  manifest['files']=[dict(path=name,sha256=digest(out/name),bytes=(out/name).stat().st_size) for name in ('entries.jsonl','items.jsonl','report.jsonl','identity_registry.json')]
  write_json(out/'manifest.json',manifest)
  return manifest

def records(path):
  with pathlib.Path(path).open(encoding='utf-8') as f:
    while line:=f.readline(MAX_ROW+1):
      if len(line.encode())>MAX_ROW: raise ValueError('row_size_limit')
      yield json.loads(line)

def validate_exclusion(row, reviewed_blanks, *, allow_header):
  if allow_header and row.get('reason') == 'source_header' and 'raw' in row: return
  raw = row.get('raw')
  if (row.get('reason') != 'source_blank_line' or row['location'] not in reviewed_blanks
      or type(row.get('ordinal')) is not int or f"line:{row['ordinal']}" != row['location']
      or not isinstance(raw,dict) or set(raw) != {'raw'} or not isinstance(raw['raw'],str)
      or raw['raw'].strip() or any(c in raw['raw'] for c in '\r\n')):
    raise ValueError('invalid_exclusion')
  reviewed_blanks.remove(row['location'])

def validate_table_review(report, decision):
  original=report.get('raw')
  if report.get('table_review') != decision or not isinstance(original,dict) or sha(original) != decision['before_sha256']:
    raise ValueError('table_review_report_mismatch')
  if decision['action'] == 'hold_formula':
    if report['status'] != 'quarantined' or report.get('reason') != 'formula_semantic_review':
      raise ValueError('table_review_hold_mismatch')
  elif report['status'] not in ('accepted','merged','quarantined'):
    raise ValueError('table_review_disposition_mismatch')

def record_corrected_revision(expected, report, fields, adapter):
  if report['status'] not in ('accepted','merged') or not report.get('entry_id'):
    raise ValueError('source_correction_disposition_mismatch')
  content, _ = normalize(fields, adapter['language'], adapter['gloss_language'])
  revision = sha(content)
  if expected.setdefault(report['entry_id'],revision) != revision:
    raise ValueError('source_correction_content_mismatch')

def validate(folder,strict=True):
  p=pathlib.Path(folder); m=json.loads((p/'manifest.json').read_text(encoding='utf-8'))
  validation.manifest(m)
  if m['schema']!=VERSION: raise ValueError('unsupported_schema')
  allowed={'schema','tool_version','source','book','counts','entries','items','complete','release_allowed','files','adapter_config'}
  if set(m)-allowed: raise ValueError('unknown_manifest_fields')
  if m['release_allowed'] is not False: raise ValueError('release_not_authorized')
  names=[f['path'] for f in m['files']]
  if sorted(names)!=sorted(['entries.jsonl','items.jsonl','report.jsonl','identity_registry.json']): raise ValueError('manifest_file_set')
  if strict and not m['complete']: raise ValueError('incomplete_conversion')
  for f in m['files']:
    name=f['path']
    if pathlib.PurePosixPath(name).name!=name or '\\' in name: raise ValueError('unsafe_path')
    if digest(p/name)!=f['sha256'] or (p/name).stat().st_size!=f['bytes']: raise ValueError('file_integrity')
  ids=set(); item_ids=set(); item_rows={}
  for e in records(p/'entries.jsonl'):
    validate_entry(e)
    if e['entry_id'] in ids: raise ValueError('duplicate_entry_id')
    ids.add(e['entry_id'])
  for i in records(p/'items.jsonl'):
    validation.item(i,m)
    if i['entry_id'] not in ids or i['book_id']!=m['book']['book_id']: raise ValueError('broken_reference')
    if i['item_id'] in item_ids: raise ValueError('duplicate_item_id')
    item_ids.add(i['item_id'])
    item_rows[i['item_id']]=i
  if len(ids)!=m['entries'] or len(item_ids)!=m['items']: raise ValueError('count_mismatch')
  counts=collections.Counter(r['status'] for r in records(p/'report.jsonl'))
  if dict(counts)!={k:v for k,v in m['counts'].items() if v}: raise ValueError('report_count_mismatch')
  accepted_entries=set(); accepted_items=set(); locations=set()
  adapter=m['adapter_config']
  profile=adapter.get('text_profile')
  table_reviews=dict(adapter.get('table_profile',{}).get('rows',{}))
  text_reviews={f'line:{n}': decision for n,decision in profile.get('corrected_lines',{}).items()} if profile else {}
  corrected_revisions={}
  pronunciation_profile=m['adapter_config'].get('pronunciation_profile')
  pronunciation_reviews=[]
  gloss_profile=m['adapter_config'].get('gloss_profile')
  gloss_reviews={}
  reviewed_blanks={f'line:{n}' for n in profile['blank_lines']} if profile else set()
  quarantined={f'line:{n}': reason for n,reason in profile['quarantine_lines'].items()} if profile else {}
  for r in records(p/'report.jsonl'):
    if r['source_sha256']!=m['source']['sha256']: raise ValueError('report_source_mismatch')
    location=r['location']
    validation.text(location)
    if location in locations: raise ValueError('duplicate_report_location')
    locations.add(location)
    if location in table_reviews:
      decision=table_reviews.pop(location)
      validate_table_review(r,decision)
      if decision['action'] == 'correct_formula_gloss':
        record_corrected_revision(corrected_revisions,r,corrected_formula_fields(r['raw'],decision),adapter)
      elif decision['action'] == 'correct_placeholder_gloss':
        record_corrected_revision(corrected_revisions,r,corrected_placeholder_fields(r['raw'],decision),adapter)
      elif decision['action'] == 'supplement_empty_gloss':
        record_corrected_revision(corrected_revisions,r,supplemented_empty_gloss_fields(r['raw'],decision),adapter)
    elif 'table_review' in r: raise ValueError('unexpected_table_review')
    if location in text_reviews:
      decision=text_reviews.pop(location)
      if r.get('text_review') != decision or location != f"line:{r.get('ordinal')}":
        raise ValueError('text_review_report_mismatch')
      record_corrected_revision(corrected_revisions,r,corrected_text_fields(r.get('raw'),decision),adapter)
    elif 'text_review' in r: raise ValueError('unexpected_text_review')
    if 'pronunciation_review' in r:
      if pronunciation_profile is None or 'table_review' in r:
        raise ValueError('unexpected_pronunciation_review')
      pronunciation_reviews.append(r)
    if 'gloss_review' in r:
      if gloss_profile is None or 'table_review' in r or 'pronunciation_review' in r:
        raise ValueError('unexpected_gloss_review')
      gloss_reviews[location]=r
    if location in quarantined:
      if r['status'] != 'quarantined' or r.get('reason') != quarantined.pop(location):
        raise ValueError('text_profile_quarantine_mismatch')
    if r['status'] in ('accepted','merged') and 'item_id' in r:
      i=item_rows.get(r.get('item_id'))
      if i is None or i['entry_id']!=r.get('entry_id') or i['source_ref']['location']!=r['location'] or i['ordinal']!=r.get('ordinal'):
        raise ValueError('report_output_mismatch')
      if r['status']=='accepted': accepted_entries.add(r['entry_id'])
      accepted_items.add(r['item_id'])
    elif r['status']=='merged' and r.get('entry_id') not in ids: raise ValueError('report_merge_mismatch')
    elif r['status']=='excluded': validate_exclusion(r,reviewed_blanks,allow_header=profile is None)
  if profile and not counts['rejected']:
    reviewed_pos={f'line:{n}' for n in profile['pos_lines']}
    if reviewed_blanks or quarantined or text_reviews or not reviewed_pos <= locations:
      raise ValueError('text_profile_report_location_missing')
  if table_reviews and not counts['rejected']: raise ValueError('table_review_report_location_missing')
  if corrected_revisions:
    for entry in records(p/'entries.jsonl'):
      wanted=corrected_revisions.pop(entry['entry_id'],None)
      if wanted is not None and entry['revision'] != wanted:
        raise ValueError('source_correction_content_mismatch')
    if corrected_revisions: raise ValueError('source_correction_entry_missing')
  if pronunciation_reviews or (pronunciation_profile is not None and not counts['rejected']):
    validate_pronunciation_reviews(pronunciation_reviews,pronunciation_profile,
      m['adapter_config']['language'],m['adapter_config']['gloss_language'],records(p/'entries.jsonl'))
  expected_items=counts['accepted']+counts['merged'] if m['tool_version']=='0.2.0' else counts['accepted']
  if accepted_entries!=ids or accepted_items!=item_ids or expected_items!=len(item_ids):
    raise ValueError('report_output_conservation')
  reg=json.loads((p/'identity_registry.json').read_text(encoding='utf-8'))
  validation.registry(reg,m['source']['source_id'])
  if not ids<=set(reg['identities'].values()): raise ValueError('registry_output_mismatch')
  if gloss_reviews or (gloss_profile is not None and not counts['rejected']):
    validate_gloss_reviews(gloss_reviews,gloss_profile,m['adapter_config']['language'],
      m['adapter_config']['gloss_language'],reg['identities'],records(p/'entries.jsonl'))
  return m
