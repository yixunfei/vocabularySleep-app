"""Build a source-addressed review ledger from the frozen P0 and P3 evidence."""
import collections
import hashlib
import json
import re
from pathlib import Path

from compare_pdf_sources import ledger_rows
from release_artifacts import BUNDLED, regular
from validation import digest_value, integer


LICENSE_LINK = 'https://creativecommons.org/licenses/by-nc-sa/4.0/'
NOTICE_FILES = ('README.md', 'README_zh.md', 'README_ja.md', 'README_es.md')
LOCAL_REVIEW = 'p3/local32_reviewed.json'
PDF_REVIEW = 'p3/pdf_correspondence_v5.json'
STORY18_ASSESSMENTS = (
  'p3/story18_semantic_sample.json',
  'p3/story18_page1_semantic_review.json',
  'p3/story18_page2_semantic_review.json',
  'p3/story18_middle_semantic_review.json',
  'p3/story18_page3_semantic_review.json',
  'p3/story18_finalrows_semantic_review.json',
)
WORD_IT_REVIEW = 'p3/upstream_word_it_supplement_reviewed.json'
COLLOCATION_REVIEW = 'p3/upstream_collocation_placeholders_reviewed.json'
PATTERN_REVIEW = 'p3/upstream_learner_patterns_reviewed.json'
CONTEXTUAL_REVIEW = 'p3/upstream_contextual_phrases_reviewed.json'
EDITORIAL_LF_BINDINGS = 'p3/editorial_lf_bindings.json'
HISTORICAL_INTEREST_REVIEW = 'p3/upstream_historical_interest_reviewed.json'
P3_HANDOFF = 'p3/independent_review_handoff_20261130.json'
P3_HANDOFF_REVIEW = 'p3/gre_side_20261123_reviewed.json'
P3_HANDOFF_BASELINE = 'p3/cambridge_3701_3900_reviewed.json'
PATTERN_REVIEWS = {
  PATTERN_REVIEW: 'learner_pattern_glosses.json',
  CONTEXTUAL_REVIEW: 'contextual_phrase_glosses.json',
  'p3/upstream_lexical_families_reviewed.json': 'lexical_family_glosses.json',
  'p3/upstream_music_phrase_reviewed.json': 'music_phrase_glosses.json',
  'p3/upstream_priority_witness_reviewed.json': 'priority_witness_glosses.json',
  'p3/upstream_frequent_source_phrases_reviewed.json': 'frequent_source_phrase_glosses.json',
  'p3/upstream_policy_phrases_reviewed.json': 'policy_phrase_glosses.json',
  'p3/upstream_acrobatics_reviewed.json': 'acrobatics_glosses.json',
  'p3/upstream_life_phrases_reviewed.json': 'life_phrase_glosses.json',
  'p3/upstream_integrity_phrases_reviewed.json': 'integrity_phrase_glosses.json',
  'p3/upstream_limits_phrases_reviewed.json': 'limits_phrase_glosses.json',
  'p3/upstream_school_2a_reviewed.json': 'school_2a_glosses.json',
  'p3/upstream_school5_past_reviewed.json': 'school5_past_glosses.json',
  'p3/upstream_school5_remaining_reviewed.json': 'school5_remaining_glosses.json',
  'p3/upstream_tree_planting_reviewed.json': 'tree_planting_glosses.json',
  'p3/upstream_action_phrases_reviewed.json': 'action_phrases_glosses.json',
  'p3/upstream_epidemic_book_reviewed.json': 'epidemic_terms_glosses.json',
  'p3/upstream_epidemic_followup_reviewed.json': 'epidemic_followup_glosses.json',
  'p3/upstream_social_terms_reviewed.json': 'social_terms_glosses.json',
  HISTORICAL_INTEREST_REVIEW: 'p3/historical_interest_glosses.json',
  'p3/upstream_common_public_terms_reviewed.json': 'common_public_terms_glosses.json',
  'p3/upstream_life_economy_reviewed.json': 'life_economy_glosses.json',
  'p3/upstream_ielts_speaking_reviewed.json': 'ielts_speaking_glosses.json',
  'p3/upstream_ielts_speaking_early_reviewed.json': 'ielts_speaking_early_glosses.json',
  'p3/upstream_ielts_media_reviewed.json': 'ielts_media_glosses.json',
  'p3/upstream_ielts_art_party_reviewed.json': 'ielts_art_party_glosses.json',
  'p3/upstream_ielts_heritage_reviewed.json': 'ielts_heritage_glosses.json',
  'p3/upstream_ielts_clothing_reviewed.json': 'ielts_clothing_glosses.json',
  'p3/upstream_ielts_activities_reviewed.json': 'ielts_activities_glosses.json',
  'p3/upstream_ielts_daily_reviewed.json': 'ielts_daily_glosses.json',
  'p3/upstream_crossbook_topics_reviewed.json': 'crossbook_topics_glosses.json',
  'p3/upstream_crossbook_resources_reviewed.json': 'crossbook_resources_glosses.json',
  'p3/upstream_crossbook_learning_reviewed.json': 'crossbook_learning_glosses.json',
  'p3/upstream_ielts_school_reviewed.json': 'ielts_school_glosses.json',
  'p3/upstream_crossbook_responsibility_reviewed.json': 'crossbook_responsibility_glosses.json',
  'p3/upstream_crossbook_policy2_reviewed.json': 'crossbook_policy2_glosses.json',
  'p3/upstream_crossbook_media_reviewed.json': 'crossbook_media_glosses.json',
  'p3/upstream_crossbook_living_reviewed.json': 'crossbook_living_glosses.json',
  'p3/upstream_ielts_activities2_reviewed.json': 'ielts_activities2_glosses.json',
  'p3/upstream_crossbook_expression_reviewed.json': 'crossbook_expression_glosses.json',
  'p3/upstream_crossbook_context_reviewed.json': 'crossbook_context_glosses.json',
  'p3/upstream_ielts_consumption_reviewed.json': 'ielts_consumption_glosses.json',
  'p3/upstream_crossbook_education_reviewed.json': 'crossbook_education_glosses.json',
  'p3/upstream_public_life_reviewed.json': 'public_life_glosses.json',
  'p3/upstream_ielts_learning_daily_reviewed.json': 'ielts_learning_daily_glosses.json',
  'p3/upstream_frequent_usage_reviewed.json': 'frequent_usage_glosses.json',
  'p3/upstream_primary_books_1a_2b_reviewed.json': 'primary_books_1a_2b_glosses.json',
  'p3/upstream_ielts_speaking_spatial_reviewed.json': 'ielts_speaking_spatial_glosses.json',
  'p3/upstream_ielts_festival_daily_reviewed.json': 'ielts_festival_daily_glosses.json',
  'p3/upstream_crossbook_education_finance_reviewed_v2.json': 'crossbook_education_finance_glosses.json',
  'p3/upstream_simple_phrases_reviewed.json': 'frequent_simple_phrases_glosses.json',
  'p3/ielts807_opening_reviewed.json': 'ielts807_opening_glosses.json',
  'p3/ielts807_161_365_reviewed.json': 'ielts807_161_365_glosses.json',
  'p3/ielts807_366_600_reviewed.json': 'ielts807_366_600_glosses.json',
  'p3/ielts807_601_850_reviewed.json': 'ielts807_601_850_glosses.json',
  'p3/ielts807_851_1100_reviewed.json': 'ielts807_851_1100_glosses.json',
  'p3/ielts807_1101_1350_reviewed.json': 'ielts807_1101_1350_glosses.json',
  'p3/ielts807_1351_1600_reviewed.json': 'ielts807_1351_1600_glosses.json',
  'p3/ielts807_1601_1850_reviewed.json': 'ielts807_1601_1850_glosses.json',
  'p3/ielts807_1851_2100_reviewed.json': 'ielts807_1851_2100_glosses.json',
  'p3/ielts807_2101_2350_reviewed.json': 'ielts807_2101_2350_glosses.json',
  'p3/ielts807_2351_2600_reviewed.json': 'ielts807_2351_2600_glosses.json',
  'p3/ielts807_2601_2850_reviewed.json': 'ielts807_2601_2850_glosses.json',
  'p3/ielts807_2851_3100_reviewed.json': 'ielts807_2851_3100_glosses.json',
  'p3/ielts807_3101_3350_reviewed.json': 'ielts807_3101_3350_glosses.json',
  'p3/ielts807_3351_3600_reviewed.json': 'ielts807_3351_3600_glosses.json',
  'p3/ielts807_3601_3850_reviewed.json': 'ielts807_3601_3850_glosses.json',
  'p3/ielts807_3851_4100_reviewed.json': 'ielts807_3851_4100_glosses.json',
  'p3/ielts807_4101_4350_reviewed.json': 'ielts807_4101_4350_glosses.json',
  'p3/ielts807_4351_end_reviewed.json': 'ielts807_4351_end_glosses.json',
  'p3/cambridge_1920_2100_reviewed.json': 'cambridge_1920_2100_glosses.json',
  'p3/cambridge_2101_2300_reviewed.json': 'cambridge_2101_2300_glosses.json',
  'p3/cambridge_2301_2500_reviewed.json': 'cambridge_2301_2500_glosses.json',
  'p3/cambridge_2501_2700_reviewed.json': 'cambridge_2501_2700_glosses.json',
  'p3/cambridge_2701_2900_reviewed.json': 'cambridge_2701_2900_glosses.json',
  'p3/cambridge_2901_3100_reviewed.json': 'cambridge_2901_3100_glosses.json',
  'p3/cambridge_3101_3300_reviewed.json': 'cambridge_3101_3300_glosses.json',
  'p3/cambridge_3301_3500_reviewed.json': 'cambridge_3301_3500_glosses.json',
  'p3/cambridge_3501_3700_reviewed.json': 'cambridge_3501_3700_glosses.json',
  'p3/cambridge_3701_3900_reviewed.json': 'cambridge_3701_3900_glosses.json',
}
PATTERN_ROW_WITNESSES = {
  'p3/upstream_music_phrase_reviewed.json': 'p3/upstream_music_phrase_rows.json',
  'p3/upstream_priority_witness_reviewed.json': 'p3/upstream_priority_witness_rows.json',
  'p3/upstream_frequent_source_phrases_reviewed.json': 'p3/upstream_frequent_source_phrases_rows.json',
  'p3/upstream_policy_phrases_reviewed.json': 'p3/upstream_policy_phrases_rows.json',
  'p3/upstream_acrobatics_reviewed.json': 'p3/upstream_acrobatics_rows.json',
  'p3/upstream_life_phrases_reviewed.json': 'p3/upstream_life_phrases_rows.json',
  'p3/upstream_integrity_phrases_reviewed.json': 'p3/upstream_integrity_phrases_rows.json',
  'p3/upstream_limits_phrases_reviewed.json': 'p3/upstream_limits_phrases_rows.json',
  'p3/upstream_school_2a_reviewed.json': 'p3/upstream_school_2a_rows.json',
  'p3/upstream_school5_past_reviewed.json': 'p3/upstream_school5_past_rows.json',
  'p3/upstream_school5_remaining_reviewed.json': 'p3/upstream_school5_remaining_rows.json',
  'p3/upstream_tree_planting_reviewed.json': 'p3/upstream_tree_planting_rows.json',
  'p3/upstream_action_phrases_reviewed.json': 'p3/upstream_action_phrases_rows.json',
  'p3/upstream_epidemic_book_reviewed.json': 'p3/upstream_epidemic_book_witnesses.json',
  'p3/upstream_epidemic_followup_reviewed.json': 'p3/upstream_epidemic_followup_witnesses.json',
  'p3/upstream_social_terms_reviewed.json': 'p3/upstream_social_terms_rows.json',
  HISTORICAL_INTEREST_REVIEW: 'p3/upstream_historical_interest_rows.json',
  'p3/upstream_common_public_terms_reviewed.json': 'p3/upstream_common_public_terms_rows.json',
  'p3/upstream_life_economy_reviewed.json': 'p3/upstream_life_economy_rows.json',
  'p3/upstream_ielts_speaking_reviewed.json': 'p3/upstream_ielts_speaking_rows.json',
  'p3/upstream_ielts_speaking_early_reviewed.json': 'p3/upstream_ielts_speaking_early_rows.json',
  'p3/upstream_ielts_media_reviewed.json': 'p3/upstream_ielts_media_rows.json',
  'p3/upstream_ielts_art_party_reviewed.json': 'p3/upstream_ielts_art_party_rows.json',
  'p3/upstream_ielts_heritage_reviewed.json': 'p3/upstream_ielts_heritage_rows.json',
  'p3/upstream_ielts_clothing_reviewed.json': 'p3/upstream_ielts_clothing_rows.json',
  'p3/upstream_ielts_activities_reviewed.json': 'p3/upstream_ielts_activities_rows.json',
  'p3/upstream_ielts_daily_reviewed.json': 'p3/upstream_ielts_daily_rows.json',
  'p3/upstream_crossbook_topics_reviewed.json': 'p3/upstream_crossbook_topics_rows.json',
  'p3/upstream_crossbook_resources_reviewed.json': 'p3/upstream_crossbook_resources_rows.json',
  'p3/upstream_crossbook_learning_reviewed.json': 'p3/upstream_crossbook_learning_rows.json',
  'p3/upstream_ielts_school_reviewed.json': 'p3/upstream_ielts_school_rows.json',
  'p3/upstream_crossbook_responsibility_reviewed.json': 'p3/upstream_crossbook_responsibility_rows.json',
  'p3/upstream_crossbook_policy2_reviewed.json': 'p3/upstream_crossbook_policy2_rows.json',
  'p3/upstream_crossbook_media_reviewed.json': 'p3/upstream_crossbook_media_rows.json',
  'p3/upstream_crossbook_living_reviewed.json': 'p3/upstream_crossbook_living_rows.json',
  'p3/upstream_ielts_activities2_reviewed.json': 'p3/upstream_ielts_activities2_rows.json',
  'p3/upstream_crossbook_expression_reviewed.json': 'p3/upstream_crossbook_expression_rows.json',
  'p3/upstream_crossbook_context_reviewed.json': 'p3/upstream_crossbook_context_rows.json',
  'p3/upstream_ielts_consumption_reviewed.json': 'p3/upstream_ielts_consumption_rows.json',
  'p3/upstream_crossbook_education_reviewed.json': 'p3/upstream_crossbook_education_rows.json',
  'p3/upstream_public_life_reviewed.json': 'p3/upstream_public_life_rows.json',
  'p3/upstream_ielts_learning_daily_reviewed.json': 'p3/upstream_ielts_learning_daily_rows.json',
  'p3/upstream_frequent_usage_reviewed.json': 'p3/upstream_frequent_usage_rows.json',
  'p3/upstream_primary_books_1a_2b_reviewed.json': 'p3/upstream_primary_books_1a_2b_row_witnesses.json',
  'p3/upstream_ielts_speaking_spatial_reviewed.json': 'p3/upstream_ielts_speaking_spatial_row_witnesses.json',
  'p3/upstream_ielts_festival_daily_reviewed.json': 'p3/upstream_ielts_festival_daily_row_witnesses.json',
  'p3/upstream_crossbook_education_finance_reviewed_v2.json': 'p3/upstream_crossbook_education_finance_row_witnesses_v2.json',
  'p3/upstream_simple_phrases_reviewed.json': 'p3/upstream_simple_phrases_row_witnesses.json',
  'p3/ielts807_opening_reviewed.json': 'p3/ielts807_opening_row_witnesses.json',
  'p3/ielts807_161_365_reviewed.json': 'p3/ielts807_161_365_row_witnesses.json',
  'p3/ielts807_366_600_reviewed.json': 'p3/ielts807_366_600_row_witnesses.json',
  'p3/ielts807_601_850_reviewed.json': 'p3/ielts807_601_850_row_witnesses.json',
  'p3/ielts807_851_1100_reviewed.json': 'p3/ielts807_851_1100_row_witnesses.json',
  'p3/ielts807_1101_1350_reviewed.json': 'p3/ielts807_1101_1350_row_witnesses.json',
  'p3/ielts807_1351_1600_reviewed.json': 'p3/ielts807_1351_1600_row_witnesses.json',
  'p3/ielts807_1601_1850_reviewed.json': 'p3/ielts807_1601_1850_row_witnesses.json',
  'p3/ielts807_1851_2100_reviewed.json': 'p3/ielts807_1851_2100_row_witnesses.json',
  'p3/ielts807_2101_2350_reviewed.json': 'p3/ielts807_2101_2350_row_witnesses.json',
  'p3/ielts807_2351_2600_reviewed.json': 'p3/ielts807_2351_2600_row_witnesses.json',
  'p3/ielts807_2601_2850_reviewed.json': 'p3/ielts807_2601_2850_row_witnesses.json',
  'p3/ielts807_2851_3100_reviewed.json': 'p3/ielts807_2851_3100_row_witnesses.json',
  'p3/ielts807_3101_3350_reviewed.json': 'p3/ielts807_3101_3350_row_witnesses.json',
  'p3/ielts807_3351_3600_reviewed.json': 'p3/ielts807_3351_3600_row_witnesses.json',
  'p3/ielts807_3601_3850_reviewed.json': 'p3/ielts807_3601_3850_row_witnesses.json',
  'p3/ielts807_3851_4100_reviewed.json': 'p3/ielts807_3851_4100_row_witnesses.json',
  'p3/ielts807_4101_4350_reviewed.json': 'p3/ielts807_4101_4350_row_witnesses.json',
  'p3/ielts807_4351_end_reviewed.json': 'p3/ielts807_4351_end_row_witnesses.json',
  'p3/cambridge_1920_2100_reviewed.json': 'p3/cambridge_1920_2100_row_witnesses.json',
  'p3/cambridge_2101_2300_reviewed.json': 'p3/cambridge_2101_2300_row_witnesses.json',
  'p3/cambridge_2301_2500_reviewed.json': 'p3/cambridge_2301_2500_row_witnesses.json',
  'p3/cambridge_2501_2700_reviewed.json': 'p3/cambridge_2501_2700_row_witnesses.json',
  'p3/cambridge_2701_2900_reviewed.json': 'p3/cambridge_2701_2900_row_witnesses.json',
  'p3/cambridge_2901_3100_reviewed.json': 'p3/cambridge_2901_3100_row_witnesses.json',
  'p3/cambridge_3101_3300_reviewed.json': 'p3/cambridge_3101_3300_row_witnesses.json',
  'p3/cambridge_3301_3500_reviewed.json': 'p3/cambridge_3301_3500_row_witnesses.json',
  'p3/cambridge_3501_3700_reviewed.json': 'p3/cambridge_3501_3700_row_witnesses.json',
  'p3/cambridge_3701_3900_reviewed.json': 'p3/cambridge_3701_3900_row_witnesses.json',
}
STRUCTURED_EVIDENCE = (
  'p3/upstream_gloss_reviewed.json',
  'p3/upstream_semantic_reviewed.json',
  'p3/upstream_gap_reviewed.json',
  'p3/upstream_placeholder_phrases_reviewed.json',
  'p3/upstream_placeholder_context_reviewed.json',
  'p3/upstream_accented_placeholders_reviewed.json',
  WORD_IT_REVIEW,
  COLLOCATION_REVIEW,
  *PATTERN_REVIEWS,
  P3_HANDOFF,
)


