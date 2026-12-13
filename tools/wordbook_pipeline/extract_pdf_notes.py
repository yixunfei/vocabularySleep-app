"""Audit the locked third-volume vocabulary notes without publishing a wordbook."""
import argparse
import collections
import hashlib
import io
import json
from pathlib import Path

from compare_pdf_sources import best_match, collect_structured, ledger_rows, load, normalized
from pdf_notes import (SECTION_NAMES, classify_rows, lesson_ranges, located_heading, location,
                       outline_destinations, section_boundaries)


ROOT = Path(__file__).resolve().parents[2]
NOTES_BLOB = '1f4635d8c096f8eed7f2e81e1c1a81cafb6de0fd'
NOTES_SHA256 = '04baa861703bb8c1669dfee2e6856719acbda1861de19e3aa98a547dcb2fc778'
VOLUME = '8.新概念英语/新概念英语第三册（新版）.xlsx'


def read_locked_notes(acquisition, lock):
  items = [f for f in lock['files']
           if f['classification'] == 'pdf_needs_review' and f['sha'] == NOTES_BLOB]
  sources = [f for f in acquisition['files'] if f['git_blob_sha1'] == NOTES_BLOB]
  if len(items) != 1 or len(sources) != 1 or acquisition['commit'] != lock['commit']:
    raise ValueError('notes_acquisition_scope_mismatch')
  item, source = items[0], sources[0]
  if (source['path'] != item['path'] or source['status'] != 'verified'
      or source['sha256'] != NOTES_SHA256 or source['bytes'] != item['size']):
    raise ValueError('notes_acquisition_identity_mismatch')
  data = Path(source['local']).read_bytes()
  blob = hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest()
  if blob != NOTES_BLOB or len(data) != item['size'] or hashlib.sha256(data).hexdigest() != NOTES_SHA256:
    raise ValueError('notes_source_bytes_mismatch')
  return source, data


def detect_sections(reader, lesson_count):
  destinations = outline_destinations(reader, reader.outline)
  for lesson, first, stop, bookmarks in lesson_ranges(destinations, len(reader.pages), lesson_count):
    printed = []
    for number in range(first, stop):
      for line in reader.pages[number - 1].extract_text().splitlines():
        title = line.strip()
        if title in SECTION_NAMES:
          printed.append((title, number))
    start, end = section_boundaries(printed, bookmarks)
    yield {'lesson': lesson, 'lesson_pages': [first, stop - 1],
           'start': start, 'end': end, 'bookmarks': bookmarks}


def page_lines(pdf, number):
  page = pdf.pages[number - 1]
  try:
    return [
      {'raw_text': row['text'], 'page': number, 'line': i,
       'bbox': [row['x0'], row['top'], row['x1'], row['bottom']]}
      for i, row in enumerate(page.extract_text_lines(x_tolerance=2, return_chars=False), 1)
    ]
  finally:
    page.close()


def extract_section(pdf, section):
  start_title, first = section['start']
  end_title, last = section['end']
  body = []
  bounds = {}
  for number in range(first, last + 1):
    rows = page_lines(pdf, number)
    start, end = 0, len(rows)
    if number == first:
      at = located_heading(rows, start_title)
      start = at + 1
      bounds['start'] = dict(location(rows[at]), title=start_title)
    if number == last:
      end = located_heading(rows, end_title)
      bounds['end'] = dict(location(rows[end]), title=end_title)
    if start > end:
      raise ValueError('notes_section_layout_order')
    body.extend(rows[start:end])
  if not body:
    raise ValueError('notes_empty_vocabulary_section')
  return dict(section, **bounds, rows=list(classify_rows(section['lesson'], body)))


