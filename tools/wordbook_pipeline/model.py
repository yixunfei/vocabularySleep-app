"""Canonical content mapping; unknown values remain lossless extensions."""
import hashlib, json, re, unicodedata, uuid
import validation
VERSION='pipeline.v2.0'

class ReviewedSourceRow(dict):
  def __init__(self, data, original, review):
    super().__init__(data)
    self.original = original
    self.review = review

def dumps(v): return json.dumps(v,ensure_ascii=False,sort_keys=True,separators=(',',':'),allow_nan=False)
def sha(v): return hashlib.sha256(dumps(v).encode()).hexdigest()
def uid(*parts): return str(uuid.uuid5(uuid.NAMESPACE_URL,dumps(parts)))
def language(v):
  if not isinstance(v,str) or not re.fullmatch(r'[A-Za-z]{2,8}(?:-[A-Za-z0-9]{1,8})*',v): raise ValueError('invalid_language')
  return v

def normalize(raw, lang, gloss_lang):
  if not isinstance(raw,dict): raise ValueError('record_not_object')
  if '_error' in raw: raise ValueError(raw['_error'])
  def check_depth(value,depth=0):
    if depth>32: raise ValueError('nesting_limit')
    if isinstance(value,dict):
      for v in value.values(): check_depth(v,depth+1)
    elif isinstance(value,list):
      for v in value: check_depth(v,depth+1)
  check_depth(raw)
  if '[object Object]' in dumps(raw): raise ValueError('object_object_pollution')
  word=raw.get('lemma',raw.get('word'))
  if isinstance(word,dict): lang=word.get('language',lang); word=word.get('text')
  if not isinstance(word,str) or not word.strip(): raise ValueError('missing_lemma')
  word=unicodedata.normalize('NFC',word.strip()); language(lang); language(gloss_lang)
  senses=[]; consumed=set(); merged=[]
  def glosses(values):
    if isinstance(values,str): values=[values]
    if not isinstance(values,list): raise ValueError('invalid_glosses')
    result=[]
    for g in values:
      if isinstance(g,str): g={'language':gloss_lang,'text':g}
      elif isinstance(g,dict):
        g=dict(g); g['language']=g.pop('lang',g.get('language',gloss_lang))
      else: raise ValueError('invalid_gloss')
      if not isinstance(g.get('text'),str): raise ValueError('invalid_gloss_text')
      language(g['language'])
      if g['text'].strip() and g not in result: result.append(g)
    return result
  parts=raw.get('parts_of_speech',[])
  if not isinstance(parts,list): raise ValueError('invalid_parts_of_speech')
  pos_labels=[p for p in parts if isinstance(p,str)]
  parts=[p for p in parts if not isinstance(p,str)]
  if pos_labels: consumed.add('parts_of_speech')
  for part in parts:
    if not isinstance(part,dict): raise ValueError('invalid_pos')
    groups=part.get('sense_groups',[])
    if not isinstance(groups,list): raise ValueError('invalid_sense_groups')
    if groups:
      for group in groups:
        if not isinstance(group,dict): raise ValueError('invalid_sense_group')
        gs=glosses(group.get('glosses',[]))
        s={'glosses':gs}
        if part.get('pos'): s['pos']=part['pos']
        extra={k:v for k,v in group.items() if k!='glosses'}
        if extra: s['extensions']=extra
        senses.append(s)
    else:
      gs=glosses(part.get('glosses',part.get('zh',[])))
      if gs: senses.append(dict(pos=part.get('pos',''),glosses=gs))
  if parts:
    # Retain POS-scoped examples/pronunciation and non-projection data.
    remaining=[]
    for part in parts:
      extra={k:v for k,v in part.items() if k not in ('pos','sense_groups','zh','glosses')}
      pg=glosses(part.get('zh',part.get('glosses',[])))
      known=[g for s in senses for g in s['glosses']]
      if any(g not in known for g in pg): extra['unmapped_glosses']=pg
      if extra: remaining.append(dict(pos=part.get('pos'),data=extra))
    consumed.add('parts_of_speech')
  else: remaining=[]
  for field in raw.get('fields',[]):
    if not isinstance(field,dict): raise ValueError('invalid_dynamic_field')
    if field.get('key') in ('meaning','meanings_zh','glosses'):
      gs=glosses(field.get('value',[]))
      known=[g for sense in senses for g in sense['glosses']]
      extra=[g for g in gs if g not in known]
      if extra: senses.append({'glosses':extra})
  for key in ('glosses','meanings_zh','meaning','translation','primaryGloss'):
    if key not in raw: continue
    gs=glosses(raw[key]); consumed.add(key)
    known=[g for s in senses for g in s['glosses']]
    if key=='meaning' and senses and raw[key]=='；'.join(g['text'] for g in known):
      merged.append(key); continue
    extra=[g for g in gs if g not in known]
    if extra: senses.append({'glosses':extra})
    elif gs: merged.append(key)
  if not any(s['glosses'] for s in senses): raise ValueError('missing_gloss')
  content=dict(lemma=word,language=lang,senses=senses)
  consumed.update(('word','lemma','id','entry_id','normalized_word'))
  for key in ('pronunciations','examples','forms','relations','media','style'):
    if key in raw:
      consumed.add(key)
      if raw[key] not in (None,'',[],{}): content[key]=raw[key]
  unknown={k:v for k,v in raw.items() if k not in consumed}
  # Preserve lemma script/other metadata, not a duplicate lemma text.
  if isinstance(raw.get('lemma'),dict):
    lm={k:v for k,v in raw['lemma'].items() if k not in ('text','language','normalized')}
    if lm: unknown['lemma_metadata']=lm
  if remaining: unknown['pos_details']=remaining
  if pos_labels: unknown['pos_labels']=pos_labels
  if unknown: content['extensions']={'source':unknown}
  return content,merged