def load(path):
  return json.loads(path.read_bytes())


def index(rows, key):
  indexed = {row[key]: row for row in rows}
  if len(rows) != len(indexed):
    raise ValueError(f'duplicate_source_identity: {key}')
  return indexed


def read_notices(directory, locked, commit):
  notices = []
  for name in NOTICE_FILES:
    target = directory / name
    if regular(target).st_size != locked[name]['size']:
      raise ValueError(f'notice_size_mismatch: {name}')
    data = target.read_bytes()
    blob = hashlib.sha1(f'blob {len(data)}\0'.encode() + data).hexdigest()
    if blob != locked[name]['sha'] or LICENSE_LINK not in data.decode('utf-8'):
      raise ValueError(f'notice_evidence_mismatch: {name}')
    notices.append({
      'path': name, 'git_blob_sha1': blob, 'sha256': hashlib.sha256(data).hexdigest(),
      'url': f'https://raw.githubusercontent.com/lilinji/English/{commit}/{name}',
    })
  return {
    'repository_claim': 'CC-BY-NC-SA-4.0',
    'license_url': LICENSE_LINK,
    'rights_scope': 'individual_source_and_intended_use_unresolved',
    'notices': notices,
  }


def verified_pdf_rows(lock, comparison, notes):
  if (comparison['commit'] != lock['commit'] or notes['commit'] != lock['commit']
      or comparison['release_allowed'] is not False or notes['release_allowed'] is not False):
    raise ValueError('pdf_review_scope_mismatch')
  rows = {}
  for classification, report in (
      ('pdf_wordlist_candidate', comparison['files']),
      ('pdf_needs_review', comparison['unclassified_pdf_survey']),
  ):
    expected = {item['path']: item['sha'] for item in lock['files']
                if item['classification'] == classification}
    observed = index(report, 'path')
    if expected != {path: row['git_blob_sha1'] for path, row in observed.items()}:
      raise ValueError('pdf_review_locked_sources_mismatch')
    for path, row in observed.items():
      if 'duplicate_wordlist_of' not in row: continue
      original = observed.get(row['duplicate_wordlist_of'])
      if (classification != 'pdf_wordlist_candidate' or original is None
          or path == original['path'] or 'duplicate_wordlist_of' in original
          or (row['pages'],row['candidate_rows']) != (original['pages'],original['candidate_rows'])):
        raise ValueError('invalid_pdf_wordlist_duplicate')
    rows.update(observed)
  mixed = rows[notes['path']]
  if (mixed['sha256'] != notes['sha256'] or mixed['git_blob_sha1'] != notes['git_blob_sha1']
      or mixed['pages'] != notes['pages']):
    raise ValueError('pdf_notes_evidence_mismatch')
  annotation = comparison['supporting_annotations']
  locked_learning = {row['path']:row['sha'] for row in lock['files'] if row['classification']=='pdf_learning'}
  if (annotation['git_blob_sha1'] != locked_learning.get(annotation['path'])
      or annotation['release_allowed'] is not False or annotation['semantic_review'] != 'pending'):
    raise ValueError('pdf_annotation_source_mismatch')
  digest_value(annotation['sha256'])
  integer(annotation['candidate_rows'],1)
  rows[annotation['path']] = annotation
  return rows


