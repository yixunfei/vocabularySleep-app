"""Convert verified fixed upstream sources; every candidate has a disposition."""
import argparse
import collections
import json
import pathlib
import time

from inventory import digest
from pipeline import convert, new_dir, records, validate, write_json

ROOT = pathlib.Path(__file__).resolve().parents[2]

def convert_one(item, acquisition, out, headerless_blobs, *, text_profile=None, table_profile=None,
                pronunciation_profile=None,gloss_profile=None):
  result = dict(path=item['path'], git_blob_sha1=item['sha'], release_allowed=False,
                semantic_review='pending')
  if acquisition is None or acquisition['status'] != 'verified':
    return dict(result, status='source_unavailable', error=(acquisition or {}).get('error', 'not_acquired'))
  try:
    source = pathlib.Path(acquisition['local'])
    before = digest(source)
    if before != acquisition['sha256'] or source.stat().st_size != item['size']:
      raise ValueError('source_changed_after_acquisition')
    # Recheck the immutable lock, not only the mutable acquisition report.
    import hashlib
    blob = hashlib.sha1(b'blob ' + str(item['size']).encode() + b'\0' + source.read_bytes()).hexdigest()
    if blob != item['sha']: raise ValueError('source_blob_mismatch')
    dest = out / item['sha']
    columns = ['word', 'meaning'] if item['sha'] in headerless_blobs else None
    start = time.perf_counter()
    m = convert(source, dest, 'lilinji/English:' + item['path'], columns=columns,
                text_profile=text_profile,table_profile=table_profile,pronunciation_profile=pronunciation_profile,
                gloss_profile=gloss_profile)
    validate(dest, strict=False)
    reasons = collections.Counter(r['reason'] for r in records(dest / 'report.jsonl'))
    if digest(source) != before: raise ValueError('source_changed_during_conversion')
    result.update(status='structure_complete' if m['complete'] else 'quarantined',
                  sha256=before, source_unchanged=True, counts=m['counts'],
                  entries=m['entries'], items=m['items'], reasons=dict(reasons),
                  output=str(dest), elapsed_seconds=time.perf_counter()-start)
  except Exception as ex: result.update(status='failed', error=f'{type(ex).__name__}:{ex}')
  return result

def main():
  parser = argparse.ArgumentParser()
  parser.add_argument('--acquisition', required=True)
  parser.add_argument('--out', required=True)
  args = parser.parse_args()
  acquired = json.loads(pathlib.Path(args.acquisition).read_text(encoding='utf-8'))
  lock = json.loads((ROOT / 'docs/wordbooks/p0_p2/upstream.lock.json').read_text(encoding='utf-8'))
  if acquired['commit'] != lock['commit']: raise ValueError('commit_mismatch')
  if acquired['processed'] != acquired['expected']: raise ValueError('acquisition_still_running')
  sources = {r['path']: r for r in acquired['files']}
  samples = json.loads((ROOT / 'tools/wordbook_pipeline/samples.lock.json').read_text(encoding='utf-8'))
  # Only the previously inspected Java sample has an approved headerless map.
  headerless = {s['git_blob'] for s in samples['samples'] if s['local_path'].endswith('sample_4.xls')}
  out = new_dir(args.out)
  results = []
  items = [f for f in lock['files'] if f['classification'] == 'structured']
  for item in items:
    result = convert_one(item, sources.get(item['path']), out, headerless)
    results.append(result)
    write_json(out / 'governance.json', dict(commit=lock['commit'], expected=len(items),
                processed=len(results), status_counts=dict(collections.Counter(r['status'] for r in results)), files=results))
    if len(results) % 10 == 0: print(f'{len(results)}/{len(items)} {result["status"]}', flush=True)
  print(json.dumps(dict(collections.Counter(r['status'] for r in results))))
  return 0 if all(r['status'] == 'structure_complete' for r in results) else 2

if __name__ == '__main__': raise SystemExit(main())
