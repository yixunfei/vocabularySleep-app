"""Admit a verified local editorial candidate to P7 evidence only."""

import hashlib
import json
import sqlite3
from contextlib import closing

from release_artifacts import digest, regular, unique_name
from release_sources import LOCAL_REVIEW, index, load


BOOK = 'en_zh_15000_wordbook.json'


def _batch(docs, name, row_suffix, expected_format):
  path = f'p3/local_english_{name}_reviewed.json'
  proof = load(docs/path)
  editorial = docs/f'p3/local_english_{name}_editorial.json'
  witnesses = docs/f'p3/local_english_{name}_{row_suffix}.json'
  details = load(editorial)
  if (proof['format'] != expected_format or proof['release_allowed'] is not False
      or proof['semantic_review'] != 'pending'
      or details['release_allowed'] is not False or details['semantic_review'] != 'pending'
      or digest(editorial) != proof['editorial_sha256']
      or digest(witnesses) != proof['row_evidence_sha256']
      or (proof['books_checked'], proof['other_books_unchanged'], proof['entries_total'],
          proof['items_total'], proof['entries_checked'], proof['items_checked'])
          != (32, 31, 387000, 387000, 15000, 15000)
      or proof['prior_registry_preserved'] is not True):
    raise ValueError('local_editorial_report_mismatch')
  return path, proof, details, load(witnesses)


def _verify_ledger(docs, path, original, ashamed, wiki):
  regular(path)
  raw = path.read_bytes()
  sha = hashlib.sha256(raw).hexdigest()
  if sha not in (wiki['governance_first_sha256'], wiki['governance_second_sha256']):
    raise ValueError('unrecognized_local_editorial_ledger')
  ledger = json.loads(raw)
  books = index(ledger['books'], 'book')
  historical = index(load(docs/'p3/local32_structure.json')['books'], 'book')
  if (books.keys() != historical.keys() or ledger['expected'] != 32 or ledger['processed'] != 32
      or sum(row['entries'] for row in books.values()) != 387000):
    raise ValueError('local_editorial_book_scope_mismatch')
  for name, row in books.items():
    if (row['sha256'] != historical[name]['sha256']
        or row['original_status'] != historical[name]['original_status']
        or row['source_unchanged'] is not True or row['complete_structure'] is not True
        or row['release_allowed'] is not False or row['semantic_review'] != 'pending'):
      raise ValueError('local_editorial_book_identity_mismatch')
  latest = books[BOOK]['reviewed_source']
  previous = latest['previous_reviewed_source']
  start = previous['previous_reviewed_source']
  for candidate, before, after, witness, changes in (
      (previous, original['reviewed_sha256'], ashamed['revised_candidate_sha256'],
       ashamed['row_evidence_sha256'], 1),
      (latest, ashamed['revised_candidate_sha256'], wiki['candidate_sha256'],
       wiki['row_evidence_sha256'], 2)):
    if (candidate['format'] != 'wordbook.p3.local-editorial.v1'
        or candidate['action'] != 'reviewed_gloss_and_pos'
        or candidate['original_sha256'] != original['original_sha256']
        or (candidate['previous_reviewed_sha256'], candidate['sha256'],
            candidate['row_review_sha256'], candidate['reviewed_rows']) != (before, after, witness, changes)):
      raise ValueError('local_editorial_candidate_chain_mismatch')
  if (start['action'], start['original_sha256'], start['sha256'], start['row_review_sha256']) != (
      original['action'], original['original_sha256'], original['reviewed_sha256'], original['row_review_sha256']):
    raise ValueError('local_editorial_candidate_chain_mismatch')
  return sha


def _verify_package_rows(package, manifest, rows):
  from package import _decode_row

  uri = (package/'content.sqlite').resolve().as_uri() + '?mode=ro&immutable=1'
  packed = manifest.get('sqlite_row_codec') == 'zlib-v1'
  with closing(sqlite3.connect(uri, uri=True)) as db:
    for witness, pos in rows:
      found = db.execute('''
        SELECT e.lemma,e.detail,i.ordinal,i.source_ref
        FROM book_items i JOIN entries e USING(entry_id)
        WHERE i.item_id=? AND i.entry_id=? AND i.book_id=?
      ''', (witness['item_id'], witness['entry_id'], manifest['book']['book_id'])).fetchall()
      if len(found) != 1:
        raise ValueError('local_editorial_package_row_mismatch')
      lemma, detail, ordinal, source_ref = found[0]
      source = json.loads(_decode_row(source_ref, packed))
      if (lemma != witness['word'] or source['location'] != witness['location']
          or ordinal != int(witness['location'].removeprefix('/entries/')) + 1):
        raise ValueError('local_editorial_package_row_mismatch')
      senses = json.loads(_decode_row(detail, packed))['senses']
      glosses = [gloss['text'] for sense in senses for gloss in sense['glosses'] if gloss['language'] == 'zh']
      if witness['decision'] == 'revise':
        if glosses != witness['revised']['meanings_zh'] or any(sense.get('pos') != pos for sense in senses):
          raise ValueError('local_editorial_package_gloss_mismatch')
      elif not set(witness['previous']['meanings_zh']).issubset(glosses):
        raise ValueError('local_editorial_deferred_gloss_mismatch')