def upstream_rows(lock, structured, pdfs, notes, supplement=None):
  for source in lock['files']:
    path = source['path']
    classification = source['classification']
    row = {
      'scope': 'locked_upstream', 'path': path, 'git_blob_sha1': source['sha'],
      'bytes': source['size'], 'classification': classification,
      'rights': 'blocked_source_scope_unverified', 'release_allowed': False,
    }
    if source['commit'] != lock['commit'] or source['license_status'] != 'unresolved_no_redistribution':
      raise ValueError(f'locked_source_review_mismatch: {path}')
    if path in structured:
      entry = structured[path]
      if (entry['status'] not in ('structure_complete', 'quarantined')
          or entry['source_unchanged'] is not True or entry['semantic_review'] != 'pending'):
        raise ValueError(f'structured_review_mismatch: {path}')
      row.update(quality=entry['status'], sha256=entry['sha256'],
                 semantic_review=entry['semantic_review'], reasons=entry['reasons'])
      if supplement is not None and path == supplement['path']:
        row['editorial_supplement'] = review_empty_gloss_supplement(entry, supplement)
    elif path in pdfs:
      pdf = pdfs[path]
      if path == notes['path']:
        row.update(quality='lexical_sections_pending_semantics', sha256=notes['sha256'],
                   candidate_count=notes['candidate_count'])
      elif classification == 'pdf_wordlist_candidate':
        row.update(quality='wordlist_candidates_pending_semantics', sha256=pdf['source_sha256'],
                   candidate_count=pdf['candidate_rows'])
        if 'duplicate_wordlist_of' in pdf:
          row.update(quality='duplicate_wordlist_pending_source_review',
                     duplicate_wordlist_of=pdf['duplicate_wordlist_of'])
      elif classification == 'pdf_learning':
        row.update(quality='story_annotations_pending_semantics', sha256=pdf['sha256'],
                   candidate_count=pdf['candidate_rows'])
      elif pdf['status'] == 'catalog_only':
        row.update(quality='catalog_only', sha256=pdf['sha256'])
      else:
        raise ValueError(f'unknown_pdf_disposition: {path}')
    else:
      row.update(quality='associated_material_inventory_only')
    yield row


