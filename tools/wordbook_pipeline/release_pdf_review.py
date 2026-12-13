"""Verify the provenance and scope of PDF lexical decisions."""

import collections
import hashlib
import json
import math
import re

from release_sources import index
from validation import digest_value


STORY1_COVERAGE = 'p3/story1_semantic_coverage.json'
_BATCH_PREFIXES = ('', 'page1_', 'page1b_', 'page1c_', 'page2a_', 'page2b_', 'final_')
STORY1_ASSESSMENTS = tuple(f'p3/story1_{prefix}semantic_sample.json' for prefix in _BATCH_PREFIXES)
STORY2_COVERAGE = 'p3/story2_semantic_coverage.json'
STORY2_READBACK = 'p3/story2_text_readback.json'
STORY2_ASSESSMENTS = tuple(
    f'p3/story2_page{page}{batch}_semantic_sample.json'
    for page, batches in ((1, ('', 'b', 'c')), (2, 'abcd'), (3, 'abcd'), (4, 'abcd'), (5, ('',)))
    for batch in batches
)
NOTES_ASSESSMENTS = {
    'p3/pdf_notes_lesson1_review.json': (1,),
    'p3/pdf_notes_lessons2_3_review.json': (2, 3),
    'p3/pdf_notes_lessons4_5_review.json': (4, 5),
    'p3/pdf_notes_lessons6_7_review.json': (6, 7),
    'p3/pdf_notes_lessons8_9_review.json': (8, 9),
    'p3/pdf_notes_lessons10_11_review.json': (10, 11),
    'p3/pdf_notes_lessons12_13_review.json': (12, 13),
    'p3/pdf_notes_lessons14_15_review.json': (14, 15),
    'p3/pdf_notes_lessons16_17_review.json': (16, 17),
    'p3/pdf_notes_lessons18_19_review.json': (18, 19),
    'p3/pdf_notes_lessons20_21_review.json': (20, 21),
    'p3/pdf_notes_lessons22_23_review.json': (22, 23),
    'p3/pdf_notes_lessons24_25_review.json': (24, 25),
    'p3/pdf_notes_lessons26_27_review.json': (26, 27),
    'p3/pdf_notes_lessons28_29_review.json': (28, 29),
    'p3/pdf_notes_lessons30_31_review.json': (30, 31),
    'p3/pdf_notes_lessons32_33_review.json': (32, 33),
    'p3/pdf_notes_lessons34_35_review.json': (34, 35),
    'p3/pdf_notes_lessons36_37_review.json': (36, 37),
    'p3/pdf_notes_lessons38_39_review.json': (38, 39),
    'p3/pdf_notes_lessons40_41_review.json': (40, 41),
    'p3/pdf_notes_lessons42_43_review.json': (42, 43),
    'p3/pdf_notes_lessons44_45_reviewed.json': (44, 45),
    'p3/pdf_notes_lessons46_47_reviewed.json': (46, 47),
    'p3/pdf_notes_lessons48_49_reviewed.json': (48, 49),
    'p3/pdf_notes_lessons50_51_reviewed.json': (50, 51),
    'p3/pdf_notes_lessons52_53_reviewed.json': (52, 53),
    'p3/pdf_notes_lessons54_55_reviewed.json': (54, 55),
    'p3/pdf_notes_lessons56_57_reviewed.json': (56, 57),
    'p3/pdf_notes_lessons58_60_reviewed.json': (58, 59, 60),
}
_PREVIOUS_FIELDS = ('prior_sample_sha256', *(
    f'previous_{prefix}sample_sha256' for prefix in _BATCH_PREFIXES[1:-1]))

