import hashlib
import json
import pathlib
import sys
import tempfile
import unittest
import warnings
import zipfile
from copy import deepcopy

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))

from release_50k_performance import (
    verify_home_ready_reference, verify_profile_repeat_reference, verify_question_types_layout_comparison,
    verify_question_types_reference,
)
from release_artifacts import APK_ASSETS, BUNDLED, WINDOWS_ASSETS
from release_artifacts import android_artifact, compare_artifact, windows_artifact
from release_current_evidence import verify_arm64_build
from release_local_editorial import verify_local_editorial
from release_local_japanese import verify_japanese_aiko
from release_pdf_review import (
    NOTES_ASSESSMENTS, STORY1_ASSESSMENTS, STORY1_COVERAGE, STORY2_ASSESSMENTS, STORY2_COVERAGE, STORY2_READBACK,
    verify_notes_headwords, verify_story1_assessment, verify_story2_assessment, verify_story2_readback,
)
from release_runtime_evidence import (
    verify_android_backup_roundtrip_reference, verify_android_local_media_reference, verify_catalog_reader_churn_reference,
    verify_full_system_restore_comparison, verify_full_system_restore_reference, verify_portable_transfer_reference,
    verify_selection_process_reference, verify_staged_restore_comparison,
)
from release_sources import (
    COLLOCATION_REVIEW, LICENSE_LINK, NOTICE_FILES, PATTERN_REVIEW, PATTERN_REVIEWS,
    PATTERN_ROW_WITNESSES, STORY18_ASSESSMENTS, archived_editorial_from_lf,
    local_rows, read_editorial_lf_bindings, read_notices,
    verify_historical_interest_reconciliation, verify_pattern_corrections,
    verify_pattern_row_witnesses, verify_story18_assessment,
)
from review_release import (
    artifact_review, review, verify_android_acceptance_reference, verify_android_large_media_reference,
    verify_android_rollback_reference,
    verify_android_directory_picker_reference,
    verify_collocation_directory_reference, verify_android_directory_interruption_reference,
    verify_full_directory_backup_reference,
    verify_directory_restore_reference,
    verify_directory_interruption_reference, verify_directory_update_reference,
    verify_native_package_media_reference,
    tracked_json_sha256, verify_projected_50k_reference, verify_real50k_migration_reference,
    verify_android_filesystem_full_reference, verify_sqlite_capacity_reference,
)


WORD_BOOK_EVIDENCE = pathlib.Path(__file__).resolve().parents[3] / 'docs/wordbooks'
MIGRATION_EVIDENCE = WORD_BOOK_EVIDENCE / 'migration_v2'


requires_archive = unittest.skipUnless(
  WORD_BOOK_EVIDENCE.is_dir(), 'local wordbook review archive unavailable'
)