def review_empty_gloss_supplement(entry, source):
  declared = source['supplemental_entries']
  integer(declared, 1)
  digest_value(source['package_manifest_sha256'])
  if (entry['status'] != 'structure_complete' or entry['previous_status'] != 'quarantined'
      or source['original_status'] != 'quarantined' or source['source_unchanged'] is not True
      or entry['sha256'] != source['sha256'] or entry['entries'] != entry['items']
      or entry['entries'] != declared + 1 or source['original_empty_glosses'] != declared
      or source['original_edition_glosses_restored'] != 0):
    raise ValueError('unverified_editorial_supplement')
  return {'scope': 'independent_glosses', 'original_status': source['original_status'],
          'glosses': declared, 'original_edition_glosses_restored': 0,
          'package_manifest_sha256': source['package_manifest_sha256']}


def local_rows(inventory, correspondence, quality, reviewed=()):
  originals = index(correspondence, 'book_filename')
  revised = index(quality['books'], 'book')
  candidates = index(reviewed, 'book')
  if originals.keys() != revised.keys() or not len(revised) == quality['expected'] == quality['processed']:
    raise ValueError('local_review_book_scope_mismatch')
  corrected = {row['corrected']['path']: name for name, row in originals.items()}
  if set(corrected) != {path for path, row in inventory.items() if row['role'] == 'corrected'}:
    raise ValueError('local_review_inventory_scope_mismatch')
  if candidates.keys() - revised.keys():
    raise ValueError('local_candidate_scope_mismatch')
  for path, record in inventory.items():
    if record['release'] != 'blocked_unreviewed':
      raise ValueError(f'local_review_release_mismatch: {path}')
    row = {
      'scope': 'local_inventory', 'path': path, 'sha256': record['sha256'],
      'bytes': record['bytes'], 'classification': record['role'],
      'rights': 'blocked_source_scope_unverified', 'release_allowed': False,
      'quality': 'historically_bundled' if path == BUNDLED else 'inventory_only',
    }
    if path in corrected:
      name = corrected[path]
      book = revised[name]
      if (record['sha256'] != book['sha256'] or record['sha256'] != originals[name]['corrected']['sha256']
          or book['original_status'] != originals[name]['local_original_status']
          or book['release_allowed'] is not False or book['source_unchanged'] is not True):
        raise ValueError(f'local_review_fingerprint_mismatch: {path}')
      row.update(quality='structure_complete' if book['complete_structure'] else 'quarantined',
                 semantic_review=book['semantic_review'], original_status=book['original_status'])
      if name in candidates:
        candidate = candidates[name]
        if (candidate['original_sha256'] != book['sha256'] or
            candidate['release_allowed'] is not False or
            candidate['semantic_review'] != 'pending' or candidate['complete_structure'] is not True):
          raise ValueError(f'local_candidate_fingerprint_mismatch: {path}')
        for field in ('reviewed_sha256', 'row_review_sha256', 'package_manifest_sha256'):
          digest_value(candidate[field])
        integer(candidate['entries'], 1)
        integer(candidate['items'], candidate['entries'])
        row['reviewed_candidate'] = {
          'quality': 'structure_complete',
          'release_allowed': False,
          'sha256': candidate['reviewed_sha256'],
          'package_manifest_sha256': candidate['package_manifest_sha256'],
          'row_review_sha256': candidate['row_review_sha256'],
        }
    yield row


