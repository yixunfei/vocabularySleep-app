"""Build pinned local source revisions and retain the original governance evidence."""

import argparse
import hashlib
import json
from pathlib import Path

from govern_local import ROOT, audit_book
from inventory import digest
from model import dumps, sha
from pipeline import new_dir, validate, write_json
import validation

FORMAT = 'wordbook.local-source-review.v1'
POSITIONS = 'clear_generated_pos_usage'
GLOSS = 'restore_reviewed_v1_gloss'


def clear_generated_usage(row):
  parts = row['parts_of_speech']
  notes = row['notes']
  if not parts or not all(isinstance(part, dict) and isinstance(part.get('pos'), str) for part in parts):
    raise ValueError('local_review_expected_pos_objects')
  expected = '词性：' + ', '.join(['[object Object]'] * len(parts))
  if notes.get('usage') != expected:
    raise ValueError('local_review_expected_generated_usage')
  return dict(row, notes=dict(notes, usage='')), ['notes.usage']


def restore_v1_gloss(row, decision):
  validation.obj(decision, ('entry_id', 'before_sha256', 'meaning', 'language', 'notes', 'reference'))
  validation.corrected_gloss(decision)
  if row['entry_id'] != decision['entry_id'] or sha(row) != decision['before_sha256']:
    raise ValueError('local_review_row_mismatch')
  expected = {'lang': decision['language'], 'text': '', 'type': 'primary'}
  if row.get('glosses') != [expected]:
    raise ValueError('local_review_expected_blank_primary_gloss')
  validation.obj(decision['notes'], ('etymology', 'roots'))
  validation.text(decision['notes']['etymology'])
  if not isinstance(decision['notes']['roots'], str):
    raise ValueError('local_review_invalid_roots')
  return dict(row, glosses=[dict(expected, text=decision['meaning'])],
              notes=dict(row['notes'], **decision['notes'])), [
    'glosses.0.text', 'notes.etymology', 'notes.roots',
  ]


def materialize(source, profile, out):
  validation.obj(profile, ('book', 'source_sha256', 'action', 'expected_rows'), ('edits',))
  validation.integer(profile['expected_rows'], 1)
  raw = source.read_bytes()
  if (source.name != profile['book'] or hashlib.sha256(raw).hexdigest() != profile['source_sha256']):
    raise ValueError('local_review_source_mismatch')
  document = json.loads(raw)
  action = profile['action']
  edits = profile.get('edits', {})
  if action not in (POSITIONS, GLOSS) or not isinstance(edits, dict) or (action == POSITIONS and edits):
    raise ValueError('invalid_local_review_action')
  if action == GLOSS:
    if document.get('schema_version') != 'wordbook.v1':
      raise ValueError('local_review_expected_wordbook_v1')
    if len(edits) != profile['expected_rows'] or any(not isinstance(edit, dict) for edit in edits.values()):
      raise ValueError('local_review_scope_mismatch')
  edits = dict(edits)
  changed = []
  for index, original in enumerate(document['entries']):
    location = f'/entries/{index}'
    decision = edits.pop(location, None)
    if action == POSITIONS:
      updated, fields = clear_generated_usage(original)
    elif decision is not None:
      updated, fields = restore_v1_gloss(original, decision)
    else:
      continue
    row = dict(location=location, changed_fields=fields, before_sha256=sha(original),
               after_sha256=sha(updated))
    if decision is not None:
      row['reference'] = decision['reference']
    changed.append(row)
    document['entries'][index] = updated
  if edits or len(changed) != profile['expected_rows']:
    raise ValueError('local_review_scope_mismatch')
  metadata = dict(document.get('metadata', {}))
  if 'local_source_review' in metadata:
    raise ValueError('local_review_already_applied')
  target = out / source.name
  if target.exists():
    raise FileExistsError(target)
  audit_path = out / (source.stem + '.reviews.jsonl')
  with audit_path.open('x', encoding='utf-8', newline='\n') as stream:
    for row in changed:
      stream.write(dumps(row) + '\n')
  metadata['local_source_review'] = dict(
    format=FORMAT, original_sha256=profile['source_sha256'], action=action,
    reviewed_rows=len(changed), row_review_sha256=digest(audit_path),
    references=sorted({row['reference'] for row in changed if 'reference' in row}),
  )
  document['metadata'] = metadata
  write_json(target, document)
  return dict(metadata['local_source_review'], path=str(target), sha256=digest(target),
              row_review_path=str(audit_path))


def review_local(previous, profiles, output):
  prior = json.loads(previous.read_bytes())
  config = json.loads(profiles.read_bytes())
  validation.obj(config, ('format', 'profiles'))
  if config['format'] != FORMAT:
    raise ValueError('unsupported_local_review_format')
  fixed = json.loads((ROOT / 'docs/wordbooks/p0_p2/book_correspondence.json').read_bytes())
  locked = {book['book_filename']: book for book in fixed}
  before = {book['book']: book for book in prior['books']}
  proposals = {profile['book']: profile for profile in config['profiles']}
  if (not len(locked) == len(before) == len(prior['books']) == prior['expected'] == prior['processed']
      or locked.keys() != before.keys() or not proposals or proposals.keys() - locked.keys()
      or len(proposals) != len(config['profiles'])):
    raise ValueError('local_review_inventory_mismatch')
  for name, row in before.items():
    if row['sha256'] != locked[name]['corrected']['sha256'] or row['release_allowed'] is not False:
      raise ValueError('local_review_inventory_fingerprint_mismatch')
  target = new_dir(output.resolve())
  derivatives = new_dir(target / 'reviewed-sources')
  for name, profile in proposals.items():
    book = locked[name]
    source = ROOT / book['corrected']['path']
    original = before[name]
    if profile['source_sha256'] != original['sha256'] or 'reviewed_source' in original:
      raise ValueError('local_review_origin_mismatch')
    old_stage = Path(original['output'])
    old_manifest = validate(old_stage, strict=False)
    if (old_manifest['source']['sha256'] != original['sha256']
        or old_manifest['source']['source_id'] != 'local-corrected:' + name):
      raise ValueError('local_review_old_stage_mismatch')
    reviewed = materialize(source, profile, derivatives)
    before[name] = audit_book(book, target, reviewed_source=reviewed,
                             registry=old_stage / 'identity_registry.json')
  result = dict(prior, books=list(before.values()))
  write_json(target / 'governance.json', result)
  return result


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  for option in ('previous', 'profiles', 'out'):
    parser.add_argument('--' + option, type=Path, required=True)
  args = parser.parse_args()
  result = review_local(args.previous, args.profiles, args.out)
  complete = sum(book['complete_structure'] for book in result['books'])
  print(json.dumps(dict(processed=result['processed'], complete=complete)))
  return 0 if complete == result['expected'] else 2


if __name__ == '__main__':
  raise SystemExit(main())
