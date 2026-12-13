"""Apply explicit editorial decisions to locked spreadsheet homographs."""
import json

from model import dumps, normalize, sha


def lexical_data(raw):
  return {key:value for key,value in raw.items() if key != 'meaning'}


def reviewed_group(word, group, originals, language, gloss_language):
  rows = group['rows']
  if set(originals) != set(rows) or any(
      not isinstance(raw,dict) or sha(raw) != rows[loc]['before_sha256']
      for loc,raw in originals.items()):
    raise ValueError('gloss_review_original_mismatch')
  first, second = originals.values()
  if (set(first) not in ({'word','meaning'}, {'word','meaning','ipa_uk','ipa_us'})
      or lexical_data(first) != lexical_data(second)
      or not all(isinstance(raw.get('meaning'),str) and raw['meaning'].strip() for raw in originals.values())
      or first['meaning'].strip() == second['meaning'].strip()):
    raise ValueError('gloss_review_invalid_source_pair')
  action = group['action']
  donor = group.get('donor')
  if donor:
    complete = originals[donor]['meaning'].strip()
    prefix = next(raw['meaning'].strip() for loc,raw in originals.items() if loc != donor)
    if len(complete) <= len(prefix) or not complete.startswith(prefix):
      raise ValueError('gloss_review_donor_is_not_completion')
  effects = {}
  for loc,raw in originals.items():
    decision = rows[loc]
    marker = {'word':word,'action':action}
    effective = dict(originals[donor] if donor else raw)
    identity = ['lemma',language,word]
    if action == 'separate':
      label = decision['label']
      identity = ['editorial',language,word,label]
      marker['label'] = label
      if 'meaning' in decision:
        if decision['meaning'] == raw['meaning']:
          raise ValueError('gloss_review_unchanged_meaning')
        effective['meaning'] = decision['meaning']
        marker['reference'] = decision['reference']
      if 'ipa_fix' in decision:
        old_ipa = raw.get('ipa_uk')
        if not isinstance(old_ipa,str) or not old_ipa.strip() or old_ipa != raw.get('ipa_us'):
          raise ValueError('gloss_review_expected_matching_ipa')
        effective.update(ipa_uk=decision['ipa_fix'],ipa_us=decision['ipa_fix'])
    elif donor:
      marker['donor_location'] = donor
    elif action == 'hold':
      marker['reason'] = group['reason']
    content, _ = normalize(effective,language,gloss_language)
    if content['lemma'] != word or content['language'] != language:
      raise ValueError('gloss_review_lemma_mismatch')
    effects[loc] = (dumps(identity), content, marker)
  return effects


def resolve_gloss_reviews(db, conflicts, profile, language, gloss_language):
  marked, resolved, updates = {}, set(), []
  for word,group in profile['groups'].items():
    key = dumps(['lemma',language,word])
    if key not in conflicts: raise ValueError('gloss_review_expected_conflict')
    rows = list(db.execute('select n,loc,raw,review from rows where identity=? and reason is null order by n',(key,)))
    if any(review is not None for _,_,_,review in rows):
      raise ValueError('gloss_review_overlapping_cell_review')
    originals = {loc:json.loads(raw) for _,loc,raw,_ in rows}
    effects = reviewed_group(word,group,originals,language,gloss_language)
    marked.update((loc,marker) for loc,(_,_,marker) in effects.items())
    if group['action'] == 'hold': continue
    resolved.add(key)
    for n,loc,_,_ in rows:
      new_key,content,_ = effects[loc]
      updates.append((new_key,dumps(content),n))
  with db:
    db.executemany('update rows set identity=?,content=? where n=?',updates)
  return resolved,marked


def validate_gloss_reviews(reports, profile, language, gloss_language, identities, entries):
  expected = {}
  locations = set()
  for word,group in profile['groups'].items():
    rows = sorted((reports[loc] for loc in group['rows'] if loc in reports),
                  key=lambda report:report.get('ordinal',0))
    originals = {row['location']:row.get('raw') for row in rows}
    effects = reviewed_group(word,group,originals,language,gloss_language)
    locations.update(originals)
    for index,row in enumerate(rows):
      key,content,marker = effects[row['location']]
      if row['gloss_review'] != marker: raise ValueError('gloss_review_report_mismatch')
      if group['action'] == 'hold':
        if row['status'] != 'quarantined' or row['reason'] != 'gloss_semantic_review':
          raise ValueError('gloss_review_disposition_mismatch')
        continue
      status = 'merged' if index and group['action']=='complete_prefix' else 'accepted'
      if row['status'] != status or row.get('entry_id') is None or row['entry_id'] != identities.get(key):
        raise ValueError('gloss_review_disposition_mismatch')
      fingerprint = sha(content)
      if expected.setdefault(row['entry_id'],fingerprint) != fingerprint:
        raise ValueError('gloss_review_identity_mismatch')
  if locations != reports.keys(): raise ValueError('unexpected_gloss_review')
  for entry in entries:
    if entry['entry_id'] in expected and entry['revision'] != expected.pop(entry['entry_id']):
      raise ValueError('gloss_review_content_mismatch')
  if expected: raise ValueError('gloss_review_entry_missing')