def structured_evidence(docs, commit, governance_hash):
  for path in STRUCTURED_EVIDENCE:
    if not (docs/path).is_file(): continue
    report = load(docs/path)
    if (report['release_allowed'] is False and report['upstream_commit'] == commit
        and governance_hash == report['ledger_after']['sha256']):
      return path, report['ledger_after']['status_counts']
  raise ValueError('unrecognized_structured_governance')


def verify_review_handoff(docs, lock, structured):
  handoff = load(docs/P3_HANDOFF)
  prior = load(docs/P3_HANDOFF_BASELINE)
  raw = (docs/P3_HANDOFF_REVIEW).read_bytes()
  independent = json.loads(raw)
  before, after, removed = (handoff[key] for key in ('previous_pending', 'remaining_single_wu', 'removed'))
  if (handoff['format'] != 'wordbook.p3.review-handoff.v1'
      or handoff['release_allowed'] is not False or handoff['draft_applied'] is not False
      or handoff['semantic_review'] != independent['semantic_review'] or handoff['semantic_review'] != 'pending'
      or handoff['upstream_commit'] != independent['upstream_commit'] or handoff['upstream_commit'] != lock['commit']
      or independent['release_allowed'] is not False
      or not re.fullmatch(r'[0-9a-f]{40}', handoff['independent_commit'])
      or handoff['independent_report_sha256'] != hashlib.sha256(raw).hexdigest()
      or handoff['ledger_after'] != independent['ledger_after']
      or handoff['ledger_before']['sha256'] != prior['ledger_after']['sha256']
      or before != prior['remaining_single_wu'] or after != independent['remaining_single_wu']
      or any(before[key]-after[key] != removed[key] or removed[key] <= 0 for key in ('entries', 'rows'))
      or not 0 < removed['sources'] <= before['sources'] <= len(structured)
      or handoff['previous_queue_sha256'] == handoff['current_queue_sha256']
      or not isinstance(handoff['witnesses'], int) or handoff['witnesses'] <= 0
      or any(handoff['ledger_after'][key] != sum(row[key] for row in structured.values())
             for key in ('entries', 'items'))):
    raise ValueError('unverified_p3_handoff')
  for key in ('previous_queue_sha256', 'current_queue_sha256', 'witness_index_sha256',
              'ordered_items_inventory_sha256'):
    digest_value(handoff[key])


