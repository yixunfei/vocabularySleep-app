"""Strict envelope and reference validation, shared by staging and packages."""
import re
import uuid
import package_media

VERSION = 'pipeline.v2.0'
STATUSES = {'accepted', 'merged', 'quarantined', 'rejected', 'excluded'}
PLACEHOLDER_GLOSSES = ('无', '找不到解释')

def obj(value, required, optional=()):
  if not isinstance(value, dict) or not set(required) <= value.keys() or value.keys() - set(required) - set(optional):
    raise ValueError('invalid_object_fields')

def text(value):
  if not isinstance(value, str) or not value.strip(): raise ValueError('invalid_text')

def identity(value):
  text(value)
  try: uuid.UUID(value)
  except (ValueError, AttributeError): raise ValueError('invalid_uuid') from None

def integer(value, minimum=0):
  if type(value) is not int or value < minimum: raise ValueError('invalid_integer')

def digest_value(value):
  if not isinstance(value, str) or not re.fullmatch('[a-f0-9]{64}', value): raise ValueError('invalid_sha256')

def workbook_location(location):
  if not isinstance(location, str) or not re.fullmatch(r'.{1,31}![1-9][0-9]{0,6}', location):
    raise ValueError('invalid_workbook_location')

def ipa_value(ipa):
  if not isinstance(ipa,str) or not re.fullmatch(r'\[[^\r\n\[\]]{1,60}\]',ipa):
    raise ValueError('invalid_table_ipa')

def corrected_gloss(decision):
  meaning = decision.get('meaning')
  text(meaning)
  if meaning != meaning.strip() or any(c in meaning for c in '\r\n') or meaning.startswith('='):
    raise ValueError('invalid_corrected_meaning')
  reference = decision.get('reference')
  if not isinstance(reference, str) or not re.fullmatch(r'https://[^\s/]+/\S+', reference):
    raise ValueError('invalid_correction_reference')

def corrected_text(decision):
  obj(decision, ('before_sha256', 'word', 'meaning', 'reference'))
  digest_value(decision['before_sha256'])
  text(decision['word'])
  corrected_gloss(decision)
  return True

def text_profile(value, source_hash):
  obj(value, ('sha256', 'encoding', 'pos_lines', 'blank_lines', 'quarantine_lines'), ('corrected_lines',))
  digest_value(value['sha256'])
  if value['sha256'] != source_hash: raise ValueError('text_profile_source_mismatch')
  if value['encoding'] not in ('utf-8-sig', 'gb18030'): raise ValueError('invalid_text_profile_encoding')
  positions = set()
  for key, check in (
      ('pos_lines', lambda tag: isinstance(tag, str) and re.fullmatch('[a-z]{1,12}', tag)),
      ('quarantine_lines', lambda reason: reason in ('suspected_source_corruption', 'source_pos_mismatch')),
      ('corrected_lines', corrected_text)):
    decisions = value.get(key, {})
    if not isinstance(decisions, dict): raise ValueError('invalid_text_profile_lines')
    for n, detail in decisions.items():
      if not isinstance(n, str) or not re.fullmatch('[1-9][0-9]{0,8}', n) or not check(detail):
        raise ValueError('invalid_text_profile_lines')
      if int(n) in positions: raise ValueError('overlapping_text_profile_lines')
      positions.add(int(n))
  blanks = value['blank_lines']
  if not isinstance(blanks, list): raise ValueError('invalid_text_profile_lines')
  for n in blanks:
    integer(n, 1)
    if n in positions: raise ValueError('overlapping_text_profile_lines')
    positions.add(n)

