"""Read-only 32-book structural governance; never implies semantic approval."""
import argparse
import collections
import json
import pathlib

from inventory import digest
from pipeline import convert, new_dir, records, validate, write_json
from model import uid

ROOT = pathlib.Path(__file__).resolve().parents[2]

def audit_book(book, out, *, reviewed_source=None, registry=None):
  source = ROOT / book['corrected']['path']
  before = digest(source)
  if before != book['corrected']['sha256']: raise ValueError('source_changed_since_inventory')
  evidence = book['language_evidence']
  # This is source metadata, not a language guess from script frequency.
  language = evidence.get('lemma') or 'en'
  gloss_language = next(iter(evidence.get('first_gloss_languages', [])), 'zh')
  source_id = 'local-corrected:' + book['book_filename']
  dest = out / uid(source_id)
  input_path = source
  if reviewed_source:
    input_path = pathlib.Path(reviewed_source['path'])
    if digest(input_path) != reviewed_source['sha256']:
      raise ValueError('reviewed_source_changed')
  manifest = convert(input_path, dest, source_id, language, gloss_language, registry)
  if reviewed_source and manifest['source']['sha256'] != reviewed_source['sha256']:
    raise ValueError('reviewed_source_changed_during_audit')
  validate(dest, strict=False)
  reasons = collections.Counter()
  warnings = collections.Counter()
  for r in records(dest / 'report.jsonl'):
    reasons[r['reason']] += 1
    warnings.update(r.get('warnings', []))
  coverage = collections.Counter()
  languages = collections.Counter()
  gloss_languages = collections.Counter()
  selected = {}
  sampled_categories = set()
  total = manifest['entries']
  positions = {int(i * max(0, total - 1) / 99) for i in range(100)}
  longest = None
  for n, e in enumerate(records(dest / 'entries.jsonl')):
    languages[e['language']] += 1
    for key in ('pronunciations', 'examples', 'forms', 'relations', 'media', 'style', 'extensions'):
      if key in e: coverage[key] += 1
    for sense in e['senses']:
      gloss_languages.update(g['language'] for g in sense['glosses'])
    if n in positions: selected[e['entry_id']] = dict(entry=e, selection='evenly_spaced')
    if longest is None or len(json.dumps(e)) > longest[0]: longest = (len(json.dumps(e)), e)
    if any(ord(c) > 127 for c in e['lemma']) and 'non_ascii' not in sampled_categories:
      selected[e['entry_id']] = dict(entry=e, selection='non_ascii'); sampled_categories.add('non_ascii')
    if ' ' in e['lemma'] and 'phrase' not in sampled_categories:
      selected[e['entry_id']] = dict(entry=e, selection='phrase'); sampled_categories.add('phrase')
  if longest: selected[longest[1]['entry_id']] = dict(entry=longest[1], selection='longest_detail')
  after = digest(source)
  if after != before: raise ValueError('source_changed_during_audit')
  summary = dict(book=book['book_filename'], source=str(source), sha256=before,
                 source_unchanged=True, counts=manifest['counts'], entries=total,
                 complete_structure=manifest['complete'], reasons=dict(reasons),
                 warnings=dict(warnings), field_coverage=dict(coverage),
                 sampled_categories=sorted(sampled_categories),
                 languages=dict(languages), gloss_languages=dict(gloss_languages),
                 semantic_review='pending', release_allowed=False,
                 original_status=book['local_original_status'], output=str(dest),
                 sample_count=len(selected))
  if reviewed_source:
    summary['reviewed_source'] = reviewed_source
  write_json(dest / 'quality.json', summary)
  write_json(dest / 'review_samples.json', {'status': 'not_reviewed', 'samples': list(selected.values())})
  return summary

def main():
  parser = argparse.ArgumentParser()
  parser.add_argument('--out', required=True)
  args = parser.parse_args()
  out = new_dir(args.out)
  books = json.loads((ROOT / 'docs/wordbooks/p0_p2/book_correspondence.json').read_text(encoding='utf-8'))
  results = []
  for book in books:
    print(book['book_filename'], flush=True)
    try: result = audit_book(book, out)
    except Exception as ex:
      result = dict(book=book['book_filename'], error=f'{type(ex).__name__}:{ex}', release_allowed=False)
    results.append(result)
    write_json(out / 'governance.json', dict(expected=len(books), processed=len(results), books=results))
  print(json.dumps({'processed': len(results), 'errors': sum('error' in r for r in results)}))
  return 2 if any('error' in r for r in results) else 0

if __name__ == '__main__': raise SystemExit(main())