def compare_candidates(sections, governance, lock):
  structured = list(ledger_rows(governance, lock, 'structured'))
  volume = next(row for row in structured if row['path'] == VOLUME)
  targets = collections.defaultdict(set)
  candidates = []
  for section in sections:
    for row in section['rows']:
      entry = row['candidate']
      if entry is None:
        continue
      for part, lemma in enumerate(entry['lemmas'], 1):
        key = normalized(lemma), normalized(entry['gloss'] or '')
        targets[key[0].casefold()].add(key)
        candidates.append((key, dict(location(row), lesson=section['lesson'], part=part, lemma=lemma)))
  overall = collections.defaultdict(lambda: collections.defaultdict(dict))
  volume_matches = collections.defaultdict(lambda: collections.defaultdict(dict))
  scanned = sum(collect_structured(row, targets, overall) for row in structured)
  volume_scanned = collect_structured(volume, targets, volume_matches)
  for key, candidate in candidates:
    matches = overall.get(key, {})
    volume_found = volume_matches.get(key, {})
    candidate.update(comparison=best_match(matches), witnesses=matches,
                     same_volume_comparison=best_match(volume_found), same_volume_witnesses=volume_found)
  return [candidate for _, candidate in candidates], len(structured), scanned, volume_scanned


def write_jsonl(path, rows):
  with path.open('x', encoding='utf-8', newline='\n') as stream:
    for row in rows:
      stream.write(json.dumps(row, ensure_ascii=False) + '\n')
  return hashlib.sha256(path.read_bytes()).hexdigest()


def audit(acquisition, governance, lock, out):
  import pdfplumber
  import pypdf

  source, data = read_locked_notes(acquisition, lock)
  reader = pypdf.PdfReader(io.BytesIO(data))
  sections = list(detect_sections(reader, 60))
  with pdfplumber.open(io.BytesIO(data)) as pdf:
    if len(pdf.pages) != len(reader.pages):
      raise ValueError('notes_engine_page_count_disagrees')
    sections = [extract_section(pdf, section) for section in sections]
  candidates, structures, scanned, volume_scanned = compare_candidates(sections, governance, lock)
  if hashlib.sha256(Path(source['local']).read_bytes()).hexdigest() != NOTES_SHA256:
    raise ValueError('notes_source_changed')
  out.mkdir(parents=True, exist_ok=False)
  sections_hash = write_jsonl(out / 'sections.jsonl', sections)
  candidates_hash = write_jsonl(out / 'candidates.jsonl', candidates)
  summary = {
    'format': 'wordbook.pdf-notes-audit.v1', 'commit': lock['commit'],
    'path': source['path'], 'git_blob_sha1': NOTES_BLOB, 'sha256': NOTES_SHA256,
    'pypdf_version': pypdf.__version__, 'pdfplumber_version': pdfplumber.__version__,
    'pages': len(reader.pages), 'lesson_count': len(sections),
    'vocabulary_pages': len({r['page'] for s in sections for r in s['rows']}),
    'same_page_section_ends_with_vocabulary': [
      s['lesson'] for s in sections if s['rows'][-1]['page'] == s['end']['page']
    ],
    'lessons_without_vocabulary_bookmarks': [
      s['lesson'] for s in sections if (s['start']['title'], s['start']['page']) not in s['bookmarks']
    ],
    'sections_sha256': sections_hash, 'candidates_sha256': candidates_hash,
    'row_counts': dict(collections.Counter(row['kind'] for s in sections for row in s['rows'])),
    'headword_gloss_counts': dict(collections.Counter(
      'missing' if row['candidate']['gloss_location'] is None else
      'same_line' if row['candidate']['gloss_location'] == location(row) else 'following_line'
      for s in sections for row in s['rows'] if row['candidate'] is not None)),
    'candidate_count': len(candidates),
    'structured_sources': structures, 'structured_entries_scanned': scanned,
    'same_volume_path': VOLUME, 'same_volume_entries_scanned': volume_scanned,
    'relation_counts': dict(collections.Counter(c['comparison'] for c in candidates)),
    'same_volume_relation_counts': dict(collections.Counter(c['same_volume_comparison'] for c in candidates)),
    'semantic_review': 'pending', 'licence_review': 'pending', 'release_allowed': False,
  }
  (out / 'audit.json').write_text(json.dumps(summary, ensure_ascii=False, indent=2) + '\n',
                                  encoding='utf-8', newline='\n')
  return summary


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument('--acquisition', required=True, type=Path)
  parser.add_argument('--governance', required=True, type=Path)
  parser.add_argument('--out', required=True, type=Path)
  args = parser.parse_args()
  summary = audit(load(args.acquisition), load(args.governance),
                  load(ROOT / 'docs/wordbooks/p0_p2/upstream.lock.json'), args.out)
  print(json.dumps(summary, ensure_ascii=False))


if __name__ == '__main__':
  main()