def table_profile(value, source_hash, suffix):
  obj(value, ('sha256', 'rows'))
  digest_value(value['sha256'])
  if value['sha256'] != source_hash: raise ValueError('table_profile_source_mismatch')
  if not isinstance(value['rows'], dict) or not value['rows']:
    raise ValueError('invalid_table_profile_rows')
  for location, decision in value['rows'].items():
    workbook_location(location)
    if not isinstance(decision, dict): raise ValueError('invalid_table_review_action')
    action = decision.get('action')
    required = ('column', 'before_sha256', 'action')
    optional=()
    if action == 'restore_literal_gloss' and suffix == '.xlsx':
      required += ('language',)
      if decision.get('language') not in ('en','zh'): raise ValueError('invalid_table_gloss_language')
    elif action in ('correct_formula_gloss', 'correct_placeholder_gloss', 'supplement_empty_gloss') and suffix == '.xlsx':
      required += ('meaning', 'reference')
      corrected_gloss(decision)
      if action != 'correct_formula_gloss' and decision['meaning'] in PLACEHOLDER_GLOSSES:
        raise ValueError('invalid_corrected_meaning')
    elif action in ('restore_inline_lemma', 'restore_boolean_lemma'):
      if suffix != ('.xlsx' if action == 'restore_inline_lemma' else '.xls'):
        raise ValueError('invalid_table_review_action')
      required += ('lemma',)
      text(decision.get('lemma'))
      if action == 'restore_inline_lemma' and 'ipa_fix' in decision:
        optional=('ipa_fix',)
        ipa_value(decision['ipa_fix'])
    elif action != 'hold_formula' or suffix != '.xlsx':
      raise ValueError('invalid_table_review_action')
    obj(decision, required, optional)
    integer(decision['column'], 1)
    if decision['column'] > 16384: raise ValueError('invalid_table_profile_column')
    digest_value(decision['before_sha256'])

def pronunciation_profile(value, source_hash, suffix):
  obj(value, ('sha256', 'groups', 'rows', 'group_sha256'))
  if suffix != '.xlsx': raise ValueError('pronunciation_profile_requires_xlsx')
  digest_value(value['sha256'])
  digest_value(value['group_sha256'])
  if value['sha256'] != source_hash: raise ValueError('pronunciation_profile_source_mismatch')
  integer(value['groups'], 1)
  integer(value['rows'], 2*value['groups'])

def gloss_profile(value, source_hash, suffix):
  obj(value, ('sha256','groups'))
  if suffix not in ('.xls','.xlsx'): raise ValueError('gloss_profile_requires_spreadsheet')
  digest_value(value['sha256'])
  if value['sha256'] != source_hash: raise ValueError('gloss_profile_source_mismatch')
  groups=value['groups']
  if not isinstance(groups,dict) or not groups: raise ValueError('invalid_gloss_review_groups')
  seen=set()
  for word,group in groups.items():
    text(word)
    if not isinstance(group,dict): raise ValueError('invalid_gloss_review_group')
    action=group.get('action')
    options={'separate':(), 'complete_prefix':('donor',), 'hold':('reason',)}
    if not isinstance(action,str) or action not in options: raise ValueError('invalid_gloss_review_action')
    obj(group, ('action','rows')+options[action])
    rows=group['rows']
    if not isinstance(rows,dict) or len(rows)!=2: raise ValueError('invalid_gloss_review_rows')
    if action=='complete_prefix' and group['donor'] not in rows: raise ValueError('invalid_gloss_review_donor')
    if action=='hold' and group['reason'] not in ('translation_context','definition_scope','part_of_speech'):
      raise ValueError('invalid_gloss_review_hold_reason')
    labels=set()
    for loc,decision in rows.items():
      workbook_location(loc)
      if loc in seen: raise ValueError('gloss_review_location_reused')
      seen.add(loc)
      if action=='separate':
        obj(decision, ('before_sha256','label'), ('ipa_fix','meaning','reference'))
        label=decision['label']
        if not isinstance(label,str) or not re.fullmatch(r'[a-z][a-z0-9-]{0,47}',label) or label in labels:
          raise ValueError('invalid_gloss_review_label')
        labels.add(label)
        if 'ipa_fix' in decision: ipa_value(decision['ipa_fix'])
        if 'meaning' in decision or 'reference' in decision: corrected_gloss(decision)
      else:
        obj(decision, ('before_sha256',))
      digest_value(decision['before_sha256'])

def source_ref(value, source=None):
  obj(value, ('source_id', 'sha256', 'location'))
  text(value['source_id']); text(value['location']); digest_value(value['sha256'])
  if source and any(value[k] != source[k] for k in ('source_id', 'sha256')):
    raise ValueError('source_reference_mismatch')

def item(value, manifest):
  obj(value, ('item_id', 'book_id', 'entry_id', 'ordinal', 'source_ref'))
  for key in ('item_id', 'book_id', 'entry_id'): identity(value[key])
  integer(value['ordinal'], 1); source_ref(value['source_ref'], manifest['source'])
  if value['book_id'] != manifest['book']['book_id']: raise ValueError('book_reference_mismatch')