class ReleaseReviewTests(unittest.TestCase):
  @requires_archive
  def test_v3_backup_binds_restored_and_safety_media(self):
    root = WORD_BOOK_EVIDENCE/'runtime_v2'
    proof = json.loads((root/'android-backup-local-media-v3-evidence.json').read_bytes())
    prior = json.loads((root/'android-backup-writer-evidence.json').read_bytes())
    self.assertEqual(verify_android_local_media_reference(proof, prior)['local_attachments'], 4)
    attachment = proof['reopened']['localMedia']['files']['sample.webp']['sha256']
    safe = proof['confirmed']['safety']
    proof['archiveSha256'][f'{safe}/content/media/{attachment}'] = '1'*64
    with self.assertRaisesRegex(ValueError, 'unexpected_android_v3_backup_payload'):
      verify_android_local_media_reference(proof, prior)

  @requires_archive
  def test_arm64_build_does_not_satisfy_device_gate(self):
    path = WORD_BOOK_EVIDENCE/'runtime_v2/android_physical_preparation_20261121/arm64-rebuild-20261201.json'
    data = json.loads(path.read_bytes())
    self.assertFalse(verify_arm64_build(data)['physical_android_device_tested'])
    data['physicalAndroidDeviceTested'] = True
    with self.assertRaisesRegex(ValueError, 'unexpected_current_arm64_build'):
      verify_arm64_build(data)

  @requires_archive
  def test_notes_headwords_bind_original_rows_and_remain_pending(self):
    docs = WORD_BOOK_EVIDENCE
    lock = json.loads((docs/'p0_p2/upstream.lock.json').read_bytes())
    audit = json.loads((docs/'p3/pdf_notes_v1.json').read_bytes())['audit']
    reports = {path: (docs/path).read_bytes() for path in NOTES_ASSESSMENTS}
    result = verify_notes_headwords(lock, audit, reports)
    self.assertEqual((result['headword_rows'], result['retained'],
                      result['proposals_not_applied'], result['deferred'],
                      result['supporting_rows_pending']), (408, 368, 39, 1, 5352))
    self.assertFalse(result['release_allowed'])
    last = list(reports)[-1]
    report = json.loads(reports[last])
    report['semantic_review'] = 'passed'
    with self.assertRaisesRegex(ValueError, 'notes_assessment_scope'):
      verify_notes_headwords(lock, audit, dict(reports, **{last: json.dumps(report).encode()}))
    report['semantic_review'] = 'pending'
    report['rows'][0]['raw_headword_line'] += ' changed'
    with self.assertRaisesRegex(ValueError, 'notes_assessment_row'):
      verify_notes_headwords(lock, audit, dict(reports, **{last: json.dumps(report).encode()}))

  def setUp(self):
    folder = tempfile.TemporaryDirectory()
    self.addCleanup(folder.cleanup)
    self.root = pathlib.Path(folder.name)
    self.bundle = b'historical fixture'
    self.baseline = {'bytes': len(self.bundle), 'sha256': hashlib.sha256(self.bundle).hexdigest()}

  def apk(self, name, entries):
    path = self.root/name
    with zipfile.ZipFile(path, 'w') as archive:
      for key, value in entries:
        archive.writestr(key, value)
    return path

  def test_apk_detects_native_entry_changes_outside_flutter_assets(self):
    flutter = (APK_ASSETS+BUNDLED, self.bundle)
    original = android_artifact(self.apk('first.apk', [flutter, ('res/raw/a', b'first')]))
    switched = android_artifact(self.apk('second.apk', [flutter, ('res/raw/a', b'second')]))
    proof = compare_artifact('android', switched, original, self.baseline)
    self.assertEqual(proof['status'], 'boundary_mismatch')
    self.assertTrue(proof['bundled_wordbook_matches_inventory'])
    self.assertEqual(proof['changed'], [])

  def test_case_sensitive_android_resources_and_ambiguous_flutter_paths(self):
    assets = [(APK_ASSETS+BUNDLED, self.bundle), ('res/drawable/A.png', b'1'),
              ('res/drawable/a.png', b'2')]
    retained = android_artifact(self.apk('ok.apk', assets))
    self.assertEqual(retained['zip_members'], 3)
    assets += [(APK_ASSETS+BUNDLED.upper(), b'other')]
    with self.assertRaisesRegex(ValueError, 'duplicate_artifact_path'):
      android_artifact(self.apk('ambiguous.apk', assets))

  def test_apk_rejects_duplicate_and_noncanonical_zip_member_names(self):
    with warnings.catch_warnings():
      warnings.simplefilter('ignore', UserWarning)
      double = self.apk('duplicate.apk', [('data.json', b'a'), ('data.json', b'b')])
    traversal = self.apk('traversal.apk', [(APK_ASSETS+'assets/../data', b'c')])
    for path, reason in ((double, 'duplicate_artifact_path'), (traversal, 'noncanonical_artifact_path')):
      with self.subTest(path=path.name), self.assertRaisesRegex(ValueError, reason):
        android_artifact(path)

  def test_windows_detects_added_and_modified_payloads_by_path_and_bytes(self):
    app = self.root/'Release'
    asset = app/WINDOWS_ASSETS/BUNDLED
    asset.parent.mkdir(parents=True)
    asset.write_bytes(self.bundle)
    executable = app/'application.exe'
    executable.write_bytes(b'original')
    retained = windows_artifact(app)
    self.assertEqual(compare_artifact('windows', retained, retained, self.baseline)['status'],
                     'retained_artifact_matches')
    asset.write_bytes(self.bundle[:-1]+b'Z')
    executable.unlink()
    extra = app/WINDOWS_ASSETS/'assets/extra.bin'
    extra.write_bytes(b'a new payload')
    proof = compare_artifact('windows', windows_artifact(app), retained, self.baseline)
    self.assertEqual(proof['status'], 'boundary_mismatch')
    self.assertFalse(proof['bundled_wordbook_matches_inventory'])
    self.assertEqual(proof['changed'], [WINDOWS_ASSETS+BUNDLED])
    self.assertEqual(proof['added'], [WINDOWS_ASSETS+'assets/extra.bin'])
    self.assertEqual(proof['missing'], ['application.exe'])

  def test_unreadable_artifact_does_not_match_a_baseline(self):
    path = self.root/'broken.apk'
    path.write_bytes(b'broken')
    proof = artifact_review('android', path, {}, self.baseline)
    self.assertEqual(proof['status'], 'unreadable_artifact')

  def test_notice_bytes_must_match_the_locked_git_blob(self):
    data = (LICENSE_LINK+'\n').encode()
    blob = hashlib.sha1(f'blob {len(data)}\0'.encode()+data).hexdigest()
    locked = {}
    for name in NOTICE_FILES:
      (self.root/name).write_bytes(data)
      locked[name] = {'sha': blob, 'size': len(data)}
    self.assertEqual(read_notices(self.root, locked, 'commit')['repository_claim'], 'CC-BY-NC-SA-4.0')
    (self.root/'README.md').write_bytes(data[:-1]+b' ')
    with self.assertRaisesRegex(ValueError, 'notice_evidence_mismatch'):
      read_notices(self.root, locked, 'commit')

  def test_local_coverage_cannot_omit_a_processed_book(self):
    with self.assertRaisesRegex(ValueError, 'local_review_book_scope_mismatch'):
      list(local_rows({}, [], {'books': [], 'expected': 0, 'processed': 1}))

  def test_local_review_adds_only_a_blocked_derivative(self):
    path = 'corrected/book.json'
    sha256 = '1' * 64
    inventory = {path: dict(role='corrected', release='blocked_unreviewed', sha256=sha256, bytes=100)}
    originals = [dict(book_filename='book.json', corrected=dict(path=path, sha256=sha256),
                      local_original_status='not_located')]
    quality = dict(expected=1, processed=1, books=[
      dict(book='book.json', sha256=sha256, original_status='not_located', source_unchanged=True,
           release_allowed=False, complete_structure=False, semantic_review='pending')
    ])
    candidate = dict(book='book.json', original_sha256=sha256, reviewed_sha256='2' * 64,
                     row_review_sha256='3' * 64, package_manifest_sha256='4' * 64, entries=1, items=1,
                     release_allowed=False, complete_structure=True, semantic_review='pending')
    row, = local_rows(inventory, originals, quality, [candidate])
    self.assertEqual(row['quality'], 'quarantined')
    self.assertEqual(row['reviewed_candidate']['sha256'], candidate['reviewed_sha256'])
    self.assertIs(row['reviewed_candidate']['release_allowed'], False)
    with self.assertRaisesRegex(ValueError, 'local_candidate_fingerprint_mismatch'):
      list(local_rows(inventory, originals, quality, [dict(candidate, release_allowed=True)]))

  def test_local_editorial_requires_ledger_and_package_together(self):
    out = self.root/'out'
    supplied = self.root/'evidence'
    for option in ('local_editorial_ledger', 'local_editorial_package'):
      with self.subTest(option=option), self.assertRaisesRegex(
          ValueError, 'local_editorial_requires_ledger_and_package'):
        review(WORD_BOOK_EVIDENCE, None, None, None, None, out, **{option: supplied})
    self.assertFalse(out.exists())

  @requires_archive
  def test_local_editorial_rejects_unrecognized_ledger(self):
    ledger = self.root/'ledger.json'
    ledger.write_bytes(b'{"expected": 32, "processed": 32}\n')
    with self.assertRaisesRegex(ValueError, 'unrecognized_local_editorial_ledger'):
      verify_local_editorial(WORD_BOOK_EVIDENCE, ledger, self.root/'package')

  @requires_archive
  def test_japanese_editorial_rejects_ledgers_outside_the_proven_transition(self):
    previous = self.root/'previous.json'
    candidate = self.root/'candidate.json'
    previous.write_text('{}', encoding='utf-8')
    candidate.write_text('{}', encoding='utf-8')
    with self.assertRaisesRegex(ValueError, 'unexpected_japanese_editorial_ledger'):
      verify_japanese_aiko(WORD_BOOK_EVIDENCE, previous, candidate, self.root/'old', self.root/'new')

  @requires_archive
  def test_android_rollback_accepts_both_archived_flows_in_their_own_scope(self):
    historical = MIGRATION_EVIDENCE / 'windows_rollback_20261120/historical-matrix-evidence.json'
    windows_sha256 = hashlib.sha256(historical.read_bytes()).hexdigest()
    android = MIGRATION_EVIDENCE / 'android_rollback_20261121'
    for name, interrupted in (('evidence.json', False), ('interrupted-evidence.json', True)):
      with self.subTest(name=name):
        evidence = json.loads((android / name).read_bytes())
        verify_android_rollback_reference(evidence, windows_sha256, interrupted=interrupted)
        with self.assertRaisesRegex(ValueError, 'unexpected_android_rollback_review_scope'):
          verify_android_rollback_reference(evidence, windows_sha256, interrupted=not interrupted)

  @requires_archive
  def test_android_rollback_rejects_inconsistent_interruption_evidence(self):
    archive = (MIGRATION_EVIDENCE / 'android_rollback_20261121/interrupted-evidence.json').read_bytes()
    evidence = json.loads(archive)
    sample = evidence['samples'][0]
    changes = {
      'killed_pid': sample['stages'][1]['pid'],
      'recovered_global_commit': sample['wal']['final_commit'],
      'receipt_sha256': '0' * 64,
      'phase_runner_exit': 0,
    }
    for key, value in changes.items():
      with self.subTest(field=key), self.assertRaisesRegex(ValueError, 'unexpected_android_wal_interruption'):
        altered = json.loads(archive)
        altered['samples'][0]['interruption'][key] = value
        verify_android_rollback_reference(altered, evidence['source_definition_evidence_sha256'], interrupted=True)

  @requires_archive
  def test_selection_process_requires_both_commit_boundaries_and_rollback_resume(self):
    path = MIGRATION_EVIDENCE / 'windows_rollback_20261120/selection-process-evidence.json'
    proof = json.loads(path.read_bytes())
    result = verify_selection_process_reference(proof)
    self.assertEqual((result['cases'], result['rollback_practice_reopen_cases']), (4, 2))
    altered = deepcopy(proof)
    altered['cases'][0]['interrupted']['journal_bytes'] = 0
    with self.assertRaisesRegex(ValueError, 'unexpected_selection_process_boundary'):
      verify_selection_process_reference(altered)
    altered = deepcopy(proof)
    altered['cases'][3]['closed']['answer_receipts'] = 1
    with self.assertRaisesRegex(ValueError, 'unexpected_selection_process_recovery'):
      verify_selection_process_reference(altered)

  @requires_archive
  def test_android_acceptance_requires_isolated_processes_and_closed_databases(self):
    directory = WORD_BOOK_EVIDENCE / 'runtime_v2/android_physical_preparation_20261121'
    build = json.loads((directory / 'refresh-build.json').read_bytes())
    raw_run = (directory / 'refresh-emulator-run.json').read_bytes()
    run = json.loads(raw_run)
    closed = json.loads((directory / 'refresh-emulator-databases.json').read_bytes())
    args = (hashlib.sha256(raw_run).hexdigest(), run['packageSha256'])
    result = verify_android_acceptance_reference(build, run, closed, *args)
    self.assertFalse(result['physical_android_device_tested'])
    self.assertEqual(result['ordered_bindings'], 47)
    self.assertEqual(result['installed_apk_sha256'], run['apk']['apkSha256'])
    altered = deepcopy(run)
    altered['phases'][1]['installedApkSha256'] = '0' * 64
    with self.assertRaisesRegex(ValueError, 'unexpected_android_acceptance_installed_apk'):
      verify_android_acceptance_reference(build, altered, closed, *args)

    altered = dict(run, physicalAndroidDeviceTested=True)
    with self.assertRaisesRegex(ValueError, 'unexpected_android_acceptance_review_scope'):
      verify_android_acceptance_reference(build, altered, closed, *args)
    with self.assertRaisesRegex(ValueError, 'unexpected_android_acceptance_review_scope'):
      verify_android_acceptance_reference(build, run, closed, '0' * 64, args[1])
    altered = deepcopy(run)
    altered['phases'][1]['ready']['pid'] = altered['phases'][0]['ready']['pid']
    with self.assertRaisesRegex(ValueError, 'unexpected_android_acceptance_restore'):
      verify_android_acceptance_reference(build, altered, closed, *args)
    altered_closed = deepcopy(closed)
    altered_closed['archives']['verify_again']['selected']['cursor'] = 1
    with self.assertRaisesRegex(ValueError, 'unexpected_android_acceptance_restore'):
      verify_android_acceptance_reference(build, run, altered_closed, *args)

  @requires_archive
  def test_real50k_forward_evidence_keeps_replay_and_release_states_distinct(self):
    report = MIGRATION_EVIDENCE / 'real50k_shadow_20261121/adoption-resume-evidence.json'
    evidence = json.loads(report.read_bytes())
    replay = deepcopy(evidence)
    operations = replay['proof']['owned_root_operations']
    operations.pop('roundtrip_independent', None)
    operations.pop('rollback_selection', None)
    result = verify_real50k_migration_reference(replay)
    self.assertEqual(result['generations'], [1, 2])
    self.assertEqual(result['references'], 50000)
    self.assertEqual(result['matching_typed_tables'], 53)

    for field in ('real_user_migration_allowed', 'release_allowed', 'redistribution_allowed'):
      with self.subTest(field=field), self.assertRaisesRegex(ValueError, 'unexpected_real50k_review_scope'):
        verify_real50k_migration_reference(dict(replay, **{field: True}))

    bad_selection = deepcopy(replay)
    bad_selection['proof']['owned_root_selection']['selection']['ready_sha256'] = '0' * 64
    with self.assertRaisesRegex(ValueError, 'unexpected_real50k_forward_state'):
      verify_real50k_migration_reference(bad_selection)
    operations['forward_replay_independent']['replay_bytes_sha256'] = '0' * 64
    with self.assertRaisesRegex(ValueError, 'unexpected_real50k_replay_state'):
      verify_real50k_migration_reference(replay)

  @requires_archive
  def test_real50k_rejected_roundtrip_only_supplies_replay_evidence(self):
    report = MIGRATION_EVIDENCE / 'real50k_shadow_20261121/adoption-resume-evidence.json'
    evidence = json.loads(report.read_bytes())
    reviewed = verify_real50k_migration_reference(evidence)
    self.assertEqual(reviewed['scope'], 'isolated_windows_50k_replay')
    self.assertEqual(reviewed['generations'], [1, 2])
    self.assertEqual(reviewed['roundtrip_review'], 'retained_field_check_failed')
    operation = evidence['proof']['owned_root_operations']
    rejection = operation['rejected_roundtrip']
    rejection['missing_fields'].pop()
    with self.assertRaisesRegex(ValueError, 'unexpected_real50k_rejected_rollback_state'):
      verify_real50k_migration_reference(evidence)
    operation['rollback_selection'] = operation.pop('rejected_roundtrip')['selection']
    with self.assertRaisesRegex(ValueError, 'unexpected_real50k_rollback_state'):
      verify_real50k_migration_reference(evidence)

  @requires_archive
  def test_real50k_roundtrip_preserves_all_legacy_fields_and_receipts(self):
    directory = MIGRATION_EVIDENCE / 'real50k_shadow_20261121'
    report = json.loads((directory / 'roundtrip-evidence.json').read_bytes())
    prior = (directory / 'adoption-resume-evidence.json').read_bytes()
    self.assertEqual(report['proof']['previous_rejected_attempt_sha256'], hashlib.sha256(prior).hexdigest())
    reviewed = verify_real50k_migration_reference(report)
    self.assertEqual(reviewed['scope'], 'isolated_windows_50k_roundtrip')
    self.assertEqual(reviewed['generations'], [1, 2, 3])
    self.assertEqual(reviewed['preserved_legacy_field_ids'], 241895)

    for key, value in (
        ('preserved_legacy_field_ids', 241892), ('cursors', [2, 3, 3]),
        ('definition_sha256', '0' * 64), ('rollback_sha256', '0' * 64)):
      with self.subTest(field=key), self.assertRaisesRegex(ValueError, 'unexpected_real50k_rollback_state'):
        altered = deepcopy(report)
        altered['proof']['owned_root_operations']['roundtrip_independent'][key] = value
        verify_real50k_migration_reference(altered)

  @requires_archive
  def test_learner_pattern_review_requires_the_prior_ledger_and_frozen_originals(self):
    previous = json.loads((WORD_BOOK_EVIDENCE / COLLOCATION_REVIEW).read_bytes())
    evidence = json.loads((WORD_BOOK_EVIDENCE / PATTERN_REVIEW).read_bytes())
    editorial = (pathlib.Path(__file__).resolve().parents[1] / 'learner_pattern_glosses.json').read_bytes()
    structured = {
      row['source_path']: {'sha256': row['source_sha256'], 'git_blob_sha1': row['git_blob_sha1']}
      for row in evidence['sources']
    }
    structured.update((str(number), {}) for number in range(evidence['preserved_other_sources']))
    verify_pattern_corrections(evidence, previous, structured, editorial)
    for path, key, value in (
        ('ledger_before', 'sha256', '0' * 64),
        ('ledger_after', 'items', 0),
        ('remaining_single_wu', 'rows', 0)):
      with self.subTest(group=path), self.assertRaisesRegex(ValueError, 'unverified_learner_pattern_corrections'):
        altered = deepcopy(evidence)
        altered[path][key] = value
        verify_pattern_corrections(altered, previous, structured, editorial)

    altered = deepcopy(evidence)
    altered['terms'][next(iter(altered['terms']))][0] = '无'
    with self.assertRaisesRegex(ValueError, 'learner_pattern_editorial_digest_mismatch'):
      verify_pattern_corrections(altered, previous, structured, editorial)

    evidence['sources'][0]['source_sha256'] = '0' * 64
    with self.assertRaisesRegex(ValueError, 'unverified_learner_pattern_source'):
      verify_pattern_corrections(evidence, previous, structured, editorial)

  @requires_archive
  def test_independent_review_checks_witness_digest_origin_and_row_uniqueness(self):
    prior = None
    for report_path in PATTERN_REVIEWS:
      report = json.loads((WORD_BOOK_EVIDENCE / report_path).read_bytes())
      if report_path in PATTERN_ROW_WITNESSES:
        raw = (WORD_BOOK_EVIDENCE / PATTERN_ROW_WITNESSES[report_path]).read_bytes()
        verify_pattern_row_witnesses(report, prior, raw)
        with self.assertRaisesRegex(ValueError, 'pattern_row_witness_digest_mismatch'):
          verify_pattern_row_witnesses(report, prior, raw + b' ')
        for field, value in (('source_sha256', '0' * 64), ('lemma', 'other')):
          changed = json.loads(raw)
          changed['rows'][0][field] = value
          self.assert_bad_pattern_witness(changed, report, prior)
        changed = json.loads(raw)
        changed['rows'][1] = changed['rows'][0].copy()
        self.assert_bad_pattern_witness(changed, report, prior)
      prior = report

  def assert_bad_pattern_witness(self, changed, report, prior):
    raw = json.dumps(changed).encode()
    with self.assertRaisesRegex(ValueError, 'unverified_pattern_row_witness'):
      verify_pattern_row_witnesses(
          dict(report, row_witnesses_sha256=hashlib.sha256(raw).hexdigest()), prior, raw)

  @requires_archive
  def test_editorial_lf_bindings_reproduce_archived_bytes_and_reject_edits(self):
    pipeline = pathlib.Path(__file__).resolve().parents[1]
    bindings = read_editorial_lf_bindings(WORD_BOOK_EVIDENCE)
    self.assertEqual(len(bindings), 3)
    for path, binding in bindings.items():
      with self.subTest(path=path):
        historical = (WORD_BOOK_EVIDENCE / path).read_bytes()
        canonical = (pipeline / binding['editorial']).read_bytes()
        archived = archived_editorial_from_lf(binding, historical, canonical)
        self.assertEqual(archived.replace(b'\r\n', b'\n'), canonical)
        self.assertEqual(hashlib.sha256(archived).hexdigest(), json.loads(historical)['editorial_sha256'])
        for edited in (canonical + b' ', archived):
          with self.assertRaisesRegex(ValueError, 'editorial_lf_binding_mismatch'):
            archived_editorial_from_lf(binding, historical, edited)
        altered = dict(binding, archived_crlf_lines=[1])
        with self.assertRaisesRegex(ValueError, 'editorial_archived_bytes_mismatch'):
          archived_editorial_from_lf(altered, historical, canonical)

  def test_checkout_references_hash_the_git_lf_bytes(self):
    path = self.root/'source-lock.json'
    lf = b'{\n  "release_allowed": false\n}\n'
    expected = hashlib.sha256(lf).hexdigest()
    for payload in (lf, lf.replace(b'\n', b'\r\n')):
      path.write_bytes(payload)
      self.assertEqual(tracked_json_sha256(path), expected)
    path.write_bytes(lf.replace(b'false', b'true'))
    self.assertNotEqual(tracked_json_sha256(path), expected)

  @requires_archive
  def test_story1_decisions_require_chain_original_rows_and_held_scope(self):
    lock = json.loads((WORD_BOOK_EVIDENCE/'p0_p2/upstream.lock.json').read_bytes())
    coverage = json.loads((WORD_BOOK_EVIDENCE/STORY1_COVERAGE).read_bytes())
    reports = [(WORD_BOOK_EVIDENCE/path).read_bytes() for path in STORY1_ASSESSMENTS]
    result = verify_story1_assessment(lock, coverage, reports)
    self.assertEqual(result['decision_counts'], {'pass': 88, 'revision_proposed': 8, 'deferred': 4})
    self.assertIs(result['release_allowed'], False)
    for mutate, reason in (
        (lambda value: value.update(previous_page1_sample_sha256='0' * 64),
         'broken_story1_assessment_chain'),
        (lambda value: value['sample_decisions'][0].update(source_number=1),
         'unexpected_story1_source_row')):
      with self.subTest(reason=reason), self.assertRaisesRegex(ValueError, reason):
        changed = json.loads(reports[-1])
        mutate(changed)
        verify_story1_assessment(lock, coverage, reports[:-1] + [json.dumps(changed).encode()])
    with self.assertRaisesRegex(ValueError, 'inconsistent_story1_coverage'):
      verify_story1_assessment(lock, dict(coverage, release_allowed=True), reports)

  @requires_archive
  def test_story18_decisions_require_chain_and_original_rows(self):
    lock = json.loads((WORD_BOOK_EVIDENCE / 'p0_p2/upstream.lock.json').read_bytes())
    reports = [(WORD_BOOK_EVIDENCE / path).read_bytes() for path in STORY18_ASSESSMENTS]
    result = verify_story18_assessment(lock, reports)
    self.assertEqual(result['decision_counts'], {'pass': 91, 'revision_proposed': 3, 'deferred': 5})
    self.assertEqual(result['unresolved_source_rows'], [65])
    for mutate, reason in (
        (lambda value: value.update(semantic_review='complete'), 'unexpected_story18_assessment_scope'),
        (lambda value: value['previous_report_sha256'].pop(), 'broken_story18_assessment_chain'),
        (lambda value: value['rows'][0].update(source_number=65), 'unexpected_story18_source_row')):
      changed = json.loads(reports[-1])
      mutate(changed)
      with self.assertRaisesRegex(ValueError, reason):
        verify_story18_assessment(lock, reports[:-1] + [json.dumps(changed).encode()])

  @requires_archive
  def test_projected_50k_requires_matching_identity_closed_storage_and_emulator_scope(self):
    root = WORD_BOOK_EVIDENCE / 'runtime_v2'
    windows, android = (json.loads((root / f'real50k_{platform}_20261120' /
                                   'projected-capacity-evidence.json').read_bytes())
                        for platform in ('windows', 'android'))
    verify_projected_50k_reference(windows, android)
    for invalidate, error in (
        (lambda proof: proof.update(physicalDevice=True), 'unexpected_projected_50k_android_device'),
        (lambda proof: proof['models']['canonical'].update(persistedBytes=1), 'unexpected_projected_50k_database'),
        (lambda proof: proof['models']['canonical']['closedDatabase'].update(orderedItemIdentitySha256='0' * 64),
         'unexpected_projected_50k_cross_platform_identity')):
      altered = deepcopy(android)
      invalidate(altered)
      with self.assertRaisesRegex(ValueError, error):
        verify_projected_50k_reference(windows, altered)

  @requires_archive
  def test_collocation_directory_requires_reopened_gloss_and_both_occurrences(self):
    directory = WORD_BOOK_EVIDENCE / 'runtime_v2/local_directory_20261120'
    published = json.loads((directory / 'collocation-cross-platform.json').read_bytes())
    baseline = json.loads((directory / 'windows-word-it-runtime.json').read_bytes())
    source = (WORD_BOOK_EVIDENCE / COLLOCATION_REVIEW).read_bytes()
    references = (json.loads(source), hashlib.sha256(source).hexdigest(), baseline['fixtureSha256'])
    verify_collocation_directory_reference(published, *references)

    missing = deepcopy(published)
    missing['refresh']['reviewedGlosses'].pop()
    stale = deepcopy(published)
    stale['android']['application']['runs']['reopen']['reviewedGlosses'][0]['meaning'] = '无'
    for evidence, reason in ((missing, 'unexpected_collocation_directory_samples'),
                             (stale, 'unexpected_collocation_directory_runtime')):
      with self.subTest(reason=reason), self.assertRaisesRegex(ValueError, reason):
        verify_collocation_directory_reference(evidence, *references)

  @requires_archive
  def test_directory_update_keeps_previous_pinned_gloss(self):
    root = WORD_BOOK_EVIDENCE / 'runtime_v2/local_directory_20261120'
    directory = json.loads((root / 'collocation-cross-platform.json').read_bytes())
    proof = json.loads((root / 'directory-version-update.json').read_bytes())
    verify_directory_update_reference(proof, directory)
    proof['android']['runs'][1]['fixedMeaning'] = proof['android']['runs'][1]['details'][0]['meaning']
    with self.assertRaisesRegex(ValueError, 'unexpected_directory_update_runtime'):
      verify_directory_update_reference(proof, directory)

  @requires_archive
  def test_directory_interruption_requires_atomic_boundaries_and_fresh_processes(self):
    root = WORD_BOOK_EVIDENCE / 'runtime_v2/local_directory_20261120'
    windows = json.loads((root / 'directory-version-update.json').read_bytes())['windows']
    proof = json.loads((root / 'directory-update-interruption.json').read_bytes())
    self.assertEqual(verify_directory_interruption_reference(proof, windows)['scenarios'], 2)
    case = proof['scenarios']['before-receipt']
    case['atBreakpoint']['generation'] = 2
    with self.assertRaisesRegex(ValueError, 'unexpected_directory_interruption_boundary'):
      verify_directory_interruption_reference(proof, windows)
    case['atBreakpoint']['generation'] = 1
    case['reopened']['pid'] = case['breakpoint']['pid']
    with self.assertRaisesRegex(ValueError, 'unexpected_directory_interruption_processes'):
      verify_directory_interruption_reference(proof, windows)

  @requires_archive
  def test_android_directory_interruption_requires_device_and_closed_database_provenance(self):
    root = WORD_BOOK_EVIDENCE / 'runtime_v2/local_directory_20261120'
    reference = json.loads((root / 'directory-version-update.json').read_bytes())['android']
    proof = json.loads((root / 'directory-update-interruption-android.json').read_bytes())
    expected = verify_android_directory_interruption_reference(proof, reference)
    self.assertIs(expected['physical_android_device_tested'], False)
    proof['device']['physicalAndroidDevice'] = True
    with self.assertRaisesRegex(ValueError, 'unexpected_directory_interruption_android_device'):
      verify_android_directory_interruption_reference(proof, reference)
    proof['device']['physicalAndroidDevice'] = False
    proof['scenarios']['after-commit']['closedFilesSha256']['support/vocabulary.db'] = '0' * 64
    with self.assertRaisesRegex(ValueError, 'unexpected_directory_interruption_android_capture'):
      verify_android_directory_interruption_reference(proof, reference)


  @requires_archive
  def test_android_picker_binds_selected_payload_to_closed_device_inventory(self):
    root = WORD_BOOK_EVIDENCE / 'runtime_v2/local_directory_20261120'
    reference = json.loads((root / 'directory-version-update.json').read_bytes())['android']
    proof = json.loads((root / 'android-system-directory-picker.json').read_bytes())
    result = verify_android_directory_picker_reference(proof, reference)
    self.assertEqual((result['processes'], result['items'], result['physical_android_device_tested']),
                     (2, 1571, False))
    modified = deepcopy(proof)
    modified['picker']['selectedPayloadSha256']['content.sqlite'] = '0' * 64
    with self.assertRaisesRegex(ValueError, 'unexpected_android_directory_picker_capture'):
      verify_android_directory_picker_reference(modified, reference)
    modified = deepcopy(proof)
    modified['runs'][1]['pid'] = modified['runs'][0]['pid']
    with self.assertRaisesRegex(ValueError, 'unexpected_android_directory_picker_runs'):
      verify_android_directory_picker_reference(modified, reference)
    proof['device']['physicalAndroidDevice'] = True
    with self.assertRaisesRegex(ValueError, 'unexpected_android_directory_picker_scope'):
      verify_android_directory_picker_reference(proof, reference)


  @requires_archive
  def test_story2_lexical_coverage_keeps_release_scope_held(self):
    lock = json.loads((WORD_BOOK_EVIDENCE / 'p0_p2/upstream.lock.json').read_bytes())
    coverage = json.loads((WORD_BOOK_EVIDENCE / STORY2_COVERAGE).read_bytes())
    reports = [(WORD_BOOK_EVIDENCE / path).read_bytes() for path in STORY2_ASSESSMENTS]
    result = verify_story2_assessment(lock, coverage, reports)
    self.assertEqual((result['candidates'], result['semantic_review']), (175, 'pending'))
    readback = json.loads((WORD_BOOK_EVIDENCE / STORY2_READBACK).read_bytes())
    digest = hashlib.sha256((WORD_BOOK_EVIDENCE / STORY2_COVERAGE).read_bytes()).hexdigest()
    self.assertEqual(verify_story2_readback(coverage, digest, readback)['matched'], 175)
    readback['pages'][3]['matched_lemma_and_gloss_rows'] -= 1
    with self.assertRaisesRegex(ValueError, 'inconsistent_story2_readback'):
      verify_story2_readback(coverage, digest, readback)
    with self.assertRaisesRegex(ValueError, 'unexpected_story2_coverage_scope'):
      verify_story2_assessment(lock, coverage, reports[:-1] + [reports[-1] + b'\n'])
    coverage['semantic_review'] = 'pass'
    with self.assertRaisesRegex(ValueError, 'unexpected_story2_coverage_scope'):
      verify_story2_assessment(lock, coverage, reports)

  @requires_archive
  def test_native_package_media_requires_matching_installed_objects(self):
    path = WORD_BOOK_EVIDENCE / 'runtime_v2/package-media-native-evidence.json'
    proof = json.loads(path.read_bytes())
    result = verify_native_package_media_reference(proof)
    self.assertEqual((result['platforms'], result['processes']), (2, 4))
    modified = deepcopy(proof)
    modified['android']['physicalAndroidDevice'] = True
    with self.assertRaisesRegex(ValueError, 'unexpected_native_package_media_capture'):
      verify_native_package_media_reference(modified)
    files = proof['android']['archivedSha256']
    wav = next(name for name in files if name.endswith('.wav'))
    files[wav] = '0' * 64
    with self.assertRaisesRegex(ValueError, 'unexpected_native_package_media_capture'):
      verify_native_package_media_reference(proof)

  @requires_archive
  def test_historical_interest_reconciliation_only_restores_original_spacing(self):
    root = WORD_BOOK_EVIDENCE / 'p3'
    proof = json.loads((root / 'upstream_historical_interest_reconciliation.json').read_bytes())
    review = json.loads((root / 'upstream_historical_interest_reviewed.json').read_bytes())
    before = (root / 'upstream_historical_interest_rows_pre.json').read_bytes()
    after = (root / 'upstream_historical_interest_rows.json').read_bytes()
    verify_historical_interest_reconciliation(proof, before, after, review)
    changed = json.loads(after)
    changed['rows'][0]['location'] = 'Sheet1!1'
    rewritten = json.dumps(changed).encode()
    proof['post_witness_sha256'] = hashlib.sha256(rewritten).hexdigest()
    with self.assertRaisesRegex(ValueError, 'unverified_historical_interest_witness_changes'):
      verify_historical_interest_reconciliation(proof, before, rewritten, review)

  @requires_archive
  def test_android_large_media_requires_same_package_and_independent_samples(self):
    folder = WORD_BOOK_EVIDENCE / 'runtime_v2'
    android = json.loads((folder/'package-media-android-first-open-evidence.json').read_bytes())
    windows = json.loads((folder/'package-media-first-open-evidence.json').read_bytes())
    result = verify_android_large_media_reference(android, windows)
    self.assertEqual(result['samples'], 28)
    self.assertFalse(result['physical_android_device_tested'])
    for field, value, error in (
        ('physicalAndroidDevice', True, 'scope'),
        ('packageFilesSha256', {'manifest.json': windows['packageId']}, 'scope'),
        ('closedDatabase', dict(android['closedDatabase'], pinnedOrdinal=3), 'database'),
        ('medianUs', dict(android['medianUs'], plain=1), 'medians')):
      with self.subTest(field=field), self.assertRaisesRegex(ValueError, f'large_media_{error}'):
        verify_android_large_media_reference(dict(android, **{field: value}), windows)
    android['run']['samples'][1]['sample'] = 0
    with self.assertRaisesRegex(ValueError, 'large_media_samples'):
      verify_android_large_media_reference(android, windows)

  @requires_archive
  def test_sqlite_capacity_evidence_rejects_lost_prefix_and_physical_claim(self):
    proof = json.loads((MIGRATION_EVIDENCE/'sqlite-page-limit-evidence.json').read_bytes())
    self.assertEqual(verify_sqlite_capacity_reference(proof)['fault_points'], 4)
    with self.assertRaisesRegex(ValueError, 'sqlite_capacity_scope'):
      verify_sqlite_capacity_reference(dict(proof, deviceDiskFullTested=True))
    proof['faultPoints']['adoptSecondBatch']['committedReferencesAfterFailure'] = 0
    with self.assertRaisesRegex(ValueError, 'sqlite_capacity_recovery'):
      verify_sqlite_capacity_reference(proof)

  @requires_archive
  def test_android_filesystem_full_requires_os_fault_and_exact_retry(self):
    proof = json.loads((MIGRATION_EVIDENCE/'android-filesystem-full-evidence.json').read_bytes())
    result = verify_android_filesystem_full_reference(proof)
    self.assertEqual((result['operating_system_errno'], result['sqlite_result_code'], result['fault_points']),
                     (28, 13, 4))
    with self.assertRaisesRegex(ValueError, 'filesystem_full_scope'):
      verify_android_filesystem_full_reference(dict(proof, powerLossTested=True))
    native = dict(proof['native'])
    native['adoption'] = dict(native['adoption'], availableDuringBytes=4096)
    with self.assertRaisesRegex(ValueError, 'filesystem_full_fault'):
      verify_android_filesystem_full_reference(dict(proof, native=native))
    with self.assertRaisesRegex(ValueError, 'filesystem_full_recovery'):
      verify_android_filesystem_full_reference(dict(proof, checked=dict(proof['checked'], retainedRequests=[])))


  @requires_archive
  def test_full_directory_backup_binds_all_copies_and_three_android_processes(self):
    directory = MIGRATION_EVIDENCE.parent/'runtime_v2/local_directory_20261120'
    windows, android, opens = [json.loads((directory/name).read_bytes()) for name in (
        'windows-all-package-backup.json', 'android-all-package-backup.json', 'native-all-package-opens.json')]
    result = verify_full_directory_backup_reference(windows, android, opens)
    self.assertEqual((result['books'], result['ordered_items'], result['platforms']), (967, 2218084, 2))
    databases = dict(android['databases'])
    databases['restored'] = dict(databases['restored'], orderedBookEvidenceSha256='0'*64)
    with self.assertRaisesRegex(ValueError, 'full_directory_backup_order'):
      verify_full_directory_backup_reference(windows, dict(android, databases=databases), opens)
    with self.assertRaisesRegex(ValueError, 'full_directory_backup_scope'):
      verify_full_directory_backup_reference(windows, dict(android, physicalAndroidDeviceTested=True), opens)
    reports = dict(android['reports'])
    reports['install'] = dict(reports['install'], pid=reports['reopen']['pid'])
    with self.assertRaisesRegex(ValueError, 'full_directory_backup_process'):
      verify_full_directory_backup_reference(windows, dict(android, reports=reports), opens)

  @requires_archive
  @requires_archive
  def test_directory_restore_binds_baseline_process_and_order(self):
    directory = MIGRATION_EVIDENCE.parent/'runtime_v2/local_directory_20261120'
    for platform in ('windows', 'android'):
      with self.subTest(platform=platform):
        baseline_bytes = (directory/f'{platform}-all-package-backup.json').read_bytes()
        baseline = json.loads(baseline_bytes)
        checksum = hashlib.sha256(baseline_bytes).hexdigest()
        proof = json.loads((directory/f'{platform}-restore-inventory-reuse.json').read_bytes())
        result = verify_directory_restore_reference(proof, baseline, checksum)
        self.assertEqual((result['ordered_items'], result['package_files']), (2218084, 4072))
        self.assertFalse(result['physical_android_device_tested'])
        with self.assertRaisesRegex(ValueError, 'directory_restore_scope'):
          verify_directory_restore_reference(dict(proof, physicalAndroidDeviceTested=True), baseline, checksum)
        with self.assertRaisesRegex(ValueError, 'directory_restore_baseline'):
          verify_directory_restore_reference(dict(proof, backupDatabaseSha256='0'*64), baseline, checksum)
        reports = dict(proof['reports'])
        reports['reopen-restore-only'] = dict(reports['reopen-restore-only'], pid=reports['restore-only']['pid'])
        with self.assertRaisesRegex(ValueError, 'directory_restore_process'):
          verify_directory_restore_reference(dict(proof, reports=reports), baseline, checksum)
        database = dict(proof['restoredDatabase'], orderedBookEvidenceSha256='0'*64)
        with self.assertRaisesRegex(ValueError, 'directory_restore_database'):
          verify_directory_restore_reference(dict(proof, restoredDatabase=database), baseline, checksum)
        if platform == 'android':
          emulator = proof['androidDevice']
          device = dict(emulator, environment=dict(emulator['environment'], readOnly=False))
          with self.assertRaisesRegex(ValueError, 'directory_restore_android_device'):
            verify_directory_restore_reference(dict(proof, androidDevice=device), baseline, checksum)
  @requires_archive
  def test_android_system_backup_binds_export_and_closed_archive(self):
    runtime = WORD_BOOK_EVIDENCE/'runtime_v2'
    proof, prior, media = (json.loads((runtime/name).read_bytes()) for name in (
        'android-backup-writer-evidence.json', 'android-backup-picker-evidence.json',
        'package-media-native-evidence.json'))
    result = verify_android_backup_roundtrip_reference(proof, prior, media)
    self.assertEqual((result['exported_files'], result['matched_restored_payload_files']), (13, 11))
    self.assertFalse(result['physical_android_device_tested'])
    frozen = f"content/media/{proof['prepared']['frozen']}"
    payload = dict(proof['v2SourceSha256'])
    del payload['manifest.json']
    archive = dict(proof['archiveSha256'])
    restored = proof['confirmed']['database'].rsplit('/', 1)[0]
    archive[f'{restored}/{frozen}'] = '0'*64
    for changed, failure in (
        (dict(failedDestinationClean=False), 'scope'),
        (dict(physicalAndroidDevice=True), 'scope'),
        (dict(reopened=dict(proof['reopened'], pid=proof['prepared']['pid'])), 'process'),
        (dict(confirmed=dict(proof['confirmed'], database='../application.sqlite')), 'process'),
        (dict(v2SourceSha256=payload), 'payload'),
        (dict(v2SourceSha256={**proof['v2SourceSha256'], frozen: '0'*64}), 'payload'),
        (dict(archiveSha256=archive), 'capture')):
      with self.subTest(failure=failure), self.assertRaisesRegex(ValueError, f'backup_roundtrip_{failure}'):
        verify_android_backup_roundtrip_reference(dict(proof, **changed), prior, media)

  @requires_archive
  def test_catalog_reader_churn_binds_both_baselines_and_all_sweeps(self):
    directory = WORD_BOOK_EVIDENCE/'runtime_v2/local_directory_20261120'
    proof = json.loads((directory/'catalog-reader-churn.json').read_bytes())
    baselines = {}
    for platform in ('windows', 'android'):
      raw = (directory/f'{platform}-all-package-backup.json').read_bytes()
      baselines[platform] = json.loads(raw), hashlib.sha256(raw).hexdigest()
    result = verify_catalog_reader_churn_reference(proof, baselines)
    self.assertEqual((result['books'], result['first_reads_per_platform'],
                      result['repeat_reads_per_platform']), (967, 2901, 2901))
    self.assertFalse(result['physical_android_device_tested'])
    for key, value, failure in (
        ('sealedDatabaseSha256', '0'*64, 'baseline'),
        ('canonicalFirstItemsSha256', '0'*64, 'baseline'),
        ('sweeps', proof['android']['sweeps'][:-1], 'capture')):
      modified = dict(proof, android=dict(proof['android'], **{key: value}))
      with self.subTest(key=key), self.assertRaisesRegex(ValueError, f'catalog_reader_churn_{failure}'):
        verify_catalog_reader_churn_reference(modified, baselines)
    modified = deepcopy(proof)
    modified['windows']['sweeps'][1]['repeatMicros']['count'] -= 1
    with self.assertRaisesRegex(ValueError, 'catalog_reader_churn_timings'):
      verify_catalog_reader_churn_reference(modified, baselines)
    modified = deepcopy(proof)
    modified['android']['sweeps'][2]['sampledPeakRss'] = modified['android']['memory']['processPeakRss'] + 1
    with self.assertRaisesRegex(ValueError, 'catalog_reader_churn_memory'):
      verify_catalog_reader_churn_reference(modified, baselines)


  @requires_archive
  def test_real50k_home_ready_binds_transitions_and_recomputes_ready_percentiles(self):
    runtime = WORD_BOOK_EVIDENCE/'runtime_v2'
    baseline = json.loads((runtime/'real50k_android_20261120/projected-capacity-evidence.json').read_bytes())
    proof = json.loads((runtime/'real50k-home-ready-evidence.json').read_bytes())
    result = verify_home_ready_reference(proof, baseline)
    self.assertEqual(result['platforms']['android']['study']['p95_us'], 94438)
    self.assertFalse(result['physical_display_measured'])
    with self.assertRaisesRegex(ValueError, 'performance_scope'):
      verify_home_ready_reference(dict(proof, physicalAndroidDeviceTested=True), baseline)
    with self.assertRaisesRegex(ValueError, 'performance_scope'):
      verify_home_ready_reference(dict(proof, packageSha256='0'*64), baseline)
    changed = deepcopy(proof)
    changed['runs']['windows']['database']['orderedItemIdentitySha256'] = '0'*64
    with self.assertRaisesRegex(ValueError, 'closed_catalog'):
      verify_home_ready_reference(changed, baseline)
    changed = deepcopy(proof)
    changed['runs']['android']['groups']['study']['readyMicros']['p95'] -= 100
    with self.assertRaisesRegex(ValueError, 'home_summary'):
      verify_home_ready_reference(changed, baseline)
    changed = deepcopy(proof)
    changed['runs']['android']['samples'][0]['sameLoadedScope'] = False
    with self.assertRaisesRegex(ValueError, 'home_samples'):
      verify_home_ready_reference(changed, baseline)

  @requires_archive
  def test_real50k_repeat_binds_independent_processes_and_recomputes_pooled_percentiles(self):
    runtime = WORD_BOOK_EVIDENCE/'runtime_v2/real50k_android_20261120'
    baseline = json.loads((runtime/'projected-capacity-evidence.json').read_bytes())
    proof = json.loads((runtime/'pinned-profile-repeat-evidence.json').read_bytes())
    result = verify_profile_repeat_reference(proof, baseline)
    self.assertEqual((result['following_samples'], result['interactive_p95_us']), (58, 52881))
    changed = deepcopy(proof)
    changed['rounds'][1]['device']['bootId'] = changed['rounds'][0]['device']['bootId']
    with self.assertRaisesRegex(ValueError, 'repeat_independence'):
      verify_profile_repeat_reference(changed, baseline)
    changed = deepcopy(proof)
    changed['rounds'][1]['closedDatabase']['receipts'] -= 1
    with self.assertRaisesRegex(ValueError, 'closed_catalog'):
      verify_profile_repeat_reference(changed, baseline)
    changed = deepcopy(proof)
    changed['rounds'][0]['samples'][0]['questionIndex'] = 2
    with self.assertRaisesRegex(ValueError, 'question_indices'):
      verify_profile_repeat_reference(changed, baseline)
    changed = deepcopy(proof)
    changed['pooledFollowing']['interactiveMicros']['p95Micros'] -= 100
    with self.assertRaisesRegex(ValueError, 'repeat_pooled_summary'):
      verify_profile_repeat_reference(changed, baseline)


  @requires_archive
  def test_portable_transfer_binds_original_archive_receiver_and_preserved_answer(self):
    runtime = WORD_BOOK_EVIDENCE/'runtime_v2'
    original = (runtime/'android-backup-writer-evidence.json').read_bytes()
    origin, digest = json.loads(original), hashlib.sha256(original).hexdigest()
    proof = json.loads((runtime/'portable-cross-platform-transfer.json').read_bytes())
    result = verify_portable_transfer_reference(proof, origin, digest)
    self.assertEqual((result['files_each_direction'], result['preserved_answer_receipts']), (13, 1))
    self.assertFalse(result['physical_android_device_tested'])
    with self.assertRaisesRegex(ValueError, 'portable_transfer_origin'):
      verify_portable_transfer_reference(proof, origin, '0'*64)
    changed = deepcopy(proof)
    changed['returnedFilesSha256'][f"content/media/{proof['frozenSha256']}"] = '0'*64
    with self.assertRaisesRegex(ValueError, 'portable_transfer_archive'):
      verify_portable_transfer_reference(changed, origin, digest)
    changed = deepcopy(proof)
    changed['windows']['reopenedPid'] = changed['windows']['confirmedPid']
    with self.assertRaisesRegex(ValueError, 'portable_transfer_receiver'):
      verify_portable_transfer_reference(changed, origin, digest)
    with self.assertRaisesRegex(ValueError, 'portable_transfer_evidence'):
      verify_portable_transfer_reference(dict(proof, answerReceipts=2), origin, digest)

  @requires_archive
  def test_full_system_restore_binds_windows_ordered_items_and_android_restart(self):
    runtime = WORD_BOOK_EVIDENCE/'runtime_v2/local_directory_20261120'
    original = (runtime/'windows-all-package-backup.json').read_bytes()
    previous = json.loads((runtime/'android-all-package-backup.json').read_bytes())['androidDevice']['environment']
    baseline = (json.loads(original), hashlib.sha256(original).hexdigest(), previous)
    proof = json.loads((runtime/'android-windows-system-full-restore.json').read_bytes())
    result = verify_full_system_restore_reference(proof, *baseline)
    self.assertEqual((result['books'], result['ordered_items'], result['source_files']), (967, 2218084, 4074))
    self.assertGreater(result['source_database_bytes'], 2**31)
    self.assertFalse(result['physical_android_device_tested'])
    changed = deepcopy(proof)
    changed['restoredDatabase']['orderedBookEvidenceSha256'] = '0'*64
    with self.assertRaisesRegex(ValueError, 'full_system_restore_content'):
      verify_full_system_restore_reference(changed, *baseline)
    changed = deepcopy(proof)
    changed['reports']['reopened']['pid'] = changed['reports']['confirmed']['pid']
    with self.assertRaisesRegex(ValueError, 'full_system_restore_processes'):
      verify_full_system_restore_reference(changed, *baseline)

    optimized = json.loads((runtime/'android-windows-system-full-restore-optimized.json').read_bytes())
    comparison = verify_full_system_restore_comparison(optimized, proof, *baseline[:2])
    self.assertEqual(comparison['preview_saved_us'], 497786892)
    self.assertEqual(comparison['optimized_confirm_us'], 1122004108)
    self.assertFalse(comparison['system_file_cache_controlled'])
    optimized['storage']['sourceBytes'] += 1
    with self.assertRaisesRegex(ValueError, 'full_system_restore_comparison'):
      verify_full_system_restore_comparison(optimized, proof, *baseline[:2])
    with self.assertRaisesRegex(ValueError, 'full_system_restore_scope'):
      verify_full_system_restore_comparison(proof, proof, *baseline[:2])

  @requires_archive
  def test_staged_restore_compares_matching_avd_runs_and_separates_picker_copy(self):
    root = WORD_BOOK_EVIDENCE/'runtime_v2/local_directory_20261120'
    windows = (root/'windows-all-package-backup.json').read_bytes()
    backup = (json.loads(windows), hashlib.sha256(windows).hexdigest())
    proof = json.loads((root/'android-restore-phases-20261201.json').read_bytes())
    before, after = (proof[key] for key in ('baseline', 'optimized'))
    result = verify_staged_restore_comparison(before, after, *backup)
    self.assertEqual(result['phases']['optimized']['after_copy_to_preview_us'], 1152336695)
    timing = after['pickerTiming']
    timing['grantToPreviewMicros'] = timing['grantToLastStagedPayloadMicros']
    with self.assertRaisesRegex(ValueError, 'staged_restore_phase_timing'):
      verify_staged_restore_comparison(before, after, *backup)
    after['androidDevice']['avdHome'] += '-different'
    with self.assertRaisesRegex(ValueError, 'staged_restore_environment'):
      verify_staged_restore_comparison(before, after, *backup)


  @requires_archive
  def test_real50k_objective_preflight_recomputes_timings_and_queue_identity(self):
    runtime = WORD_BOOK_EVIDENCE/'runtime_v2'
    proof = json.loads((runtime/'real50k-question-types-evidence.json').read_bytes())
    capacity = json.loads((runtime/'real50k_android_20261120/projected-capacity-evidence.json').read_bytes())
    result = verify_question_types_reference(proof, capacity)
    self.assertEqual((result['words'], result['receipts_per_mode']), (50000, 33))
    self.assertFalse(result['physical_display_measured'])
    changed = deepcopy(proof)
    changed['platforms']['android']['cases']['spelling']['advance']['p95Micros'] = 1
    with self.assertRaisesRegex(ValueError, 'real50k_question_types_measurement'):
      verify_question_types_reference(changed, capacity)
    changed = deepcopy(proof)
    changed['platforms']['windows']['cases']['mixed']['orderedItemsSha256'] = '0'*64
    with self.assertRaisesRegex(ValueError, 'real50k_question_types_capture'):
      verify_question_types_reference(changed, capacity)

  @requires_archive
  def test_narrow_android_pair_requires_the_same_avd_storage(self):
    runtime = WORD_BOOK_EVIDENCE/'runtime_v2'
    capacity = json.loads((runtime/'real50k_android_20261120/projected-capacity-evidence.json').read_bytes())
    before = json.loads((runtime/'real50k-question-types-evidence.json').read_bytes())
    del before['platforms']['windows']
    android = before['platforms']['android']
    android['android']['device']['avdHome'] = 'path/to/isolated-avd'
    after = deepcopy(before)
    device = after['platforms']['android']['android']
    device['device']['bootId'] = 'a'*36
    device['apkSha256'] = 'f'*64
    comparison = verify_question_types_layout_comparison(before, after, capacity)
    self.assertEqual(comparison['runs']['baseline']['meaning_choice']['advance_p95_us'], 51472)
    device['device']['avdHome'] = 'path/to/another-isolated-avd'
    with self.assertRaisesRegex(ValueError, 'real50k_choice_layout_comparison'):
      verify_question_types_layout_comparison(before, after, capacity)


if __name__ == '__main__':
  unittest.main()
