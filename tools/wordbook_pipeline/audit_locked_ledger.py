"""Bind a retained upstream conversion ledger to the locked source archive."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path

from adapters import read_rows
from inventory import OUT, digest
from pipeline import new_dir, records, validate, write_json


def index_rows(rows, key):
  indexed = {row[key]: row for row in rows}
  if len(indexed) != len(rows):
    raise ValueError(f'duplicate_index_key:{key}')
  return indexed


def audit_source(source, locked, archived, row):
  expected_hash = archived['sha256']
  if (
    archived['status'] != 'verified' or archived['classification'] != 'structured'
    or row['git_blob_sha1'] != archived['git_blob_sha1'] or row['git_blob_sha1'] != locked['sha']
    or row['sha256'] != expected_hash or row['release_allowed'] is not False
  ):
    raise ValueError('ledger_source_mismatch')
  raw = source.read_bytes()
  blob = hashlib.sha1(f'blob {len(raw)}\0'.encode() + raw).hexdigest()
  if len(raw) != locked['size'] or blob != locked['sha'] or hashlib.sha256(raw).hexdigest() != expected_hash:
    raise ValueError('archive_source_mismatch')
  stage = Path(row['output'])
  manifest = validate(stage)
  if (
    manifest['source']['source_id'] != 'lilinji/English:' + row['path']
    or manifest['source']['sha256'] != expected_hash
    or any(manifest[k] != row[k] for k in ('counts', 'entries', 'items'))
    or row['status'] != 'structure_complete'
  ):
    raise ValueError('stage_ledger_mismatch')
  config = manifest['adapter_config']
  original_rows = read_rows(source, config['columns'], config.get('text_profile'), config.get('table_profile'))
  reasons = Counter()
  for ordinal, ((location, original), report) in enumerate(
    zip(original_rows, records(stage / 'report.jsonl'), strict=True), 1,
  ):
    if report['ordinal'] != ordinal or report['location'] != location:
      raise ValueError(f'row_location_mismatch:{location}')
    if 'raw' in report and report['raw'] != getattr(original, 'original', original):
      raise ValueError(f'row_value_mismatch:{location}')
    reasons[report['reason']] += 1
  if reasons != row['reasons'] or digest(source) != expected_hash:
    raise ValueError('disposition_or_source_changed')
  return dict(path=row['path'], sha256=expected_hash, git_blob_sha1=blob,
              stage_manifest_sha256=digest(stage / 'manifest.json'), entries=row['entries'],
              items=row['items'], counts=row['counts'])


def audit(archive_root, ledger_path, output):
  lock_path = OUT / 'upstream.lock.json'
  export_path = archive_root / '索引与说明/源资料清单.json'
  lock, export, ledger = (json.loads(p.read_bytes()) for p in (lock_path, export_path, ledger_path))
  locked = index_rows(lock['files'], 'path')
  archived = index_rows(export['upstream'], 'path')
  ledger_rows = index_rows(ledger['files'], 'path')
  structured = {name for name, source in locked.items() if source['classification'] == 'structured'}
  if (lock['commit'] != export['upstream_commit'] or lock['commit'] != ledger['commit']
      or locked.keys() != archived.keys() or structured != ledger_rows.keys()
      or len(structured) != ledger['expected'] or ledger['processed'] != ledger['expected']):
    raise ValueError('incomplete_locked_inventory')
  destination = new_dir(output)
  counts = Counter()
  failures = []
  with (destination / 'sources.jsonl').open('x', encoding='utf-8', newline='\n') as stream:
    for n, name in enumerate(sorted(structured), 1):
      try:
        source = (archive_root / archived[name]['target']).resolve()
        source.relative_to(archive_root)
        result = audit_source(source, locked[name], archived[name], ledger_rows[name])
        counts.update(result['counts'])
      except (ValueError, OSError, KeyError) as error:
        result = dict(path=name, error=str(error))
        failures.append(result)
      stream.write(json.dumps(result, ensure_ascii=False, sort_keys=True) + '\n')
      if n % 50 == 0:
        print(f'{n}/{len(structured)} ({len(failures)} failed)', flush=True)
  result = dict(commit=lock['commit'], lock_sha256=digest(lock_path), archive_index_sha256=digest(export_path),
                ledger_sha256=digest(ledger_path), expected=len(structured),
                verified=len(structured) - len(failures), counts=dict(counts), failures=failures,
                rows_sha256=digest(destination / 'sources.jsonl'), release_allowed=False)
  write_json(destination / 'summary.json', result)
  return 2 if failures else 0


if __name__ == '__main__':
  parser = argparse.ArgumentParser(description=__doc__)
  for option in ('archive', 'governance', 'out'):
    parser.add_argument('--' + option, required=True, type=Path)
  args = parser.parse_args()
  raise SystemExit(audit(args.archive.resolve(), args.governance, args.out))