def manifest(value, package=False):
  common = ('schema', 'tool_version', 'source', 'book', 'entries', 'items', 'release_allowed', 'files')
  obj(value, common + (('chunk_target',) if package else ('counts', 'complete', 'adapter_config')),
      ('sqlite_row_codec',) if package else ())
  media = package and value['schema'] == package_media.SCHEMA
  if value['schema'] != VERSION and not media: raise ValueError('unsupported_schema')
  if value['release_allowed'] is not False: raise ValueError('release_not_authorized')
  text(value['tool_version'])
  for key in ('entries', 'items'): integer(value[key])
  s = value['source']; obj(s, ('source_id', 'sha256', 'name', 'license_status', 'metadata'))
  for key in ('source_id', 'name', 'license_status'): text(s[key])
  digest_value(s['sha256'])
  if not isinstance(s['metadata'], dict): raise ValueError('invalid_metadata')
  b = value['book']; obj(b, ('book_id', 'revision', 'source_language', 'gloss_language'))
  identity(b['book_id']); digest_value(b['revision'])
  for key in ('source_language', 'gloss_language'):
    if not isinstance(b[key], str) or not re.fullmatch(r'[A-Za-z]{2,8}(?:-[A-Za-z0-9]{1,8})*', b[key]):
      raise ValueError('invalid_language')
  if package:
    integer(value['chunk_target'], 1)
    if 'sqlite_row_codec' in value and value['sqlite_row_codec'] != 'zlib-v1':
      raise ValueError('unsupported_sqlite_row_codec')
  else:
    if type(value['complete']) is not bool: raise ValueError('invalid_complete')
    if not isinstance(value['counts'], dict) or value['counts'].keys() - STATUSES: raise ValueError('invalid_counts')
    for n in value['counts'].values(): integer(n)
    if value['complete'] != (value['entries'] > 0 and not any(value['counts'].get(k, 0) for k in ('quarantined', 'rejected'))):
      raise ValueError('complete_count_mismatch')
    adapter = value['adapter_config']
    obj(adapter, ('language', 'gloss_language', 'columns'),
        ('text_profile','table_profile','pronunciation_profile','gloss_profile'))
    suffix='.'+s['name'].lower().rsplit('.',1)[-1]
    if 'text_profile' in adapter:
      if not s['name'].lower().endswith('.txt') or adapter['columns'] is not None:
        raise ValueError('text_profile_requires_txt')
      text_profile(adapter['text_profile'], s['sha256'])
    if 'table_profile' in adapter:
      table_profile(adapter['table_profile'], s['sha256'], suffix)
    if 'pronunciation_profile' in adapter:
      pronunciation_profile(adapter['pronunciation_profile'], s['sha256'], suffix)
    if 'gloss_profile' in adapter:
      gloss_profile(adapter['gloss_profile'], s['sha256'], suffix)
  if not isinstance(value['files'], list) or len(value['files']) > 10000: raise ValueError('invalid_files')
  names = set()
  has_media = False
  for f in value['files']:
    required = ('path', 'sha256', 'bytes')
    if package:
      required += ('kind',)
      if not isinstance(f, dict) or f.get('kind') not in (
          ('entries', 'items', 'sqlite', 'media') if media else ('entries', 'items', 'sqlite')):
        raise ValueError('invalid_file_kind')
      if f['kind'] in ('entries', 'items'): required += ('records', 'uncompressed_bytes')
    obj(f, required); text(f['path']); digest_value(f['sha256']); integer(f['bytes'])
    name = f['path']
    if name in names or name in ('.', '..') or any(c in name for c in '/\\:'):
      raise ValueError('unsafe_or_duplicate_path')
    names.add(name)
    if package:
      if (name == 'content.sqlite') != (f['kind'] == 'sqlite'): raise ValueError('sqlite_file_kind')
      if f['kind'] == 'media':
        has_media = True
        if package_media.parse_name(name)[0] != f['sha256'] or not 1 <= f['bytes'] <= package_media.FILE_LIMIT:
          raise ValueError('invalid_media_member')
      if f['kind'] in ('entries', 'items'):
        integer(f['records'], 1); integer(f['uncompressed_bytes'], 1)
  if media != has_media or (media and sum(f['bytes'] for f in value['files']) > package_media.PACKAGE_LIMIT):
    raise ValueError('invalid_media_package_inventory')

def registry(value, source_id):
  obj(value, ('schema', 'source_id', 'identities'))
  if value['schema'] != VERSION or value['source_id'] != source_id: raise ValueError('registry_source_or_version')
  if not isinstance(value['identities'], dict): raise ValueError('invalid_registry')
  seen = set()
  for key, eid in value['identities'].items():
    text(key); identity(eid)
    if eid in seen: raise ValueError('registry_identity_collision')
    seen.add(eid)
