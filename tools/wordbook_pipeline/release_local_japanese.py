"""Verify the held Japanese editorial transition against both actual packages."""

import json
import sqlite3
from contextlib import closing

from release_artifacts import digest, regular
from release_local_editorial import verify_editorial_package
from release_sources import index, load


BOOK = '中日_12000.json'
STEM = 'p3/local_japanese_aiko'
ORIGINAL_MANIFEST = 'cb50e9aec4bf9ef7f27171eca5a244b1c97289cc6d01ea3110e867978e4da9be'


def _check_held(report):
  if report['semantic_review'] != 'pending' or report['release_allowed'] is not False:
    raise ValueError('unexpected_japanese_editorial_status')


def _check_ledgers(docs, before, after, proof, governance):
  for path in (before, after):
    regular(path)
  before_sha, after_sha = digest(before), digest(after)
  if (before_sha != proof['previous_ledger_sha256'] or before_sha != governance['previous_ledger_sha256']
      or after_sha not in (governance['first_ledger_sha256'], governance['second_ledger_sha256'])):
    raise ValueError('unexpected_japanese_editorial_ledger')
  locked = index(load(docs/'p3/local32_structure.json')['books'], 'book')
  previous, current = (load(path) for path in (before, after))
  prior_books, current_books = (index(ledger['books'], 'book') for ledger in (previous, current))
  for ledger, books in ((previous, prior_books), (current, current_books)):
    if (ledger['expected'] != 32 or ledger['processed'] != 32 or len(books) != 32 or books.keys() != locked.keys()
        or sum(row['entries'] for row in books.values()) != 387000):
      raise ValueError('unexpected_japanese_editorial_book_scope')
    for name, row in books.items():
      _check_held(row)
      if (row['sha256'] != locked[name]['sha256'] or row['original_status'] != locked[name]['original_status']
          or row['entries'] != (15000 if name == 'en_zh_15000_wordbook.json' else 12000)
          or row['source_unchanged'] is not True
          or row['complete_structure'] is not True):
        raise ValueError('unexpected_japanese_editorial_book_scope')
  if {name for name in prior_books if prior_books[name] != current_books[name]} != {BOOK}:
    raise ValueError('unexpected_japanese_editorial_ledger_delta')
  new = current_books[BOOK].copy()
  candidate = new.pop('reviewed_source')
  new['output'] = prior_books[BOOK]['output']
  if (new != prior_books[BOOK] or new['sha256'] != proof['original_source_sha256']
      or candidate['format'] != 'wordbook.p3.local-editorial.v1'
      or candidate['action'] != 'reviewed_japanese_tie_gloss'
      or candidate['reviewed_rows'] != 1 or candidate['original_sha256'] != new['sha256']
      or candidate['sha256'] != proof['candidate_sha256'] or candidate['row_review_sha256'] != proof['row_evidence_sha256']):
    raise ValueError('unexpected_japanese_editorial_ledger_delta')
  return before_sha, after_sha


def _check_witness(proof, details, witness):
  (edit,) = details['rows']
  previous, changed = witness['original'], witness['after']
  (gloss,) = previous['glosses']
  if (details['book_id'] != proof['book_id'] or details['source_sha256'] != proof['original_source_sha256']
      or details['previous_ledger_sha256'] != proof['previous_ledger_sha256']
      or witness['entry_id'] not in proof['changed_entry_ids'] or witness['decision'] != 'revise'
      or witness['release_allowed'] is not False or witness['source_location'] != edit['location']
      or any(witness[key] != edit[key] for key in ('entry_id', 'item_id', 'lemma', 'ordinal', 'source_entry_id'))
      or previous['entry_id'] != witness['source_entry_id'] or previous['lemma']['text'] != witness['lemma']
      or edit['before_gloss'] != gloss['text'] or edit['before_gloss'] == edit['after_gloss']
      or changed != dict(previous, glosses=[dict(gloss, text=edit['after_gloss'])])):
    raise ValueError('unexpected_japanese_editorial_witness')
  return edit