def validate_entry(e):
  required={'entry_id','revision','lemma','language','senses'}
  validation.obj(e,required,{'pronunciations','examples','forms','relations','media','style','extensions'})
  if not required.issubset(e): raise ValueError('missing_entry_fields')
  if set(e)-required-{'pronunciations','examples','forms','relations','media','style','extensions'}: raise ValueError('unknown_entry_fields')
  uuid.UUID(e['entry_id']); language(e['language'])
  if not isinstance(e['lemma'],str) or not e['lemma'].strip(): raise ValueError('invalid_lemma')
  if not isinstance(e['senses'],list) or not e['senses']: raise ValueError('invalid_senses')
  for s in e['senses']:
    validation.obj(s,('glosses',),('pos','extensions'))
    if 'pos' in s and not isinstance(s['pos'],str): raise ValueError('invalid_pos')
    if 'extensions' in s and not isinstance(s['extensions'],dict): raise ValueError('invalid_sense_extensions')
    if not isinstance(s.get('glosses'),list): raise ValueError('invalid_glosses')
    for g in s['glosses']:
      if not isinstance(g,dict) or not {'language','text'}<=g.keys(): raise ValueError('invalid_gloss')
      language(g['language'])
      if not isinstance(g['text'],str) or not g['text'].strip(): raise ValueError('invalid_gloss')
  if not any(s['glosses'] for s in e['senses']): raise ValueError('missing_gloss')
  if e['revision']!=sha({k:v for k,v in e.items() if k not in ('entry_id','revision')}): raise ValueError('revision_mismatch')

def apply_overlay(base,ops):
  result=json.loads(dumps(base))
  for op in ops:
    path=op['path']
    if not isinstance(path,list) or not path or any(not isinstance(k,str) for k in path): raise ValueError('invalid_overlay_path')
    target=result
    for key in path[:-1]: target=target.setdefault(key,{})
    if op['op']=='set': target[path[-1]]=op['value']
    elif op['op']=='clear': target.pop(path[-1],None)
    else: raise ValueError('unknown_overlay_op')
  return result