def verify_pattern_corrections(corrections, previous, structured, editorial):
  if (hashlib.sha256(editorial).hexdigest() != corrections['editorial_sha256']
      or json.loads(editorial)['terms'] != corrections['terms']):
    raise ValueError('learner_pattern_editorial_digest_mismatch')
  prior, current = previous['ledger_after'], corrections['ledger_after']
  reviewed = index(corrections['sources'], 'source_path')
  summary, previous_summary = (report['remaining_single_wu'] for report in (corrections, previous))
  if (corrections['format'] != 'wordbook.p3.learner-pattern-placeholder-review.v1'
      or corrections['ledger_before']['sha256'] != prior['sha256']
      or corrections['upstream_commit'] != previous['upstream_commit']
      or corrections['release_allowed'] is not False or corrections['semantic_review'] != 'pending'
      or corrections['reproducible_packages'] is not True or corrections['reproducible_stages'] is not True
      or any(current[key] != prior[key] for key in ('entries', 'items', 'status_counts'))
      or len(reviewed) + corrections['preserved_other_sources'] != len(structured)
      or not (0 < corrections['revised_entry_count'] == sum(row['revised_entries'] for row in reviewed.values())
              == previous_summary['entries'] - summary['entries'])
      or not (0 < corrections['reviewed_row_count'] == sum(row['reviewed_rows'] for row in reviewed.values())
              == previous_summary['rows'] - summary['rows'])
      or reviewed.keys() - structured.keys()):
    raise ValueError('unverified_learner_pattern_corrections')
  for path, row in reviewed.items():
    source = structured[path]
    if (row['source_sha256'], row['git_blob_sha1']) != (source['sha256'], source['git_blob_sha1']):
      raise ValueError('unverified_learner_pattern_source')
    digest_value(row['package_manifest_sha256'])
    digest_value(row['stage_manifest_sha256'])


def archived_editorial_from_lf(binding, historical_review, editorial_lf):
  report = json.loads(historical_review)
  lines = editorial_lf.split(b'\n')
  positions = binding['archived_crlf_lines']
  if (b'\r' in editorial_lf or not positions
      or any(type(number) is not int or not 1 <= number < len(lines) for number in positions)
      or len(set(positions)) != len(positions)
      or hashlib.sha256(editorial_lf).hexdigest() != binding['editorial_lf_sha256']
      or hashlib.sha256(historical_review).hexdigest() != binding['review_sha256']
      or report['editorial_sha256'] != binding['archived_editorial_sha256']):
    raise ValueError('editorial_lf_binding_mismatch')
  archived_lines = set(positions)
  archived = b''.join(
      line + (b'\r\n' if number in archived_lines else b'\n')
      for number, line in enumerate(lines[:-1], 1)) + lines[-1]
  if hashlib.sha256(archived).hexdigest() != binding['archived_editorial_sha256']:
    raise ValueError('editorial_archived_bytes_mismatch')
  return archived


