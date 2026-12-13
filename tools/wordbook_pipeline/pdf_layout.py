"""Recover rows from explicitly reviewed layouts without changing the page text."""
import hashlib
import re


HEADERS = {'英文单词/短语 音标 中文含义', '单词 音标 中文含义', '单词 音标 中文释义'}
PIPE_HEADWORDS = {'单词','英文','英文单词','英文单词/短语','雅思单词','重点单词','词汇','单词（音标）'}
LAYOUTS = {'offset_baseline','inline','numbered_offset_pipe','numbered_inline_pipe',
           'numbered_with_notes_pipe','gloss_then_ipa_pipe','gloss_first_pipe'}
NUMBERED_PIPE_LAYOUTS = {'numbered_offset_pipe','numbered_with_notes_pipe'}
PRONUNCIATION = r'/[^/\[\]\n]+/|\[[^/\[\]\n]+\]'
INLINE = re.compile(rf"^([A-Za-z][A-Za-z0-9 ‘’.&()!+,-]*?)\s*({PRONUNCIATION})\s*(.+)$")
HAN = re.compile(r'[\u3400-\u9fff]')
DIGEST = re.compile('[a-f0-9]{64}')


def inline_candidate(raw):
  # Keep the raw line in the record. Ignore soft breaks and an observed
  # leading backtick outside the lemma when creating the comparison value.
  match = INLINE.fullmatch(raw.replace('\u200b','').strip().removeprefix(chr(96)))
  if not match: return None
  lemma, pronunciation, gloss = match.groups()
  if not HAN.search(gloss) or re.search(PRONUNCIATION,gloss): return None
  return {'lemma':lemma.strip(),'pronunciation':pronunciation,'gloss':gloss.strip(),
          'source_number':None,'status':'unreviewed'}

def pipe_parts(raw):
  return [part.strip() for part in raw.strip().strip('|').split('|')]


def pipe_candidate(raw, layout=None):
  parts = pipe_parts(raw)
  number = None
  if len(parts)==3 and layout=='numbered_inline_pipe' and parts[0].isascii() and parts[0].isdecimal():
    item = inline_candidate(parts[1]+' '+parts[2])
    if item: item['source_number']=int(parts[0])
    return item
  if layout=='numbered_with_notes_pipe' and len(parts)==5 and not parts[-1]:
    parts.pop()
  if len(parts)==4 and parts[0].isascii() and parts[0].isdecimal():
    number = int(parts.pop(0))
  if len(parts)!=3 or layout=='numbered_inline_pipe': return None
  lemma,pronunciation,gloss = parts
  if layout=='gloss_then_ipa_pipe': lemma,gloss,pronunciation = parts
  if layout=='gloss_first_pipe': gloss,lemma,pronunciation = parts
  if (not lemma or not gloss or lemma in PIPE_HEADWORDS or HAN.search(pronunciation)
      or not (re.search('[A-Za-z]',lemma) or (number is not None and lemma.isdecimal()))
      or (layout in NUMBERED_PIPE_LAYOUTS and number is None)):
    return None
  return {'lemma':lemma,'pronunciation':pronunciation,'gloss':gloss,
          'source_number':number,'status':'unreviewed'}


def wrapped_gloss_first_candidate(first, second):
  parts = pipe_parts(first+' '+second)
  if len(parts)!=5:
    return None
  number, gloss, lemma, pronunciation, note = parts
  if not (HAN.search(gloss) and HAN.search(note) and second.rstrip().endswith('|')):
    return None
  return pipe_candidate(' | '.join((number,lemma,pronunciation,gloss)),'numbered_with_notes_pipe')


def line_status(raw):
  parts = pipe_parts(raw)
  header_parts = [''.join(part.split()) for part in parts]
  if raw.strip() in HEADERS or raw.strip()=='词汇表' or (len(parts)>1
      and any(part in PIPE_HEADWORDS for part in header_parts) and any('音标' in part for part in header_parts)):
    return 'header'
  if '|' in raw and all(re.fullmatch(r'[-\s:]*',part) for part in parts): return 'separator'
  return 'unresolved'


def validate_layout_profiles(profiles, items, sources):
  result = {}
  for p in profiles:
    if (set(p) != {'path','git_blob_sha1','sha256','layout','joins'} or p['path'] in result
        or p['path'] not in items or p['path'] not in sources):
      raise ValueError('unknown_or_duplicate_pdf_layout_profile')
    item,source = items[p['path']],sources[p['path']]
    if (p['git_blob_sha1'] != item['sha'] or p['sha256'] != source['sha256']
        or p['layout'] not in LAYOUTS or not isinstance(p['joins'],dict)):
      raise ValueError('pdf_layout_profile_mismatch')
    allowed = {'line','line_sha256','next_sha256'}
    if p['layout']=='offset_baseline': allowed.add('split_at')
    if p['joins'] and p['layout'] not in NUMBERED_PIPE_LAYOUTS | {'offset_baseline'}:
      raise ValueError('invalid_pdf_layout_join')
    for number, join in p['joins'].items():
      if (not re.fullmatch('[1-9][0-9]*',number) or not isinstance(join,dict)
          or set(join) != allowed
          or any(type(join[k]) is not int or join[k] < 1 for k in allowed&{'line','split_at'})
          or any(not isinstance(join[k],str) or not DIGEST.fullmatch(join[k])
                 for k in ('line_sha256','next_sha256'))):
        raise ValueError('invalid_pdf_layout_join')
    result[p['path']] = p
  return result


def layout_rows(page, number, profile):
  layout = profile['layout']
  offset = layout in ('offset_baseline','numbered_offset_pipe')
  extracted = page.extract_text_lines(x_tolerance=1,y_tolerance=5 if offset else 3,return_chars=False)
  rows = []
  for index,line in enumerate(extracted,1):
    raw = line['text']
    entry = pipe_candidate(raw,layout) if layout.endswith('_pipe') else inline_candidate(raw)
    status = 'candidate' if entry else line_status(raw)
    rows.append({'line':index,'raw_text':raw,'bbox':[line[k] for k in ('x0','top','x1','bottom')],
                 'status':status,'candidates':[entry] if entry else []})
  join = profile['joins'].get(str(number))
  if join:
    index = join['line']-1
    if index+1 >= len(rows): raise ValueError('pdf_layout_join_location_missing')
    first, second = rows[index:index+2]
    first_text, second_text = first['raw_text'], second['raw_text']
    if (hashlib.sha256(first_text.encode()).hexdigest() != join['line_sha256']
        or hashlib.sha256(second_text.encode()).hexdigest() != join['next_sha256']
        or not first['status']==second['status']=='unresolved'):
      raise ValueError('pdf_layout_join_preimage_mismatch')
    if layout=='offset_baseline':
      split = join['split_at']
      entries = [inline_candidate(first_text[:split]),inline_candidate(first_text[split:]+' '+second_text)]
    elif layout=='numbered_with_notes_pipe':
      entries = [wrapped_gloss_first_candidate(first_text,second_text)]
    else:
      entries = [pipe_candidate(first_text+' '+second_text,layout)]
    if not all(entries): raise ValueError('pdf_layout_join_invalid_candidate')
    first.update(status='joined_candidates',candidates=entries,through_line=second['line'])
    second.update(status='continuation',continued_from=first['line'])
  return rows