def verify_editorial_package(package, *, name, book_id, count, source_sha, manifest_sha):
  regular(package, directory=True)
  manifest_path = package/'manifest.json'
  regular(manifest_path)
  if digest(manifest_path) != manifest_sha:
    raise ValueError('unrecognized_local_editorial_package')
  manifest = load(manifest_path)
  if (manifest['book']['book_id'] != book_id or manifest['source']['sha256'] != source_sha
      or manifest['source']['name'] != name or manifest['source']['license_status'] != 'unresolved'):
    raise ValueError('local_editorial_package_identity_mismatch')
  seen = set()
  for file in manifest['files']:
    payload = file['path']
    unique_name(payload, seen)
    if '/' in payload:
      raise ValueError('unsafe_local_editorial_payload_path')
    regular(package/payload)
  from package import verify
  if verify(package) != dict(verified=True, entries=count, items=count, release_allowed=False):
    raise ValueError('local_editorial_package_verification_failed')
  return manifest


def verify_local_editorial(docs, ledger, package):
  baseline = load(docs/LOCAL_REVIEW)
  original = index(baseline['reviewed_books'], 'book')[BOOK]
  first_path, first, first_ed, first_row = _batch(
      docs, 'ashamed', 'row', 'wordbook.p3.local-editorial-proof.v1')
  last_path, last, last_ed, last_rows = _batch(
      docs, 'wiki', 'rows', 'wordbook.p3.local-wiki-proof.v1')
  if (first['previous_ledger_sha256'] != baseline['reviewed_ledger_sha256']
      or first['previous_candidate_sha256'] != original['reviewed_sha256']
      or last['previous_ledger_sha256'] != first['governance_first_sha256']
      or last['previous_candidate_sha256'] != first['revised_candidate_sha256']
      or original['original_sha256'] != first['original_source_sha256']
      or original['original_sha256'] != last['original_source_sha256']
      or first['source_stage_package_reproducible'] is not True
      or last['two_runs_byte_identical'] is not True):
    raise ValueError('local_editorial_proof_chain_mismatch')
  if ((first_row['entry_id'], first_row['item_id'], first_row['location'], first_row['source_sha256']) !=
      (first['changed_entry_id'], first['item_id'], first['location'], first['revised_candidate_sha256'])
      or first_ed['meaning'] != first_row['source_revised']['meaning']):
    raise ValueError('local_editorial_row_witness_mismatch')
  decisions = index(last_ed['rows'], 'entry_id')
  changes = {row['entry_id'] for row in last_rows if row['decision'] == 'revise'}
  if (len(last_rows) != 5 or len(decisions) != 5 or changes != set(last['changed_ids'])
      or len(changes) != 2 or last['deferred'] != 3
      or decisions.keys() != index(last_rows, 'entry_id').keys()):
    raise ValueError('local_editorial_row_witness_mismatch')
  rows = [(dict(first_row, word=first_ed['word'], decision='revise',
                revised=first_row['source_revised']), first_ed['part_of_speech'])]
  for row in last_rows:
    decision = decisions[row['entry_id']]
    if (any(row[key] != decision[key] for key in ('item_id', 'location', 'word', 'decision'))
        or row['decision'] not in ('revise', 'defer')
        or row['previous'] != decision['source_previous']
        or (row['revised'] == row['previous']) != (row['decision'] == 'defer')
        or (row['decision'] == 'revise' and row['revised']['meanings_zh'] != decision['glosses'])):
      raise ValueError('local_editorial_row_witness_mismatch')
    rows.append((row, decision.get('part_of_speech')))
  ledger_sha = _verify_ledger(docs, ledger, original, first, last)

  manifest = verify_editorial_package(package, name=BOOK, book_id=original['book_id'], count=15000,
                                     source_sha=last['candidate_sha256'], manifest_sha=last['manifest_sha256'])
  _verify_package_rows(package, manifest, rows)
  return dict(path=last_path, sha256=digest(docs/last_path), scope='offline_semantic_candidate',
              prior_report=dict(path=first_path, sha256=digest(docs/first_path)),
              book=BOOK, ledger_sha256=ledger_sha, entries=15000, items=15000,
              revised_rows=3, deferred_rows=3, source_sha256=last['candidate_sha256'],
              package_manifest_sha256=last['manifest_sha256'],
              semantic_review='pending', release_allowed=False)