def read_editorial_lf_bindings(docs):
  evidence = load(docs/EDITORIAL_LF_BINDINGS)
  if evidence['format'] != 'wordbook.p3.editorial-lf-bindings.v1':
    raise ValueError('unexpected_editorial_lf_binding_format')
  bindings = index(evidence['records'], 'review')
  if not bindings or any(PATTERN_REVIEWS.get(path) != row['editorial']
                         for path, row in bindings.items()):
    raise ValueError('unexpected_editorial_lf_binding_scope')
  return bindings


def verify_pattern_row_witnesses(corrections, previous, raw_witnesses):
  if hashlib.sha256(raw_witnesses).hexdigest() != corrections['row_witnesses_sha256']:
    raise ValueError('pattern_row_witness_digest_mismatch')
  witnesses = json.loads(raw_witnesses)
  rows = witnesses['rows']
  reviewed = index(corrections['sources'], 'source_path')
  prior_counts = previous['remaining_single_wu']
  by_source = collections.defaultdict(list)
  for row in rows:
    source = reviewed.get(row['path'])
    if (source is None or row['source_sha256'] != source['source_sha256']
        or row['lemma'] not in corrections['terms']):
      raise ValueError('unverified_pattern_row_witness')
    digest_value(row['before_revision'])
    digest_value(row['raw_sha256'])
    by_source[row['path']].append(row)
  if (witnesses['prior_ledger_sha256'] != previous['ledger_after']['sha256']
      or (witnesses['previous_entries'], witnesses['previous_rows']) != (prior_counts['entries'], prior_counts['rows'])
      or len({(row['path'], row['location']) for row in rows}) != len(rows)
      or set(by_source) != set(reviewed)
      or any(len(group) != reviewed[path]['reviewed_rows']
             or len({row['entry_id'] for row in group}) != reviewed[path]['revised_entries']
             for path, group in by_source.items())):
    raise ValueError('unverified_pattern_row_witness')
  digest_value(witnesses['queue_sha256'])


def verify_historical_interest_reconciliation(proof, before, after, corrections):
  source = index(corrections['sources'], 'source_path')[proof['source_path']]
  ordinary, original = proof['before_witness_lemma'], proof['after_witness_lemma']
  if (proof['format'] != 'wordbook.p3.raw-lemma-reconciliation.v1'
      or proof['release_allowed'] is not False or proof['profile_unchanged'] is not True
      or hashlib.sha256(before).hexdigest() != proof['pre_witness_sha256']
      or hashlib.sha256(after).hexdigest() != proof['post_witness_sha256']
      or after == before or original == ordinary or original.replace('\u00a0', ' ') != ordinary
      or original != proof['raw_values'][0]
      or corrections['terms'].get(ordinary) != corrections['terms'].get(original)
      or corrections['terms'].get(original) is None
      or any(source[key] != proof[key] for key in ('source_sha256', 'git_blob_sha1'))):
    raise ValueError('unverified_historical_interest_reconciliation')
  witnesses = json.loads(before)
  matching = [row for row in witnesses['rows']
              if (row['path'], row['location']) == (proof['source_path'], proof['location'])]
  if (len(matching) != 1 or matching[0]['lemma'] != ordinary
      or any(matching[0][key] != proof[key] for key in
             ('entry_id', 'item_id', 'before_revision', 'source_sha256'))):
    raise ValueError('unverified_historical_interest_source_row')
  matching[0]['lemma'] = original
  if witnesses != json.loads(after):
    raise ValueError('unverified_historical_interest_witness_changes')


def verify_story18_assessment(lock, raw_reports):
  reports = [json.loads(blob) for blob in raw_reports]
  initial = reports[0]
  original = index(lock['files'], 'path')[initial['source_path']]
  identity = tuple(initial[key] for key in ('source_path', 'source_sha256', 'git_blob_sha1', 'upstream_commit'))
  if (original['classification'] != 'pdf_wordlist_candidate'
      or original['sha'] != initial['git_blob_sha1'] or lock['commit'] != initial['upstream_commit']
      or initial['candidate_count'] != 99 or initial['unextracted_row_65'] != 'deferred'):
    raise ValueError('unexpected_story18_assessment_source')
  digest_value(initial['source_sha256'])
  previous = []
  decisions = {}
  positions = set()
  for report, raw in zip(reports, raw_reports, strict=True):
    first = not previous
    status = report['source_semantic_review' if first else 'semantic_review']
    if (report['format'] != 'wordbook.p3.pdf-semantic-sample.v1'
        or report['release_allowed'] is not False or status != 'pending'
        or tuple(report[key] for key in ('source_path', 'source_sha256', 'git_blob_sha1', 'upstream_commit'))
           != identity):
      raise ValueError('unexpected_story18_assessment_scope')
    rows = report['sample_decisions' if first else 'rows']
    if not first:
      chain = report['previous_report_sha256']
      if isinstance(chain, str):
        chain = [chain]
      if (chain != previous or report['total_extracted_candidates'] != 99
          or report['previously_reviewed_candidates'] != len(decisions)
          or report['this_batch_candidates'] != len(rows)):
        raise ValueError('broken_story18_assessment_chain')
    for row in rows:
      text = row['raw_text']
      marker = re.match(r'^\|\s*(\d+)\s*\|', text)
      position = row['page'], row['line']
      original_candidate = row['original_candidate']
      if (marker is None or position in positions or min(position) < 1 or len(row['bbox']) != 4
          or hashlib.sha256(text.encode()).hexdigest() != row['raw_text_sha256' if first else 'raw_sha256']):
        raise ValueError('unexpected_story18_source_row')
      positions.add(position)
      number = int(marker[1])
      if original_candidate is None:
        if not first or number != 65 or row['decision'] != 'deferred':
          raise ValueError('unexpected_story18_source_row')
        continue
      if (number in decisions or number != original_candidate['source_number']
          or original_candidate['status'] != 'unreviewed' or (not first and row['source_number'] != number)):
        raise ValueError('unexpected_story18_source_row')
      decisions[number] = row['decision']
    remaining = report['remaining_candidates_unreviewed' if first else 'remaining_unreviewed_candidates']
    if remaining != 99 - len(decisions):
      raise ValueError('inconsistent_story18_assessment_count')
    previous.append(hashlib.sha256(raw).hexdigest())
  counts = collections.Counter(decisions.values())
  if (len(positions) != 100 or set(decisions) != set(range(1, 101)) - {65}
      or counts != {'pass': 91, 'revision_proposed': 3, 'deferred': 5}):
    raise ValueError('inconsistent_story18_assessment_count')
  return dict(scope='lexical_decisions_pending_application', candidates=len(decisions),
              decision_counts=dict(counts), unresolved_source_rows=[65], semantic_review='pending',
              report_sha256=dict(zip(STORY18_ASSESSMENTS, previous, strict=True)))