def verify_notes_headwords(lock, audit, raw_reports):
  source = index(lock['files'], 'path')[audit['path']]
  if (source['sha'] != audit['git_blob_sha1']
      or source['license_status'] != 'unresolved_no_redistribution'
      or audit['semantic_review'] != 'pending' or audit['licence_review'] != 'pending'
      or audit['release_allowed'] is not False or raw_reports.keys() != NOTES_ASSESSMENTS.keys()):
    raise ValueError('unexpected_notes_assessment_scope')
  positions, decisions = set(), collections.Counter()
  supporting_rows = 0
  for path, lessons in NOTES_ASSESSMENTS.items():
    report = json.loads(raw_reports[path])
    first = lessons == (1,)
    scope = 'lesson1' if first else f'lessons{lessons[0]}-{lessons[-1]}'
    candidates_key = 'candidates_sha256' if first else 'candidate_sha256'
    if (report['format'] != f'wordbook.p3.notes-{scope}-headword-review.v1'
        or report['pdf_git_blob_sha1'] != source['sha'] or report['pdf_sha256'] != audit['sha256']
        or report['sections_sha256'] != audit['sections_sha256']
        or report[candidates_key] != audit['candidates_sha256']
        or report['semantic_review'] != 'pending' or report['release_allowed'] is not False):
      raise ValueError('unexpected_notes_assessment_scope')
    totals = {str(report['chapter']): report['source_rows']} if first else report['source_rows_by_lesson']
    rows = report['rows']
    counts = collections.Counter(row['decision'] for row in rows)
    remaining = next(report[key] for key in ('unreviewed_supporting_rows', 'supporting_rows_not_reviewed',
                                            'supporting_rows_not_fully_reviewed') if key in report)
    if (set(totals) != set(map(str, lessons)) or {row.get('lesson', 1) for row in rows} != set(lessons)
        or counts != report['counts'] or len(rows) != report['reviewed_headword_rows']
        or counts.keys() - {'retain', 'retain_contextual_gloss', 'proposal_not_applied', 'defer'}
        or any(type(value) is not int or value < 1 for value in totals.values())
        or not 0 < remaining == sum(totals.values())-len(rows)):
      raise ValueError('unexpected_notes_assessment_counts')
    for row in rows:
      page, line, box = row['page'], row['line'], row['bbox']
      if (type(page) is not int or not 1 <= page <= audit['pages']
          or type(line) is not int or line < 1 or (page, line) in positions
          or len(box) != 4 or any(type(v) not in (int, float) or not math.isfinite(v) for v in box)
          or not (box[0] < box[2] and box[1] < box[3]) or row['ipa_review'] != 'pending'
          or hashlib.sha256(row['raw_headword_line'].encode()).hexdigest() != row['raw_headword_sha256']):
        raise ValueError('unexpected_notes_assessment_row')
      positions.add((page, line))
    supporting_rows += remaining
    decisions.update(counts)
  return dict(scope='contextual_headword_decisions', lessons=[n for group in NOTES_ASSESSMENTS.values() for n in group],
              headword_rows=len(positions), supporting_rows_pending=supporting_rows,
              retained=decisions['retain'] + decisions['retain_contextual_gloss'],
              proposals_not_applied=decisions['proposal_not_applied'], deferred=decisions['defer'],
              semantic_review='pending',
              release_allowed=False, report_sha256={path: hashlib.sha256(raw).hexdigest()
                                                   for path, raw in raw_reports.items()})



def _check_locked_pdf(locked, row, classification, commit, *, story='story1'):
  if (locked['sha'] != row['git_blob_sha1'] or locked['classification'] != classification
      or locked['commit'] != commit or row['upstream_commit'] != commit
      or locked['license_status'] != 'unresolved_no_redistribution'):
    raise ValueError(f'unexpected_{story}_assessment_source')


def _check_row(row, seen, positions):
  number = row['source_number']
  text = row['raw_text']
  marker = re.match(r'^\|\s*(\d+)\s*\|', text)
  candidate = row['original_candidate']
  box = row['bbox']
  if (type(number) is not int or marker is None or int(marker[1]) != number
      or number in seen or candidate['source_number'] != number
      or candidate['status'] != 'unreviewed'
      or row['pronunciation_disposition'] not in ('retained_unverified', 'difference_deferred')
      or row['page'] not in (1, 2, 3) or len(box) != 4
      or any(type(value) not in (int, float) or not math.isfinite(value) for value in box)
      or not (box[0] < box[2] and box[1] < box[3])
      or hashlib.sha256(text.encode()).hexdigest() != row['raw_text_sha256']):
    raise ValueError('unexpected_story1_source_row')
  position = row['page'], tuple(box)
  if position in positions:
    raise ValueError('unexpected_story1_source_row')
  positions.add(position)
  seen.add(number)


