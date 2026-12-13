"""Download immutable upstream objects to a new isolated directory, verifying blobs."""
import argparse
import concurrent.futures
import hashlib
import json
import pathlib
import urllib.parse
import urllib.request

from pipeline import new_dir, write_json

ROOT = pathlib.Path(__file__).resolve().parents[2]

def fetch_one(item, out):
  suffix = pathlib.PurePosixPath(item['path']).suffix.lower()
  target = out / (item['sha'] + suffix)
  result = dict(path=item['path'], git_blob_sha1=item['sha'], bytes=item['size'], local=str(target))
  try:
    if item['size'] > 256 * 1024 * 1024: raise ValueError('source_size_limit')
    url = 'https://raw.githubusercontent.com/lilinji/English/' + item['commit'] + '/' + urllib.parse.quote(item['path'])
    with urllib.request.urlopen(url, timeout=60) as response:
      data = response.read(item['size'] + 1)
    if len(data) != item['size']: raise ValueError('source_size_mismatch')
    blob = hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest()
    if blob != item['sha']: raise ValueError('git_blob_mismatch')
    # Exclusive creation: identical blobs can legitimately have multiple paths.
    try:
      with target.open('xb') as f: f.write(data)
    except FileExistsError:
      if target.read_bytes() != data: raise ValueError('cache_collision')
    result.update(status='verified', sha256=hashlib.sha256(data).hexdigest())
  except Exception as ex: result.update(status='failed', error=f'{type(ex).__name__}:{ex}')
  return result

def main():
  parser = argparse.ArgumentParser()
  parser.add_argument('--out', required=True)
  parser.add_argument('--classification', default='structured')
  parser.add_argument('--retry', help='Completed acquisition report; retry only failures into a new directory')
  args = parser.parse_args()
  out = new_dir(args.out)
  lock = json.loads((ROOT / 'docs/wordbooks/p0_p2/upstream.lock.json').read_text(encoding='utf-8'))
  items = [f for f in lock['files'] if f['classification'] == args.classification]
  previous = {}
  if args.retry:
    report = json.loads(pathlib.Path(args.retry).read_text(encoding='utf-8'))
    if report['commit'] != lock['commit'] or report['processed'] != report['expected']:
      raise ValueError('retry_requires_completed_matching_acquisition')
    previous = {r['path']: r for r in report['files'] if r['status'] == 'verified'}
  results = []
  with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
    for result in pool.map(lambda item: previous.get(item['path']) or fetch_one(item, out), items):
      results.append(result)
      write_json(out / 'acquisition.json', dict(commit=lock['commit'], expected=len(items), processed=len(results), files=results))
      if len(results) % 25 == 0: print(f'{len(results)}/{len(items)} verified={sum(r["status"]=="verified" for r in results)}', flush=True)
  failed = sum(r['status'] != 'verified' for r in results)
  print(json.dumps(dict(processed=len(results), failed=failed)))
  return 2 if failed else 0

if __name__ == '__main__': raise SystemExit(main())