def review_sources(docs, notice_dir, governance_path):
  lock = load(docs/'p0_p2/upstream.lock.json')
  locked = index(lock['files'], 'path')
  disclosure = read_notices(notice_dir, locked, lock['commit'])
  governance_bytes = governance_path.read_bytes()
  governance_hash = hashlib.sha256(governance_bytes).hexdigest()
  evidence, counts = structured_evidence(docs, lock['commit'], governance_hash)
  structured = index(list(ledger_rows(json.loads(governance_bytes), lock, 'structured')), 'path')
  if collections.Counter(row['status'] for row in structured.values()) != counts:
    raise ValueError('structured_governance_count_mismatch')
  lineage = evidence
  if evidence == P3_HANDOFF:
    verify_review_handoff(docs, lock, structured)
    lineage = P3_HANDOFF_BASELINE
  supplement = None
  if lineage in (WORD_IT_REVIEW, COLLOCATION_REVIEW, *PATTERN_REVIEWS):
    report = load(docs/WORD_IT_REVIEW)
    supplement = report['source']
    if report['format'] != 'wordbook.p3.word-it-supplement.v1' or supplement['path'] not in structured:
      raise ValueError('unverified_editorial_supplement')
    if lineage in (COLLOCATION_REVIEW, *PATTERN_REVIEWS):
      corrections = load(docs/COLLOCATION_REVIEW)
      prior = report['ledger_after']
      counts_unchanged = all(corrections['ledger_after'][key] == prior[key]
                             for key in ('entries', 'items', 'status_counts'))
      if (corrections['format'] != 'wordbook.p3.collocation-placeholder-review.v1'
          or corrections['ledger_before']['sha256'] != prior['sha256'] or not counts_unchanged
          or corrections['semantic_review'] != 'pending' or corrections['reproducible_packages'] is not True):
        raise ValueError('unverified_collocation_corrections')
      if lineage in PATTERN_REVIEWS:
        bindings = read_editorial_lf_bindings(docs)
        for path, editorial in PATTERN_REVIEWS.items():
          reviewed_bytes = (docs/path).read_bytes()
          followup = json.loads(reviewed_bytes)
          editorial_path = docs/editorial if path == HISTORICAL_INTEREST_REVIEW else Path(__file__).with_name(editorial)
          raw_editorial = editorial_path.read_bytes()
          if path in bindings:
            raw_editorial = archived_editorial_from_lf(bindings[path], reviewed_bytes, raw_editorial)
          verify_pattern_corrections(followup, corrections, structured, raw_editorial)
          if path in PATTERN_ROW_WITNESSES:
            witnesses = (docs/PATTERN_ROW_WITNESSES[path]).read_bytes()
            verify_pattern_row_witnesses(followup, corrections, witnesses)
            if path == HISTORICAL_INTEREST_REVIEW:
              verify_historical_interest_reconciliation(
                  load(docs/'p3/upstream_historical_interest_reconciliation.json'),
                  (docs/'p3/upstream_historical_interest_rows_pre.json').read_bytes(),
                  witnesses, followup)
          if lineage == path:
            break
          corrections = followup
  notes = load(docs/'p3/pdf_notes_v1.json')['audit']
  pdfs = verified_pdf_rows(lock, load(docs/PDF_REVIEW), notes)
  inventory = index(load(docs/'p0_p2/local_sources.json'), 'path')
  sources = list(upstream_rows(lock, structured, pdfs, notes, supplement))
  local_path = docs/'p3/local32_structure.json'
  local_raw = local_path.read_bytes()
  local = load(docs/LOCAL_REVIEW)
  if (local['format'] != 'wordbook.local32-reviewed.v1' or local['release_allowed'] is not False or
      local['historical_ledger_sha256'] != hashlib.sha256(local_raw).hexdigest()):
    raise ValueError('local_candidate_ledger_mismatch')
  sources.extend(local_rows(inventory, load(docs/'p0_p2/book_correspondence.json'),
                            json.loads(local_raw), local['reviewed_books']))
  return sources, disclosure, inventory[BUNDLED], governance_hash, evidence