def _verify_package_delta(packages, manifests, edit):
  from package import _decode_row

  def open_package(path):
    uri = (path/'content.sqlite').resolve().as_uri() + '?mode=ro&immutable=1'
    return closing(sqlite3.connect(uri, uri=True))

  with open_package(packages[0]) as before, open_package(packages[1]) as after:
    dbs = before, after
    packed = [manifest.get('sqlite_row_codec') == 'zlib-v1' for manifest in manifests]
    source_hashes = [manifest['source']['sha256'] for manifest in manifests]
    queries = [db.execute('SELECT entry_id,revision,lemma,language,detail FROM entries ORDER BY entry_id') for db in dbs]
    changed = []
    for old, new in zip(*queries, strict=True):
      if old[:1]+old[2:4] != new[:1]+new[2:4]:
        raise ValueError('unexpected_japanese_editorial_entry_identity')
      old_detail, new_detail = (json.loads(_decode_row(row[4], codec)) for row, codec in zip((old, new), packed))
      if old[1] == new[1] and old_detail == new_detail:
        continue
      if (old[0] != edit['entry_id'] or old[1] == new[1] or old[2:4] != (edit['lemma'], 'ja')):
        raise ValueError('unexpected_japanese_editorial_entry_delta')
      (sense,) = old_detail['senses']
      (gloss,) = sense['glosses']
      if gloss['language'] != 'zh-Hans' or gloss['text'] != edit['before_gloss']:
        raise ValueError('unexpected_japanese_editorial_original_gloss')
      gloss['text'] = edit['after_gloss']
      if old_detail != new_detail:
        raise ValueError('unexpected_japanese_editorial_entry_delta')
      changed.append(old[0])
    if changed != [edit['entry_id']]:
      raise ValueError('unexpected_japanese_editorial_entry_delta')
    queries = [db.execute('SELECT item_id,book_id,entry_id,ordinal,source_ref FROM book_items ORDER BY ordinal') for db in dbs]
    matched = 0
    for old, new in zip(*queries, strict=True):
      sources = [json.loads(_decode_row(row[4], codec)) for row, codec in zip((old, new), packed)]
      if old[:4] != new[:4] or [source.pop('sha256', None) for source in sources] != source_hashes or sources[0] != sources[1]:
        raise ValueError('unexpected_japanese_editorial_item_delta')
      if old[2] == edit['entry_id']:
        if (old[0], old[3], sources[0]['location']) != (edit['item_id'], edit['ordinal'], edit['location']):
          raise ValueError('unexpected_japanese_editorial_item_delta')
        matched += 1
    if matched != 1:
      raise ValueError('unexpected_japanese_editorial_item_delta')


def verify_japanese_aiko(docs, previous_ledger, ledger, previous_package, package):
  proof_path, details_path, rows_path, governance_path = (
      docs/f'{STEM}_{suffix}.json' for suffix in ('reviewed', 'editorial', 'rows', 'governance_proof'))
  proof, details, rows, governance = (load(path) for path in (proof_path, details_path, rows_path, governance_path))
  for report in (proof, details, governance):
    _check_held(report)
  if (proof['format'] != 'wordbook.p3.local-japanese-aiko-proof.v1'
      or details['format'] != 'wordbook.p3.local-japanese-aiko-editorial.v1'
      or governance['format'] != 'wordbook.p3.local-japanese-aiko-governance-verification.v1'
      or proof['editorial_sha256'] != digest(details_path) or proof['row_evidence_sha256'] != digest(rows_path)
      or (proof['entries_checked'], proof['items_checked'], proof['revised_entries'], proof['other_entries_unchanged'])
         != (12000, 12000, 1, 11999) or proof['registry_unchanged'] is not True or proof['two_runs_byte_identical'] is not True
      or (governance['books_checked'], governance['entries'], governance['items'], governance['other_books_unchanged'])
         != (32, 387000, 387000, 31) or len(rows) != 1 or len(proof['changed_entry_ids']) != 1):
    raise ValueError('unexpected_japanese_editorial_proof')
  edit = _check_witness(proof, details, rows[0])
  before_sha, after_sha = _check_ledgers(docs, previous_ledger, ledger, proof, governance)
  packages = previous_package, package
  manifests = [verify_editorial_package(path, name=BOOK, book_id=proof['book_id'], count=12000,
                                        source_sha=source_sha, manifest_sha=manifest_sha)
               for path, source_sha, manifest_sha in (
                   (previous_package, proof['original_source_sha256'], ORIGINAL_MANIFEST),
                   (package, proof['candidate_sha256'], proof['package_manifest_sha256']))]
  _verify_package_delta(packages, manifests, edit)
  return dict(path=f'{STEM}_reviewed.json', sha256=digest(proof_path), book=BOOK,
              scope='offline_semantic_candidate', previous_ledger_sha256=before_sha, ledger_sha256=after_sha,
              previous_package_manifest_sha256=ORIGINAL_MANIFEST, package_manifest_sha256=proof['package_manifest_sha256'],
              books_checked=32, other_books_unchanged=31, entries_checked=12000, items_checked=12000,
              revised_rows=1, semantic_review='pending', release_allowed=False)
