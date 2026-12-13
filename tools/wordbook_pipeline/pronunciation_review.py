"""Resolve reviewed XLSX repeats whose sole difference is missing paired IPA."""
import collections
import json

from model import normalize, sha


FIELDS = {'word', 'meaning', 'ipa_uk', 'ipa_us'}


def group_evidence(members):
  """Members are original rows in physical order, with their source locations."""
  if len(members) < 2: return None
  label = None
  pair = None
  donor = None
  missing = False
  for location, row in members:
    if not isinstance(row, dict) or row.keys() != FIELDS: return None
    label_here = row['word'], row['meaning']
    if not all(isinstance(v, str) and v.strip() for v in label_here): return None
    if label is not None and label != label_here: return None
    label = label_here
    current = row['ipa_uk'], row['ipa_us']
    if current == (None, None):
      missing = True
      continue
    if not all(isinstance(v, str) and v.strip() for v in current): return None
    if pair is not None and pair != current: return None
    pair = current
    if donor is None: donor = location
  if not missing or donor is None: return None
  return {'word': label[0], 'donor': donor,
          'rows': [[location, sha(row)] for location, row in members]}


def verify_group_fingerprint(groups, profile):
  ordered = sorted(groups, key=lambda g: g['word'])
  if (len(ordered) != profile['groups'] or sum(len(g['rows']) for g in ordered) != profile['rows']
      or sha(ordered) != profile['group_sha256']):
    raise ValueError('pronunciation_review_group_mismatch')


def resolve_reviewed_pronunciations(db, conflicts, profile):
  evidence = []
  replacements = {}
  donors = {}
  for identity in conflicts:
    if json.loads(identity)[0] != 'lemma': continue
    staged = list(db.execute(
        'select loc, raw, content, review from rows where identity=? and reason is null order by n',
        (identity,)))
    if any(row[3] is not None for row in staged): continue
    members = [(location, json.loads(raw)) for location, raw, _, _ in staged]
    group = group_evidence(members)
    if group is None: continue
    donor = group['donor']
    evidence.append(group)
    replacements[identity] = next(content for loc, _, content, _ in staged if loc == donor)
    donors.update((location, donor) for location, _ in members)
  verify_group_fingerprint(evidence, profile)
  with db:
    db.executemany('update rows set content=? where identity=? and reason is null',
                   ((content, identity) for identity, content in replacements.items()))
  return set(replacements), donors


def validate_pronunciation_reviews(reports, profile, language, gloss_language, entries):
  groups = collections.defaultdict(list)
  for report in reports:
    raw = report.get('raw')
    if (not isinstance(raw, dict) or raw.keys() != FIELDS or not isinstance(raw['word'], str)
        or report['status'] not in ('accepted', 'merged') or type(report.get('ordinal')) is not int
        or not isinstance(report.get('entry_id'), str)):
      raise ValueError('invalid_pronunciation_review')
    groups[raw['word']].append(report)
  evidence, expected = [], {}
  for group in groups.values():
    group.sort(key=lambda row: row['ordinal'])
    members = [(row['location'], row['raw']) for row in group]
    proof = group_evidence(members)
    if proof is None: raise ValueError('invalid_pronunciation_review')
    donor = proof['donor']
    if any(row['pronunciation_review'] != {'donor_location': donor} for row in group):
      raise ValueError('pronunciation_review_donor_mismatch')
    if group[0]['status'] != 'accepted' or any(row['status'] != 'merged' for row in group[1:]):
      raise ValueError('pronunciation_review_disposition_mismatch')
    identity = group[0]['entry_id']
    if identity in expected or any(row['entry_id'] != identity for row in group):
      raise ValueError('pronunciation_review_identity_mismatch')
    original = next(raw for loc, raw in members if loc == donor)
    content, _ = normalize(original, language, gloss_language)
    expected[identity] = sha(content)
    evidence.append(proof)
  verify_group_fingerprint(evidence, profile)
  for entry in entries:
    if entry['entry_id'] in expected and entry['revision'] != expected.pop(entry['entry_id']):
      raise ValueError('pronunciation_review_content_mismatch')
  if expected: raise ValueError('pronunciation_review_entry_missing')