def verify_story1_assessment(lock, coverage, raw_reports):
  if len(raw_reports) != len(STORY1_ASSESSMENTS):
    raise ValueError('incomplete_story1_assessment_chain')
  reports = [json.loads(raw) for raw in raw_reports]
  first = reports[0]
  locked = index(lock['files'], 'path')
  original = locked[first['source_path']]
  _check_locked_pdf(original, first, 'pdf_wordlist_candidate', lock['commit'])
  learning, review = first['companions']
  for companion, classification in ((learning, 'pdf_learning'), (review, 'pdf_review')):
    source = locked[companion['path']]
    _check_locked_pdf(source, companion, classification, lock['commit'])
    digest_value(companion['sha256'])
    if source['material_family'] != original['material_family'] or source['size'] != companion['bytes']:
      raise ValueError('unexpected_story1_assessment_source')
  identity_keys = ('source_path', 'source_sha256', 'git_blob_sha1', 'upstream_commit', 'extract_sha256')
  for key in ('source_sha256', 'extract_sha256'):
    digest_value(first[key])
  hashes, seen, positions, counts = [], set(), set(), collections.Counter()
  for raw, report in zip(raw_reports, reports, strict=True):
    rows = report['sample_decisions']
    if (report['format'] != 'wordbook.p3.pdf-semantic-sample.v1' or report['candidate_count'] != 100
        or report['release_allowed'] is not False or report['semantic_review'] != 'pending'
        or any(report[key] != first[key] for key in identity_keys)
        or (hashes and report.get('companion_learning') != learning)):
      raise ValueError('unexpected_story1_assessment_scope')
    if [report.get(key) for key in _PREVIOUS_FIELDS if key in report] != hashes:
      raise ValueError('broken_story1_assessment_chain')
    for row in rows:
      _check_row(row, seen, positions)
      counts[row['decision']] += 1
    if (report['sample_decision_count'] != len(rows)
        or report['remaining_candidates_unreviewed'] != 100 - len(seen)
        or (hashes and report.get('cumulative_decision_count') != len(seen))):
      raise ValueError('inconsistent_story1_batch_count')
    hashes.append(hashlib.sha256(raw).hexdigest())
  expected = dict(format='wordbook.p3.pdf-candidate-coverage.v1',
                  source_sha256=first['source_sha256'], extract_sha256=first['extract_sha256'],
                  candidate_count=100, unique_decisions=100, decisions=dict(counts), report_sha256=hashes,
                  original_raw_text_and_bbox_verified=True, meaning_scope_only=True,
                  pronunciation_review='pending', story_semantics='pending',
                  source_semantic_review='pending', release_allowed=False)
  if (seen != set(range(1, 101)) or counts != {'pass': 88, 'revision_proposed': 8, 'deferred': 4}
      or coverage != expected or coverage['release_allowed'] is not False
      or coverage['original_raw_text_and_bbox_verified'] is not True or coverage['meaning_scope_only'] is not True):
    raise ValueError('inconsistent_story1_coverage')
  return dict(scope='lexical_decisions_pending_application', candidates=len(seen),
              decision_counts=dict(counts), semantic_review='pending', release_allowed=False,
              report_sha256=dict(zip(STORY1_ASSESSMENTS, hashes, strict=True)))


