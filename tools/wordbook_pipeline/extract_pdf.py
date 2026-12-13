"""PDF evidence extraction. Candidate rows require visual and semantic review."""
import argparse
import hashlib
import json
import pathlib
import pdfplumber
from pdf_layout import layout_rows, pipe_candidate as candidate, validate_layout_profiles

ROOT = pathlib.Path(__file__).resolve().parents[2]

def write_json(path, value):
  path.write_text(json.dumps(value, ensure_ascii=False, indent=2)+'\n', encoding='utf-8', newline='\n')

def extract(source, output, item, *, profile=None, expected_sha256=None):
  data = source.read_bytes()
  blob = hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
  if blob != item['sha'] or len(data) != item.get('size',len(data)):
    raise ValueError('source_blob_mismatch')
  sha = hashlib.sha256(data).hexdigest()
  if expected_sha256 is not None and expected_sha256 != sha: raise ValueError('source_sha256_mismatch')
  if profile is not None and (profile['sha256'] != sha or profile['git_blob_sha1'] != blob):
    raise ValueError('pdf_layout_profile_mismatch')
  total_candidates = 0; needs_ocr = []; rotated_pages = []
  layout_candidates = 0; unresolved = 0
  with pdfplumber.open(source) as pdf, output.open('x', encoding='utf-8', newline='\n') as stream:
    for number, page in enumerate(pdf.pages, 1):
      raw_text = page.extract_text(x_tolerance=1) or ''
      # Keep the complete original page text alongside the horizontal projection.
      # Diagonal watermarks otherwise interleave with vocabulary rows. This is
      # a candidate extraction only; no removed glyph is silently discarded.
      def horizontal(char):
        matrix = char.get('matrix', (1, 0, 0, 1, 0, 0))
        return abs(matrix[1]) < 0.001 and abs(matrix[2]) < 0.001
      rotated = [dict(text=c['text'], bbox=[c['x0'], c['top'], c['x1'], c['bottom']], matrix=c.get('matrix'))
                 for c in page.chars if not horizontal(c)]
      projected = page.filter(lambda obj: obj.get('object_type') != 'char' or horizontal(obj))
      rows = []
      for line in projected.extract_text_lines(x_tolerance=1, return_chars=False):
        row = dict(raw_text=line['text'], bbox=[line['x0'], line['top'], line['x1'], line['bottom']],
                   candidate_entry=candidate(line['text']) if profile is None else None)
        if row['candidate_entry']: total_candidates += 1
        rows.append(row)
      ocr = len(raw_text.strip()) < 20
      if ocr: needs_ocr.append(number)
      if rotated: rotated_pages.append(number)
      record = dict(source_id='lilinji/English:'+item['path'], source_sha256=sha,
                    git_blob_sha1=blob, page=number, bbox=list(page.bbox), raw_text=raw_text,
                    engine='pdfplumber', engine_version=pdfplumber.__version__, confidence=None,
                    ocr_required=ocr, review_status='pending', rows=rows, rotated_characters=rotated)
      if profile is not None:
        reviewed_rows = layout_rows(projected,number,profile)
        record.update(layout=profile['layout'],layout_rows=reviewed_rows)
        layout_candidates += sum(len(row['candidates']) for row in reviewed_rows)
        unresolved += sum(row['status']=='unresolved' for row in reviewed_rows)
      stream.write(json.dumps(record, ensure_ascii=False)+'\n')
      page.close()
    count = len(pdf.pages)
    if profile is not None and any(int(number)>count for number in profile['joins']):
      raise ValueError('pdf_layout_join_page_missing')
  if hashlib.sha256(source.read_bytes()).hexdigest() != sha: raise ValueError('source_changed')
  result = dict(pages=count, candidate_rows=total_candidates+layout_candidates, ocr_pages=needs_ocr,
                rotated_pages=rotated_pages, sha256=sha, source_unchanged=True,
                status='extracted_pending_review', output=str(output))
  if profile is not None: result.update(layout=profile['layout'],layout_unresolved_lines=unresolved)
  return result

def main():
  parser = argparse.ArgumentParser()
  parser.add_argument('--acquisition', required=True)
  parser.add_argument('--out', required=True)
  parser.add_argument('--profiles',type=pathlib.Path,
                      default=ROOT/'tools/wordbook_pipeline/pdf_layout_profiles.json')
  args = parser.parse_args()
  acquisition = json.loads(pathlib.Path(args.acquisition).read_text(encoding='utf-8'))
  lock = json.loads((ROOT/'docs/wordbooks/p0_p2/upstream.lock.json').read_text(encoding='utf-8'))
  if acquisition['commit'] != lock['commit'] or acquisition['processed'] != acquisition['expected']:
    raise ValueError('incomplete_or_mismatched_acquisition')
  sources = {r['path']:r for r in acquisition['files']}
  items = {f['path']:f for f in lock['files'] if f['classification']=='pdf_wordlist_candidate'}
  if set(sources)!=set(items) or len(sources)!=len(acquisition['files']):
    raise ValueError('pdf_acquisition_coverage_mismatch')
  profiles = json.loads(args.profiles.read_text(encoding='utf-8'))['profiles']
  profile_map = validate_layout_profiles(profiles,items,sources)
  out = pathlib.Path(args.out); out.mkdir(parents=True, exist_ok=False)
  results = []
  for item in items.values():
    result = dict(path=item['path'], git_blob_sha1=item['sha'], release_allowed=False)
    try:
      source = sources[item['path']]
      if source['status'] != 'verified': raise ValueError('source_unavailable')
      result.update(extract(pathlib.Path(source['local']), out/(item['sha']+'.jsonl'), item,
                           profile=profile_map.get(item['path']),expected_sha256=source['sha256']))
    except Exception as ex: result.update(status='failed', error=f'{type(ex).__name__}:{ex}')
    results.append(result)
    write_json(out/'extraction.json', dict(commit=lock['commit'],expected=len(items),
                                         processed=len(results),files=results))
    print(f'{len(results)}/{len(items)} {result["status"]}', flush=True)
  return 2 if any(r['status']=='failed' for r in results) else 0

if __name__=='__main__': raise SystemExit(main())
