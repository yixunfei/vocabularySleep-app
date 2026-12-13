"""Issue offline v1 source revisions whose book labels match their explicit row labels."""
import argparse
import json
from pathlib import Path

from inventory import OUT, ROOT, digest
from model import language
from package import build, verify
from pipeline import convert, new_dir, records, validate, write_json

FORMAT = 'wordbook.local-direction-revision.v1'
LANGUAGE_FIELDS = ('source_language', 'target_language')


def row_languages(document):
  book = document['book']
  entries = document['entries']
  if not entries or book['entry_count'] != len(entries) or book['direction'] != 'source_to_target':
    raise ValueError('unconfirmed_v1_direction')
  lemmas = set()
  glosses = set()
  for entry in entries:
    lemmas.add(language(entry['lemma']['language']))
    if not entry['glosses']:
      raise ValueError('missing_explicit_gloss_language')
    glosses.update(language(gloss['lang']) for gloss in entry['glosses'])
  if len(lemmas) != 1 or len(glosses) != 1 or 'und' in lemmas | glosses:
    raise ValueError('ambiguous_v1_language_pair')
  return next(iter(lemmas)), next(iter(glosses))


def file_hashes(folder):
  return {p.name: digest(p) for p in sorted(folder.iterdir()) if p.is_file()}


def check_conversion(before, after, source_hash):
  for name in ('entries.jsonl', 'identity_registry.json'):
    if digest(before / name) != digest(after / name):
      raise ValueError(f'changed_lexical_content_or_identity:{name}')
  for name in ('items.jsonl', 'report.jsonl'):
    for old, new in zip(records(before / name), records(after / name), strict=True):
      if name == 'items.jsonl':
        old['source_ref']['sha256'] = source_hash
      else:
        old['source_sha256'] = source_hash
      if old != new:
        raise ValueError(f'changed_occurrence_or_disposition:{name}')


def revise_book(row, original_hash, destination):
  name = row['book']
  original = Path(row['source'])
  if original_hash != row['sha256'] or digest(original) != original_hash or original.name != name:
    raise ValueError('local_original_mismatch')
  previous = row.get('reviewed_source', dict(path=original, sha256=original_hash))
  source = Path(previous['path'])
  stage = Path(row['output'])
  before = validate(stage)
  source_id = 'local-corrected:' + name
  if (
    row['release_allowed'] is not False or before['source']['source_id'] != source_id
    or before['source']['sha256'] != previous['sha256'] or digest(source) != previous['sha256']
    or source.name != name or before['entries'] != row['entries'] or before['counts'] != row['counts']
  ):
    raise ValueError('local_prior_stage_mismatch')
  result = dict(book=name, book_id=before['book']['book_id'], source_id=source_id,
                original_sha256=original_hash, input_sha256=previous['sha256'],
                input_stage_sha256=digest(stage / 'manifest.json'), entries=before['entries'],
                items=before['items'], counts=before['counts'], release_allowed=False)
  document = json.loads(source.read_bytes())
  if document.get('schema_version') != 'wordbook.v1':
    return dict(result, status='outside_v1_direction_scope')
  book = document['book']
  declared = tuple(language(book[key]) for key in LANGUAGE_FIELDS)
  observed = row_languages(document)
  result.update(declared_pair=declared, explicit_row_pair=observed, direction=book['direction'])
  if observed != (before['book']['source_language'], before['book']['gloss_language']):
    raise ValueError('explicit_row_pair_disagrees_with_prior_stage')
  if before['items'] != len(document['entries']):
    raise ValueError('missing_v1_occurrences')
  if declared == observed:
    return dict(result, status='already_aligned')
  if declared != observed[::-1] or before['source']['metadata'].get('book') != book:
    raise ValueError('unconfirmed_reverse_book_labels')

  output = new_dir(destination / before['book']['book_id'])
  candidate = output / name
  document['book'] = dict(book, **dict(zip(LANGUAGE_FIELDS, observed, strict=True)))
  write_json(candidate, document)
  # A full readback with the two revised fields restored proves that the
  # derivative preserves all input JSON values and list ordering.
  readback = json.loads(candidate.read_bytes())
  readback['book'].update(dict(zip(LANGUAGE_FIELDS, declared, strict=True)))
  document['book'] = book
  if readback != document:
    raise ValueError('source_values_changed')

  output_stage = output / 'stage'
  after = convert(candidate, output_stage, source_id, *observed, registry=stage / 'identity_registry.json')
  validate(output_stage)
  if (after['book']['book_id'] != before['book']['book_id'] or
      any(after[key] != before[key] for key in ('entries', 'items', 'counts'))):
    raise ValueError('changed_book_identity_or_coverage')
  check_conversion(stage, output_stage, after['source']['sha256'])
  first, repeat = output / 'package', output / 'repeat'
  for folder in (first, repeat):
    build(output_stage, folder, compact_sqlite=True)
    verify(folder)
  hashes = file_hashes(first)
  if hashes != file_hashes(repeat) or digest(source) != previous['sha256'] or digest(original) != original_hash:
    raise ValueError('nonreproducible_package_or_source_changed')
  return dict(result, status='revised', output_sha256=digest(candidate),
              output_stage_sha256=digest(output_stage / 'manifest.json'), package_files=hashes)


def revise(ledger_path, expected_sha256, output):
  if digest(ledger_path) != expected_sha256:
    raise ValueError('local_ledger_sha256_mismatch')
  prior = json.loads(ledger_path.read_bytes())
  locks = json.loads((OUT / 'book_correspondence.json').read_bytes())
  locked = {row['book_filename']: row['corrected']['sha256'] for row in locks}
  names = {row['book'] for row in prior['books']}
  if (names != locked.keys() or len(locks) != len(locked)
      or not len(names) == len(prior['books']) == prior['expected'] == prior['processed']):
    raise ValueError('incomplete_local_inventory')
  destination = new_dir(output)
  results = []
  failed = 0
  for row in prior['books']:
    name = row['book']
    try:
      result = revise_book(row, locked[name], destination)
    except (ValueError, OSError, KeyError, TypeError) as error:
      result = dict(book=name, status='held', error=str(error),
                    original_sha256=locked[name], release_allowed=False)
      failed += 1
    results.append(result)
    print(f'{name}: {result["status"]}', flush=True)
    write_json(destination / 'revisions.json',
               dict(format=FORMAT, input_ledger_sha256=expected_sha256, books=results,
                    release_allowed=False))
  return 2 if failed else 0


if __name__ == '__main__':
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument('--governance', required=True, type=Path)
  parser.add_argument('--sha256', required=True)
  parser.add_argument('--out', required=True, type=Path)
  args = parser.parse_args()
  raise SystemExit(revise(args.governance, args.sha256, args.out))