def verify_story2_assessment(lock, coverage, raw_reports):
  references = [dict(path=f'docs/wordbooks/{path}', sha256=hashlib.sha256(raw).hexdigest())
                for path, raw in zip(STORY2_ASSESSMENTS, raw_reports, strict=True)]
  if (references != coverage['reports'] or coverage['format'] != 'wordbook.p3.pdf-semantic-coverage.v1'
      or coverage['release_allowed'] is not False or coverage['proposals_applied'] is not False
      or any(coverage[key] != 'pending' for key in ('semantic_review', 'pronunciation_review',
             'story_and_other_versions_review'))):
    raise ValueError('unexpected_story2_coverage_scope')
  locked = index(lock['files'], 'path')
  source = locked[coverage['source_path']]
  _check_locked_pdf(source, coverage, 'pdf_wordlist_candidate', lock['commit'], story='story2')
  digest_value(coverage['source_sha256'])
  digest_value(coverage['extract_sha256'])
  learning = json.loads(raw_reports[0])['companion_learning']
  companion = locked[learning['path']]
  _check_locked_pdf(companion, dict(learning, upstream_commit=lock['commit']), 'pdf_learning',
                    lock['commit'], story='story2')
  if source['material_family'] != companion['material_family'] or companion['size'] != learning['bytes']:
    raise ValueError('unexpected_story2_assessment_source')
  digest_value(learning['sha256'])
  seen, counts, pages = set(), collections.Counter(), collections.Counter()
  count = coverage['candidate_count']
  for i, raw in enumerate(raw_reports):
    report = json.loads(raw)
    prior = report.get('prior_reports', [])
    if 'prior_report' in report:
      prior = [dict(path=report['prior_report'], sha256=report['prior_report_sha256'])]
    prior = [dict(ref, path=ref['path'].replace('\\', '/')) for ref in prior]
    if (prior != references[:i] or report['candidate_count'] != count
        or report['format'] != 'wordbook.p3.pdf-semantic-sample.v1'
        or report['release_allowed'] is not False or report['revision_applied'] is not False
        or report['semantic_review'] not in ('partial', 'pending')
        or report['companion_learning'] != learning
        or any(report[key] != coverage[key] for key in ('source_path', 'git_blob_sha1', 'upstream_commit',
               'source_sha256', 'extract_sha256'))):
      raise ValueError('unexpected_story2_assessment_batch')
    rows = report['decisions']
    for row in rows:
      page, number = row['page'], row['extraction_row_index_zero_based']
      key = (page, number)
      if (type(number) is not int or number < 0 or key in seen or page not in range(1, 6)
          or row['original_candidate']['status'] != 'unreviewed'
          or hashlib.sha256(row['raw_text'].encode()).hexdigest() != row['raw_text_sha256']):
        raise ValueError('unexpected_story2_source_row')
      seen.add(key)
      counts[row['decision']] += 1
      pages[str(page)] += 1
    if len(rows) != report['sample_decision_count'] or count - len(seen) != report['remaining_candidates_unreviewed']:
      raise ValueError('inconsistent_story2_batch_count')
  if (len(seen) != count or count != 175 or pages != coverage['page_candidate_counts']
      or counts != {'pass': 149, 'deferred': 10, 'revision_proposed': 16}
      or counts != coverage['decision_counts'] or coverage['missing_candidate_decisions'] != 0
      or coverage['duplicate_row_identities'] != 0):
    raise ValueError('inconsistent_story2_coverage')
  return dict(scope='extracted_candidate_lexical_decisions', candidates=count,
              decision_counts=dict(counts), semantic_review='pending', release_allowed=False)


def verify_story2_readback(coverage, coverage_sha, readback):
  pages = readback['pages']
  if (readback['format'] != 'wordbook.p3.pdf-text-readback.v1'
      or readback['coverage_path'] != f'docs/wordbooks/{STORY2_COVERAGE}'
      or readback['coverage_sha256'] != coverage_sha or readback['release_allowed'] is not False
      or readback['semantic_review'] != 'pending'
      or any(readback[key] != coverage[key] for key in ('source_sha256', 'git_blob_sha1', 'extract_sha256'))
      or [page['page'] for page in pages] != list(range(1, 6))
      or any(page['matched_lemma_and_gloss_rows'] != coverage['page_candidate_counts'][str(page['page'])]
             for page in pages)
      or readback['matched_total'] != coverage['candidate_count']):
    raise ValueError('inconsistent_story2_readback')
  for page in pages:
    digest_value(page['direct_text_sha256'])
  return dict(scope='same_library_page_text_readback', pages=len(pages), matched=readback['matched_total'])
