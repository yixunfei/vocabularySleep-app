"""Reconvert explicitly reviewed sources, retaining the previous full ledger."""
import argparse
import collections
import json
import pathlib
from govern_upstream import ROOT, convert_one
from pipeline import new_dir, validate, write_json
import validation

def checked_profiles(profiles, locked, sources):
  result = {}
  for profile in profiles:
    path = profile['path']
    if path in result or path not in locked or path not in sources:
      raise ValueError('duplicate_or_unknown_profile')
    item, source = locked[path], sources[path]
    if (source['status'] != 'verified' or profile['git_blob_sha1'] != item['sha']
        or profile['sha256'] != source['sha256']):
      raise ValueError('profile_not_reviewed_or_changed')
    suffix = pathlib.PurePosixPath(path).suffix.lower()
    columns = profile.get('columns')
    review_status = profile['review_status']
    if 'pronunciation_profile' in profile and review_status != 'pronunciation_groups_reviewed':
      raise ValueError('profile_not_reviewed_or_changed')
    if 'gloss_profile' in profile and review_status != 'gloss_groups_reviewed':
      raise ValueError('profile_not_reviewed_or_changed')
    if review_status == 'column_mapping_reviewed':
      if (suffix not in ('.xls', '.xlsx') or columns != ['word','meaning']
          or 'text_profile' in profile or 'table_profile' in profile):
        raise ValueError('profile_not_reviewed_or_changed')
      result[path] = ({item['sha']}, {})
    elif review_status == 'text_rows_reviewed':
      if suffix != '.txt' or 'columns' in profile or 'table_profile' in profile:
        raise ValueError('profile_not_reviewed_or_changed')
      config = profile['text_profile']
      validation.text_profile(config, profile['sha256'])
      result[path] = (set(), {'text_profile':config})
    elif review_status == 'table_rows_reviewed':
      if columns not in (None,['word','meaning']) or 'text_profile' in profile:
        raise ValueError('profile_not_reviewed_or_changed')
      config = profile['table_profile']
      validation.table_profile(config, profile['sha256'], suffix)
      result[path] = ({item['sha']} if columns else set(), {'table_profile':config})
    elif review_status == 'pronunciation_groups_reviewed':
      if any(key in profile for key in ('columns','text_profile','table_profile')):
        raise ValueError('profile_not_reviewed_or_changed')
      config = profile['pronunciation_profile']
      validation.pronunciation_profile(config, profile['sha256'], suffix)
      result[path] = (set(), {'pronunciation_profile':config})
    elif review_status == 'gloss_groups_reviewed':
      if any(key in profile for key in ('columns','text_profile','table_profile')):
        raise ValueError('profile_not_reviewed_or_changed')
      config = profile['gloss_profile']
      validation.gloss_profile(config,profile['sha256'],suffix)
      result[path] = (set(), {'gloss_profile':config})
    else:
      raise ValueError('profile_not_reviewed_or_changed')
  if not result: raise ValueError('empty_profile_set')
  return result

def prior_spreadsheet_config(previous, item, source_hash):
  manifest = validate(previous['output'],strict=False)
  adapter = manifest['adapter_config']
  if (manifest['source']['sha256'] != source_hash
      or manifest['source']['source_id'] != 'lilinji/English:' + item['path']
      or adapter['columns'] not in (None,['word','meaning'])
      or adapter['language'] != 'en' or adapter['gloss_language'] != 'zh'):
    raise ValueError('previous_spreadsheet_adapter_mismatch')
  selective = ('table_profile','pronunciation_profile','gloss_profile')
  return ({item['sha']} if adapter['columns'] else set()), {key:adapter[key] for key in selective if key in adapter}

def spreadsheet_config(previous, item, source_hash, headerless_blobs, options):
  if 'output' not in previous:
    return headerless_blobs, options
  previous_blobs, prior = prior_spreadsheet_config(previous, item, source_hash)
  combined = dict(prior, **options)
  if 'table_profile' in prior and 'table_profile' in options:
    table = options['table_profile']
    combined['table_profile'] = dict(table, rows=dict(prior['table_profile']['rows'], **table['rows']))
  return headerless_blobs | previous_blobs, combined

def main():
  parser = argparse.ArgumentParser()
  parser.add_argument('--previous', required=True)
  parser.add_argument('--acquisition', required=True)
  parser.add_argument('--out', required=True)
  parser.add_argument('--profiles', default=ROOT/'tools/wordbook_pipeline/source_profiles.json', type=pathlib.Path)
  args = parser.parse_args()
  ledger = pathlib.Path(args.previous).resolve()
  previous = json.loads(ledger.read_text(encoding='utf-8'))
  acquired = json.loads(pathlib.Path(args.acquisition).read_text(encoding='utf-8'))
  lock = json.loads((ROOT/'docs/wordbooks/p0_p2/upstream.lock.json').read_text(encoding='utf-8'))
  profiles = json.loads(args.profiles.read_text(encoding='utf-8'))['profiles']
  if previous['commit'] != lock['commit'] or acquired['commit'] != lock['commit']:
    raise ValueError('commit_mismatch')
  sources = {r['path']:r for r in acquired['files']}
  old = {r['path']:r for r in previous['files']}
  items = {f['path']:f for f in lock['files'] if f['classification']=='structured'}
  if (set(old) != set(items) or len(old) != len(previous['files'])
      or any(r['git_blob_sha1'] != items[path]['sha'] or r['release_allowed'] is not False for path,r in old.items())):
    raise ValueError('previous_coverage_mismatch')
  if len(sources) != len(acquired['files']): raise ValueError('duplicate_acquisition_path')
  profile_map = checked_profiles(profiles, items, sources)
  out = new_dir(args.out); results = []
  for path, item in items.items():
    profile = profile_map.get(path)
    if profile:
      headerless_blobs, options = profile
      if options.keys() & {'table_profile', 'pronunciation_profile', 'gloss_profile'}:
        headerless_blobs, options = spreadsheet_config(
            old[path], item, sources[path]['sha256'], headerless_blobs, options)
      result = convert_one(item, sources[path], out, headerless_blobs, **options)
      result['profile'] = args.profiles.name
      result['previous_status'] = old[path]['status']
      print(path, result['status'], flush=True)
    else:
      result = dict(old[path], inherited_from=str(ledger))
    results.append(result)
    write_json(out/'governance.json', dict(commit=lock['commit'], expected=len(items), processed=len(results),
      status_counts=dict(collections.Counter(r['status'] for r in results)), files=results))
  print(json.dumps(dict(collections.Counter(r['status'] for r in results))))
  return 0 if all(r['status']=='structure_complete' for r in results) else 2

if __name__ == '__main__': raise SystemExit(main())
