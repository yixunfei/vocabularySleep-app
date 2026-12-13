"""Produce the offline PLAN_629 review bundle. Exit 2 for the release hold."""
import argparse
import collections
import json
import pathlib
import re
import zipfile
from hashlib import sha256
from statistics import median

from release_50k_performance import (
    verify_home_ready_reference, verify_profile_repeat_reference, verify_question_types_reference,
)
from release_artifacts import android_artifact, compare_artifact, digest, windows_artifact
from release_current_evidence import add_runtime_checkpoints
from release_local_editorial import verify_local_editorial
from release_local_japanese import verify_japanese_aiko
from release_pdf_review import (
    NOTES_ASSESSMENTS, STORY1_ASSESSMENTS, STORY1_COVERAGE, STORY2_ASSESSMENTS, STORY2_COVERAGE, STORY2_READBACK,
    verify_notes_headwords, verify_story1_assessment, verify_story2_assessment, verify_story2_readback,
)
from release_runtime_evidence import (
    verify_android_backup_roundtrip_reference, verify_catalog_reader_churn_reference,
    verify_full_system_restore_comparison, verify_full_system_restore_reference, verify_portable_transfer_reference,
    verify_selection_process_reference,
)
from release_sources import (
    COLLOCATION_REVIEW, EDITORIAL_LF_BINDINGS, LOCAL_REVIEW, PDF_REVIEW,
    STORY18_ASSESSMENTS, WORD_IT_REVIEW, load, review_sources, verify_story18_assessment,
)


ROOT = pathlib.Path(__file__).resolve().parents[2]
HELD = 2


def artifact_review(platform, path, expected, bundled):
  try:
    read = {'android': android_artifact, 'windows': windows_artifact}[platform]
    return compare_artifact(platform, read(path), expected, bundled)
  except (OSError, ValueError, zipfile.BadZipFile) as error:
    return {'status': 'unreadable_artifact', 'error': str(error)}


def verify_android_ime_reference(ime, manifest):
  if (ime['format'] != 'wordbook.runtime.android-ime.v1'
      or ime['platform'] != 'android' or ime['scope'] != 'offline_emulator'
      or ime['isolated'] is not True or ime['physicalDevice'] is not False
      or ime['releaseAllowed'] is not False or ime['fixtureManifestSha256'] != manifest
      or ime['hostArtifactsRestored'] is not True
      or ime['ime']['mockTextInputRegistered'] is not False
      or ime['phases'].keys() != {'install', 'reopen'}):
    raise ValueError('unexpected_android_ime_review_scope')
  install, reopen = (ime['phases'][phase] for phase in ('install', 'reopen'))
  if (install['sessionId'] != reopen['sessionId'] or install['pid'] == reopen['pid']
      or install['correctFeedback'] is not True or reopen['spellingFieldEmpty'] is not True
      or any((phase['cursor'], phase['database']['bindings'], phase['database']['receipts'])
             != (1, 47, 1) for phase in (install, reopen))):
    raise ValueError('unexpected_android_ime_recovery')


def verify_android_acceptance_reference(build, run, closed, run_sha256, manifest):
  expected_package = 'group.zn.xianyushengxi.lexiconacceptance'
  apk = run['apk']
  device = apk['device']
  architecture = {'x64': ('x86_64', 62), 'arm64': ('arm64-v8a', 183)}
  if (build['format'] != 'wordbook.android-acceptance-restore-build.v2'
      or run['format'] != 'wordbook.android-acceptance-restore-run.v2'
      or closed['format'] != 'wordbook.android-acceptance-closed-databases.v1'
      or any(record['physicalAndroidDeviceTested'] is not False or record['releaseAllowed'] is not False
             for record in (build, run, closed, apk))
      or any(record['realUserMigrationAllowed'] is not False for record in (build, run, closed))
      or build['applicationId'] != expected_package or apk['applicationId'] != expected_package
      or apk['debuggable'] is not True or device['scope'] != 'isolated_android_emulator_preflight'
      or device['abi'] != 'x86_64' or not device['avd']
      or run['packageSha256'] != manifest or closed['packageHashes']['manifest.json'] != manifest
      or closed['runSha256'] != run_sha256):
    raise ValueError('unexpected_android_acceptance_review_scope')
  apks = {artifact['arch']: artifact for artifact in build['apk']}
  if (len(build['apk']) != len(architecture) or apks.keys() != architecture.keys()
      or apks['x64']['sha256'] != apk['apkSha256'] or build['hostArtifactsPreserved'] is not True
      or len({artifact['certificateSha256'] for artifact in apks.values()}) != 1
      or any(not re.fullmatch(r'[a-f0-9]{64}', artifact[key]) for artifact in apks.values()
             for key in ('sha256', 'certificateSha256', 'pickerCacheDexSha256'))):
    raise ValueError('unexpected_android_acceptance_build')
  for arch, (abi, machine) in architecture.items():
    members = build['nativeMembers'][arch]
    if members['kernelBytes'] <= 0 or members['libraries'].keys() != {'flutter', 'fjs'} or any(
        lib['abi'] != abi or lib['machine'] != machine or lib['bytes'] <= 0
        for lib in members['libraries'].values()):
      raise ValueError('unexpected_android_acceptance_build')
  phases = run['phases']
  boot, installed_apk = run['bootId'], run['installedApkSha256']
  if (not re.fullmatch(r'[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}', boot)
      or boot != closed['bootId'] or installed_apk != closed['installedApkSha256']
      or installed_apk != apk['apkSha256']
      or any(stage['installedApkSha256'] != installed_apk for stage in phases)):
    raise ValueError('unexpected_android_acceptance_installed_apk')
  names = ['prepare', 'verify', 'verify_again']
  if ([stage['phase'] for stage in phases] != names
      or len({stage['ready']['pid'] for stage in phases if stage['ready']['pid'] > 0}) != 3
      or any(stage['ready']['pid'] != stage['restore']['pid'] or stage['restore']['generation'] != 2
             or stage['ready']['words'] != 47 or stage['ready']['canonical'] is not True for stage in phases)
      or [stage['restore']['cursorAtOpen'] for stage in phases[1:]] != [1, 2]
      or closed['orderedBindings'] != 47 or closed['matchedWindowsPronunciationBindings'] != 2
      or [closed['archives'][phase]['selected']['cursor'] for phase in names] != [1, 2, 2]):
    raise ValueError('unexpected_android_acceptance_restore')
  return {'scope': 'isolated_android_emulator_restore', 'phases': 3, 'ordered_bindings': 47,
          'installed_apk_sha256': installed_apk, 'physical_android_device_tested': False}


def verify_android_audio_reference(audio, manifest, expected_format='wordbook.runtime.android-audio.v1'):
  if (audio['format'] != expected_format
      or audio['platform'] != 'android' or audio['scope'] != 'offline_emulator_audio'
      or audio['isolated'] is not True or audio['physicalDevice'] is not False
      or audio['releaseAllowed'] is not False or audio['fixtureManifestSha256'] != manifest
      or audio['hostArtifactsRestored'] is not True
      or audio['phases'].keys() != {'install', 'reopen'}):
    raise ValueError('unexpected_android_audio_review_scope')
  install, reopen = (audio['phases'][phase] for phase in ('install', 'reopen'))
  if install['pid'] == reopen['pid'] or install['studyItemId'] != reopen['studyItemId']:
    raise ValueError('unexpected_android_audio_identity')
  for phase in (install, reopen):
    if (phase['database']['bindings'] != 47 or len(phase['androidSpeechTracks']) != 3
        or phase['installedEnUs'] is not True
        or any(phase['windows'][name]['aboveFloor'] < 3
               for name in ('preview', 'queue', 'resume'))
        or any(phase['windows'][name]['aboveFloor'] != 0
               for name in ('baselineQuiet', 'pausedQuiet', 'stoppedQuiet'))):
      raise ValueError('unexpected_android_audio_signal')


def verify_android_voice_reference(audio, manifest):
  verify_android_audio_reference(audio, manifest, 'wordbook.runtime.android-voice.v1')
  install, reopen = (audio['phases'][phase] for phase in ('install', 'reopen'))
  selected = install['selectedVoice']
  if (selected != reopen['selectedVoice'] or not selected['name']
      or selected['locale'] != 'en-US' or selected['network_required'] != '0'):
    raise ValueError('unexpected_android_voice_selection')
  for phase in (install, reopen):
    applied = phase['appliedVoice']
    if (selected['name'] == phase['defaultVoice']['name']
        or phase['database']['localVoice'] != selected['name']
        or applied.keys() != {'preview', 'queue', 'resume'}
        or any((voice['name'], voice['locale'], voice['network_required'])
               != (selected['name'], selected['locale'], '0')
               for voice in applied.values())):
      raise ValueError('unexpected_android_voice_application')


def verify_android_rollback_reference(evidence, windows_sha256, *, interrupted=False):
  samples = evidence['samples']
  version = 'interrupted.v1' if interrupted else 'v1'
  if (evidence['format'] != f'lexicon.android-historical-rollback.{version}'
      or evidence['source_definition_evidence_sha256'] != windows_sha256
      or evidence['restored_host_debug_artifacts'] != 3
      or evidence['real_user_migration_allowed'] is not False
      or evidence['release_allowed'] is not False
      or [sample['schema_version'] for sample in samples] != [7, 9]):
    raise ValueError('unexpected_android_rollback_review_scope')
  for sample in samples:
    device, stages = sample['device'], sample['stages']
    if (device['offline'] is not True or device['physicalAndroidDevice'] is not False
        or not device['serial'].startswith('emulator-')
        or [(s['phase'], s['generation']) for s in stages] != [
            ('legacy', 1), ('forward', 2), ('prepare', 3), ('resume', 3), ('verify', 3)]
        or len({stage['pid'] for stage in stages}) != 5
        or sample['word_ids'] != [11, 29] or sample['task_word_id'] != 29
        or len(sample['answer_receipts']) != 4 or sample['delta_changed_tables'] <= 0
        or not 0 < sample['wal']['answer_commit'] < sample['wal']['final_commit']):
      raise ValueError('unexpected_android_rollback_state')
    if interrupted:
      cut = sample.get('interruption')
      if (not isinstance(cut, dict) or cut['killed_pid'] <= 0
          or cut['killed_pid'] in {stage['pid'] for stage in stages} or cut['signal'] != 9
          or cut['phase_runner_exit'] == 0 or cut['recovered_pid'] != stages[1]['pid']
          or not 0 < cut['sealed_prefix_bytes'] <= cut['wal_bytes']
          or cut['recovered_global_commit'] != sample['wal']['answer_commit']
          or cut['receipt_sha256'] != sample['answer_receipts']['rollback-process-historical/0']):
        raise ValueError('unexpected_android_wal_interruption')


def verify_real50k_migration_reference(evidence):
  if (evidence['format'] != 'wordbook.real50k-adoption-resume-evidence.v1'
      or evidence['platform'] != 'windows' or evidence['isolated'] is not True
      or evidence['real_user_migration_allowed'] is not False
      or evidence['release_allowed'] is not False
      or evidence['redistribution_allowed'] is not False):
    raise ValueError('unexpected_real50k_review_scope')
  proof = evidence['proof']
  cut, main, verified = (proof[k] for k in ('stopped_process', 'main_resume', 'main_independent'))
  adopted, selected = (proof[k] for k in ('owned_root_resume', 'owned_root_selection'))
  selection, independent = selected['selection'], selected['independent']
  if (cut['phase'] != 'adopting' or not 0 < cut['committed_references'] < 50000
      or main['started_from_references'] != cut['committed_references']
      or main['started_from_sha256'] != cut['closed_candidate_sha256']
      or main['ready_sha256'] != verified['target_sha256']
      or main['switch_allowed'] is not False or adopted['switch_allowed'] is not False
      or verified['phase'] != 'references_ready' or verified['events'] != 100000
      or (main['adopted_references'], adopted['adopted_references'], independent['references']) != (50000,) * 3
      or verified['receipt_sha256'] != cut['receipt_sha256']
      or independent['receipt_sha256'] != cut['receipt_sha256']
      or selection['generation'] != 2 or independent['generation'] != 2
      or not selection['ready_sha256'] == adopted['ready_sha256'] == independent['canonical_sha256']
      or independent['sealed_legacy_sha256'] != selection['legacy_sha256']
      or (cut['cursor'], verified['cursor'], independent['archive_cursor']) != (2, 2, 2)):
    raise ValueError('unexpected_real50k_forward_state')
  operation = proof['owned_root_operations']
  writes, write_check, replay, replay_check = (operation[k] for k in (
    'forward_write', 'forward_write_independent', 'forward_replay', 'forward_replay_independent'))
  tables = replay_check['matching_typed_tables']
  if (len(writes['receipt_sha256']) != 3 or writes['receipt_sha256'][:2] != independent['receipt_sha256']
      or write_check['receipt_sha256'] != writes['receipt_sha256'] or writes['cursor'] != 3
      or writes['application_sha256'] != write_check['application_sha256']
      or writes['application_sha256'] != replay_check['closed_live_bytes_sha256']
      or writes['application_sha256'] != replay_check['replay_bytes_sha256']
      or writes['terminal_fingerprint'] != replay['fingerprint']
      or writes['terminal_fingerprint'] != replay_check['terminal_fingerprint']
      or not 0 < writes['commits'] == replay['commits'] == replay_check['commits']
      or len(write_check['wal_commit_frames']) != writes['commits']
      or not re.fullmatch(r'[a-f0-9]{64}', write_check['committed_wal_sha256'])
      or len(tables) != 53 or tables['practice_answer_receipts'] != 3
      or tables['legacy_adoption_practice_words'] != 50000):
    raise ValueError('unexpected_real50k_replay_state')
  summary = {'scope': 'isolated_windows_50k_replay', 'references': 50000,
             'generations': [1, 2], 'wal_commits': writes['commits'], 'matching_typed_tables': len(tables)}
  rejection = operation.get('rejected_roundtrip')
  if rejection is not None:
    missing = rejection['missing_fields']
    if (rejection['reason'] != 'legacy_fields_missing_after_replacing_edit_operations'
        or rejection['word_id'] != writes['edited_word_id']
        or rejection['selection']['generation'] != 3 or rejection['selection']['cursor'] != 4
        or rejection['selection']['original_receipts_sha256'] != writes['receipt_sha256']
        or rejection['original_count'] - rejection['preserved_count'] != len(missing)
        or {row['key'] for row in missing} != {'normalized_word', 'source', 'source_entry'}
        or any(row['word_id'] != rejection['word_id'] for row in missing)
        or 'roundtrip_independent' in operation):
      raise ValueError('unexpected_real50k_rejected_rollback_state')
    summary['roundtrip_review'] = 'retained_field_check_failed'
  if 'rollback_selection' in operation or 'roundtrip_independent' in operation:
    verify_real50k_rollback_reference(operation, independent)
    summary.update(scope='isolated_windows_50k_roundtrip', generations=[1, 2, 3],
                   preserved_legacy_field_ids=operation['roundtrip_independent']['preserved_legacy_field_ids'])
  return summary


def verify_real50k_rollback_reference(operation, forward):
  keys = ('rollback_ready', 'rollback_selection', 'roundtrip_independent', 'forward_write', 'forward_write_independent')
  if not all(key in operation for key in keys):
    raise ValueError('unexpected_real50k_rollback_state')
  ready, selected, proof, writes, write_check = (operation[key] for key in keys)
  receipts = proof['retained_receipt_sha256']
  protected_tables = ['notes', 'todos', 'timer_records', 'downloaded_ambient_sounds', 'practice_session_queue']
  if (proof['format'] != 'wordbook.real50k-isolated-roundtrip-independent.v1'
      or ready['isolated'] is not True or selected['generation'] != 3 or proof['phases'] != [1, 2, 3]
      or proof['cursors'] != [2, 3, 4] or selected['cursor'] != 4
      or proof['references'] != 50000 or proof['wal_commits'] != writes['commits']
      or proof['preserved_legacy_field_ids'] != 241895
      or set(proof['preserved_application_tables']) != set(protected_tables)
      or selected['database_sha256'] != proof['rollback_sha256']
      or not proof['canonical_sha256'] == ready['canonical_sha256'] == writes['application_sha256']
      or proof['sealed_legacy_sha256'] != forward['sealed_legacy_sha256']
      or proof['retained_original_legacy_sha256'] != forward['original_legacy_snapshot_sha256']
      or proof['definition_sha256'] != write_check['definition_sha256']
      or proof['applied_task_word_id'] != writes['task_word_id'] or proof['edited_word_id'] != writes['edited_word_id']
      or receipts['legacy'] != forward['receipt_sha256']
      or not receipts['canonical'] == receipts['rollback'][:3] == selected['original_receipts_sha256'] == writes['receipt_sha256']
      or len(receipts['rollback']) != 4 or any(not re.fullmatch(r'[a-f0-9]{64}', receipt) for receipt in receipts['rollback'])):
    raise ValueError('unexpected_real50k_rollback_state')


def verify_offline_directory_reference(windows, android, supplement):
  source = supplement['source']
  governance = supplement['ledger_after']
  fixture = windows['fixtureSha256']
  device = android['androidDevice']
  if (windows['scope'] != android['scope'] or windows['scope']['books'] != 967
      or windows['scope']['packages'] != 967 or windows['scope']['held'] != 0
      or windows['scope']['packagedItems'] != governance['items']
      or device['physicalAndroidDevice'] is not False
      or (device['airplaneMode'], device['wifi'], device['mobileData']) != ('1', '0', '0')):
    raise ValueError('unexpected_offline_directory_review_scope')
  installed = {}
  for platform, proof, version in (
      ('windows', windows, 'wordbook.p6.offline-directory-word-it-windows.v1'),
      ('android', android, 'wordbook.p6.offline-directory-word-it.v1')):
    if (proof['format'] != version or proof['platform'] != platform
        or proof['releaseAllowed'] is not False or proof['realUserMigrationAllowed'] is not False
        or proof['governanceSha256'] != governance['sha256'] or proof['fixtureSha256'] != fixture):
      raise ValueError('unexpected_offline_directory_review_scope')
    application = proof['application']
    runs = application['runs']
    if (application['integrity'] != 'ok' or runs.keys() != {'install', 'reopen'}
        or len({run['pid'] for run in runs.values()}) != 2
        or len(application['installed']) != 3
        or any(run['phase'] != phase or run['platform'] != platform or run['pid'] <= 0
               or run['catalogSha256'] != fixture or run['localPackages'] != 967 for phase, run in runs.items())):
      raise ValueError('unexpected_offline_directory_runtime')
    installed[platform] = {row['bookId']: row for row in application['installed']}
  word_it = installed['windows'].get(source['book_id'])
  if (installed['windows'] != installed['android'] or len(installed['windows']) != 3
      or word_it is None or word_it['packageSha256'] != source['package_manifest_sha256']
      or word_it['installedItems'] != source['supplemental_entries'] + 1
      or sum(row['installedItems'] for row in installed['windows'].values()) != 25967):
    raise ValueError('unexpected_offline_directory_identity')


def verify_collocation_directory_reference(proof, review, review_sha256, previous_fixture):
  refresh, windows, android = (proof[key] for key in ('refresh', 'windows', 'android'))
  fixture = refresh['fixtureSha256']
  scope = refresh['scope']
  ledger = review['ledger_after']
  device = proof['androidDevice']
  if (proof['format'] != 'wordbook.p6.offline-directory-collocations.v1'
      or refresh['format'] != 'wordbook.p6.directory-collocation-refresh.v1'
      or refresh['previousFixtureSha256'] != previous_fixture
      or fixture == previous_fixture
      or refresh['previousGovernanceSha256'] != review['ledger_before']['sha256']
      or refresh['p3EvidenceSha256'] != review_sha256 or refresh['governanceSha256'] != ledger['sha256']
      or refresh['changedPackages'] != len(review['sources'])
      or refresh['changedPackages'] + refresh['unchangedPackages'] != scope['packages']
      or (refresh['reviewedEntries'], refresh['reviewedItems']) !=
         (review['revised_entry_count'], review['reviewed_row_count'])
      or (scope['books'], scope['packages'], scope['held'], scope['packagedItems']) != (967, 967, 0, ledger['items'])
      or device['fixtureSha256'] != fixture or device['physicalAndroidDevice'] is not False
      or not device['serial'].startswith('emulator-')
      or (device['airplaneMode'], device['wifi'], device['mobileData']) != ('1', '0', '0')
      or proof['stagedFiles'] != scope['filesVerified'] + 1 or proof['restoredHostDebugArtifacts'] != 3):
    raise ValueError('unexpected_collocation_directory_scope')
  fields = ('bookId', 'position', 'itemId', 'entryId', 'lemma', 'meaning', 'revision')
  expected = [{field: row[field] for field in fields} for row in refresh['reviewedGlosses']]
  item_ids = {row['itemId'] for row in expected}
  entry_ids = {(row['bookId'], row['entryId']) for row in expected}
  if (len(expected) != 8 or len(item_ids) != 8 or len(entry_ids) != 7
      or len({row['bookId'] for row in expected}) != 2
      or any(row['revision'] == row['previousRevision'] or row['lemma'] not in review['terms']
             or row['meaning'] != review['terms'][row['lemma']][0] for row in refresh['reviewedGlosses'])):
    raise ValueError('unexpected_collocation_directory_samples')
  for report in (proof, refresh, windows, android):
    if report['realUserMigrationAllowed'] is not False or report['releaseAllowed'] is not False:
      raise ValueError('unexpected_collocation_directory_scope')
  for platform, report in (('windows', windows), ('android', android)):
    app = report['application']
    runs = app['runs']
    if (report['format'] != 'wordbook.p6.offline-directory.v1' or report['scope'] != scope
        or report['platform'] != platform or report['fixtureSha256'] != fixture
        or report['governanceSha256'] != ledger['sha256'] or app['integrity'] != 'ok'
        or runs.keys() != {'install', 'reopen'} or len({run['pid'] for run in runs.values()}) != 2
        or app['reviewedGlosses'] != expected or len(app['installed']) != 4
        or any(run['phase'] != phase or run['platform'] != platform or run['pid'] <= 0
               or run['catalogSha256'] != fixture or run['localPackages'] != 967
               or run['reviewedGlosses'] != expected for phase, run in runs.items())):
      raise ValueError('unexpected_collocation_directory_runtime')
  installed = windows['application']['installed']
  if (installed != android['application']['installed']
      or len({row['bookId'] for row in installed}) != 4
      or not {row['bookId'] for row in expected} <= {row['bookId'] for row in installed}
      or sum(row['installedItems'] for row in installed) != 27538
      or proof['extractedFiles'] != sum(row['byteIdenticalFiles'] for row in installed) + 3):
    raise ValueError('unexpected_collocation_directory_identity')


def verify_directory_update_reference(proof, directory):
  if (proof['format'] != 'wordbook.p4.directory-version-cross-platform.v1'
      or proof['releaseAllowed'] is not False or proof['realUserMigrationAllowed'] is not False
      or proof['restoredHostDebugArtifacts'] != 3):
    raise ValueError('unexpected_directory_update_scope')
  refresh = directory['refresh']
  device = proof['androidDevice']
  if (device['physicalAndroidDevice'] is not False or not device['serial'].startswith('emulator-')
      or device['fixtureSha256'] != refresh['fixtureSha256']
      or (device['airplaneMode'], device['wifi'], device['mobileData']) != ('1', '0', '0')
      or proof['stagedFiles'] != [refresh['scope']['filesVerified'] + 1] * 2):
    raise ValueError('unexpected_directory_update_device')
  samples = [row for row in refresh['reviewedGlosses'] if row['bookId'] == proof['bookId']]
  expected = [(row['revision'], row['meaning']) for row in samples]
  if len(expected) != 7:
    raise ValueError('unexpected_directory_update_scope')
  runtime = []
  for platform in ('windows', 'android'):
    result = proof[platform]
    if (result['format'] != 'wordbook.p4.directory-version-update.v1'
        or result['platform'] != platform or result['integrity'] != 'ok' or result['items'] != 1571
        or result['bookId'] != proof['bookId'] or result['fixtureSha256'] != refresh['fixtureSha256']
        or result['baselineSha256'] != refresh['previousFixtureSha256']
        or result['realUserMigrationAllowed'] is not False or result['releaseAllowed'] is not False):
      raise ValueError('unexpected_directory_update_scope')
    runs = result['runs']
    if ([run['phase'] for run in runs] != ['install', 'reopen']
        or len({run['pid'] for run in runs if run['pid'] > 0}) != 2
        or any(run['generation'] != 2 or run['timesPlayed'] != 7 or run['fixedMeaning'] != '无'
               or not run['note'] or run['originalPackageId'] == run['packageId']
               or [(row['revision'], row['meaning']) for row in run['details']] != expected
               for run in runs)
        or any(runs[0][key] != runs[1][key] for key in
               ('wordbookId', 'wordId', 'snapshotId', 'originalPackageId', 'packageId', 'note', 'details'))):
      raise ValueError('unexpected_directory_update_runtime')
    runtime.append((result['orderedIdentitySha256'], runs[0]['originalPackageId'], runs[0]['packageId']))
  if runtime[0] != runtime[1]:
    raise ValueError('unexpected_directory_update_identity')


def verify_directory_interruption_reference(proof, reference, *, platform='windows'):
  scenarios = proof['scenarios']
  if (proof['format'] != 'wordbook.p4.directory-update-interruption.v1'
      or proof['platform'] != platform or proof['reviewedGlosses'] != 7
      or proof['releaseAllowed'] is not False or proof['realUserMigrationAllowed'] is not False
      or set(scenarios) != {'before-receipt', 'after-commit'}
      or any(proof[key] != reference[key] for key in ('bookId', 'baselineSha256', 'fixtureSha256', 'items'))):
    raise ValueError('unexpected_directory_interruption_scope')
  book = reference['runs'][0]
  count, new = reference['items'], book['packageId']
  committed = dict(packageId=new, generation=2, completedJobs=2, receipts=[[1, 2, new, 0, count, 0, 0, 0]])
  previous = dict(packageId=book['originalPackageId'], generation=1, completedJobs=1, receipts=[])
  pids = set()
  for point, phase, expected in (('before-receipt', 'retry', previous), ('after-commit', 'committed', committed)):
    case = scenarios[point]
    hit, reopened = case['breakpoint'], case['reopened']
    initial, final = case['atBreakpoint'], case['afterReopen']
    ordered = initial['orderedIdentitiesSha256']
    hashes = (ordered, case['crashLogSha256'], reopened['reportSha256'], reopened['logSha256'],
              reopened['databaseSha256'])
    if (initial != dict(expected, orderedIdentitiesSha256=ordered)
        or final != dict(committed, orderedIdentitiesSha256=ordered)
        or reopened['orderedContentSha256'] != reference['orderedIdentitySha256']
        or reopened['phase'] != phase or hit['point'] != point
        or type(hit['line']) is not int or hit['line'] < 1 or not re.fullmatch(r'isolates/\d+', hit['worker'])
        or hit['script'] != 'package:vocabulary_sleep_app/src/services/lexicon_application_update_v2.dart'
        or type(case['interruptedExit']) is not int or case['interruptedExit'] == 0
        or any(not re.fullmatch(r'[0-9a-f]{64}', value) for value in hashes)):
      raise ValueError('unexpected_directory_interruption_boundary')
    pids.update(pid for pid in (hit['pid'], reopened['pid']) if type(pid) is int and pid > 0)
  if len(pids) != 4:
    raise ValueError('unexpected_directory_interruption_processes')
  return dict(scope=f'isolated_{platform}_directory_update_interruption', scenarios=len(scenarios), items=count)


def verify_android_directory_interruption_reference(proof, reference):
  report = verify_directory_interruption_reference(proof, reference, platform='android')
  device = proof['device']
  if (device['physicalAndroidDevice'] is not False or not re.fullmatch(r'emulator-\d+', device['serial'])
      or not device['avd'] or (device['airplaneMode'], device['wifi'], device['mobileData']) != ('1', '0', '0')
      or proof['restoredDebugArtifacts'] != 4 or proof['stagedFiles'] != [5, 5]
      or proof['emulatorClosed'] is not True):
    raise ValueError('unexpected_directory_interruption_android_device')
  database = 'support/vocabulary.db'
  run = reference['runs'][0]
  for phase, case in proof['scenarios'].items():
    observer, closed = case['observerSha256'], case['closedFilesSha256']
    phase_report = f"directory-update-{'retry' if phase == 'before-receipt' else 'committed'}.json"
    if (database not in observer or observer.keys() - {database, database+'-wal'} or len(closed) != 12
        or closed.get(database) != case['reopened']['databaseSha256']
        or closed.get(phase_report) != case['reopened']['reportSha256']
        or 'lexicon-runtime.sqlite' not in closed
        or any(closed.get(f'content/versions/{proof["bookId"]}/{version}/manifest.json') != version
               for version in (run['originalPackageId'], run['packageId']))
        or any(not re.fullmatch(r'[0-9a-f]{64}', value) for value in (*observer.values(), *closed.values()))):
      raise ValueError('unexpected_directory_interruption_android_capture')
  return dict(report, physical_android_device_tested=False)


def verify_android_directory_picker_reference(proof, reference):
  device, picker = proof['device'], proof['picker']
  if (device['physicalAndroidDevice'] is not False
      or not re.fullmatch(r'emulator-\d+', device['serial']) or not device['avd']
      or proof['releaseAllowed'] is not False or proof['realUserMigrationAllowed'] is not False
      or any(proof[key] != reference[key] for key in ('format', 'platform', 'integrity', 'bookId',
             'baselineSha256', 'fixtureSha256', 'items', 'orderedIdentitySha256'))
      or any(picker[key] is not True for key in
             ('cancelled', 'invalidManifestRejected', 'nativeCacheReleased', 'sourceMovedBeforeConfirm'))):
    raise ValueError('unexpected_android_directory_picker_scope')
  runs, archived = proof['runs'], proof['closedFilesSha256']
  if ([run['phase'] for run in runs] != ['install', 'reopen']
      or len({run['pid'] for run in runs if type(run['pid']) is int and run['pid'] > 0}) != 2
      or runs[0].get('entryPoint') != 'android-system-directory-picker'
      or any(runs[0][key] != runs[1][key] for key in ('wordbookId', 'wordId', 'snapshotId', 'details'))):
    raise ValueError('unexpected_android_directory_picker_runs')
  for run, original in zip(runs, reference['runs'], strict=True):
    if (any(run[key] != original[key] for key in ('platform', 'generation', 'timesPlayed', 'fixedMeaning',
           'fixtureSha256', 'originalPackageId', 'packageId', 'note'))
        or [(row['revision'], row['meaning']) for row in run['details']]
        != [(row['revision'], row['meaning']) for row in original['details']]
        or archived.get(f"directory-update-{run['phase']}.json") != run['reportSha256']
        or not re.fullmatch(r'[0-9a-f]{64}', run['logSha256'])):
      raise ValueError('unexpected_android_directory_picker_runs')
  folder = f"content/versions/{proof['bookId']}"
  current, previous = runs[0]['packageId'], runs[0]['originalPackageId']
  selected = picker['selectedPayloadSha256']
  if (set(selected) != {'manifest.json', 'content.sqlite', 'entries-00000.jsonl.gz', 'items-00000.jsonl.gz'}
      or selected['manifest.json'] != current or archived.get(f'{folder}/{previous}/manifest.json') != previous
      or len(archived) != 11 or archived.get('support/vocabulary.db') != proof['databaseSha256']
      or any(archived.get(f'{folder}/{current}/{name}') != digest for name, digest in selected.items())
      or len(picker['windowsSha256']) < 9
      or any(not re.fullmatch(r'[0-9a-f]{64}', value) for value in
             (*archived.values(), *picker['windowsSha256'].values()))):
    raise ValueError('unexpected_android_directory_picker_capture')
  return dict(scope='offline_emulator_system_directory_picker', processes=len(runs),
              items=proof['items'], physical_android_device_tested=False)


def verify_native_package_media_reference(proof):
  windows, android = proof['windows'], proof['android']
  package, book, files = proof['packageId'], proof['bookId'], proof['sourceFilesSha256']
  media_files = {name: digest for name, digest in files.items() if name.startswith('media-')}
  if (proof['format'] != 'wordbook.p4.package-media-native.v1'
      or proof['releaseAllowed'] is not False or proof['realUserMigrationAllowed'] is not False
      or proof['syntheticFixture'] is not True or proof['speakerCaptured'] is not False
      or files.get('manifest.json') != package or len(media_files) != 2
      or files.keys() - media_files.keys() != {'manifest.json', 'content.sqlite',
             'entries-00000.jsonl.gz', 'items-00000.jsonl.gz'}
      or {name.rsplit('.', 1)[-1] for name in media_files} != {'png', 'wav'}
      or any(not re.fullmatch(r'[a-f0-9]{64}', digest) for digest in files.values())
      or any(not name.startswith(f'media-{digest}.') for name, digest in media_files.items())):
    raise ValueError('unexpected_native_package_media_scope')
  for platform, result, first_phase in (('windows', windows, 'install'),
                                        ('android', android, 'android-picker')):
    runs = result['runs']
    if ([run['phase'] for run in runs] != [first_phase, 'reopen']
        or len({run['pid'] for run in runs if type(run['pid']) is int and run['pid'] > 0}) != 2
        or any(run['platform'] != platform or run['packageId'] != package
               or run['audioCompleted'] is not True or run['decodedImage'] != [16, 16]
               or run['elapsedMs'] < 2000 for run in runs)
        or any(runs[0][key] != runs[1][key] for key in ('wordId', 'studyId'))):
      raise ValueError('unexpected_native_package_media_runs')
  archived = android['archivedSha256']
  if (windows['sourceRemovedBeforeReopen'] is not True or windows['contentSha256'] != files
      or windows['integrity'] != 'ok' or android['bookId'] != book
      or android['sourceMovedBeforeConfirm'] is not True or android['nativeCacheReleased'] is not True
      or android['physicalAndroidDevice'] is not False or android['emulatorClosed'] is not True
      or android['restoredHostDebugArtifacts'] != 4
      or 'support/vocabulary.db' not in archived
      or any(archived.get(f'content/versions/{book}/{package}/{name}') != digest
             for name, digest in files.items())):
    raise ValueError('unexpected_native_package_media_capture')
  return dict(scope='offline_package_png_and_pcm', platforms=2, processes=4,
              physical_android_device_tested=False, speaker_captured=False)


def verify_android_large_media_reference(proof, windows):
  run = proof['run']
  files = proof['packageFilesSha256']
  if (proof['format'] != 'wordbook.p6.android-large-media.v1'
      or not re.fullmatch(r'emulator-[0-9]+', proof['device']) or proof['abi'] != 'x86_64'
      or proof['physicalAndroidDevice'] is not False or proof['emulatorClosed'] is not True
      or proof['realUserMigrationAllowed'] is not False or proof['releaseAllowed'] is not False
      or proof['restoredHostDebugArtifacts'] != 4 or run['platform'] != 'android'
      or run['packageId'] != windows['packageId'] or run['mediaBytes'] != windows['mediaBytes']
      or files != windows['fileSha256'] or files.get('manifest.json') != run['packageId']):
    raise ValueError('unexpected_android_large_media_scope')
  archive = proof['capturedSha256']
  if (set(archive) != {'benchmark.json', 'support/vocabulary.db'}
      or any(not re.fullmatch(r'[0-9a-f]{64}', value)
             for value in (*archive.values(), proof['flutterLogSha256']))
      or proof['closedDatabase'] != {'foreignKeyViolations': 0, 'integrity': 'ok',
                                    'pinnedItems': 1, 'pinnedOrdinal': 2, 'wordReferences': 10}):
    raise ValueError('unexpected_android_large_media_database')
  entries = ('plain', 'attached', 'pinned', 'large-0')
  samples = run['samples']
  if ([(row['entry'], row['sample']) for row in samples]
      != [(entry, sample) for entry in entries for sample in range(7)]
      or any(type(value) is not int or value <= 0
             for value in (run['pid'], run['installElapsedUs'], *(row['elapsedUs'] for row in samples)))):
    raise ValueError('unexpected_android_large_media_samples')
  medians = {entry: median(row['elapsedUs'] for row in samples if row['entry'] == entry)
             for entry in entries}
  if medians != proof['medianUs']:
    raise ValueError('unexpected_android_large_media_medians')
  return dict(scope='offline_emulator_content_worker_first_read', samples=len(samples),
              package_sha256=run['packageId'], physical_android_device_tested=False)


def verify_sqlite_capacity_reference(proof):
  if (proof['format'] != 'wordbook.p5.sqlite-page-limit.v1'
      or proof['platform'] != 'windows' or proof['scope'] != 'isolated_application_copy'
      or proof['sqlitePrimaryResultCode'] != 13
      or any(proof[key] is not False for key in ('deviceDiskFullTested', 'physicalPowerLossTested',
                                               'realUserMigrationAllowed', 'releaseAllowed'))):
    raise ValueError('unexpected_sqlite_capacity_scope')
  if (proof['faultPoints'] != {
        'initialize': dict(committedGenerationsAfterFailure=[], retriedGeneration=1),
        'adoptSecondBatch': dict(committedReferencesAfterFailure=1, committedEventsAfterFailure=2,
                                activeAfterFailure=False, referencesAfterRetry=2),
        'forwardReceipt': dict(retainedGeneration=1, retainedReceipts=0, retriedGeneration=2),
        'rollbackReceipt': dict(retainedGeneration=2, retainedReceipts=1, retriedGeneration=3),
      }
      or any(proof[key] is not True for key in ('preservedInputs', 'confirmedRequestsExactlyOnce',
                                              'postForwardSettingPreserved'))
      or set(proof['logSha256']) != {'baseline.log', 'final-regression.log'}
      or any(not re.fullmatch(r'[0-9a-f]{64}', digest) for digest in proof['logSha256'].values())):
    raise ValueError('unexpected_sqlite_capacity_recovery')
  return dict(scope='windows_isolated_sqlite_page_limit', result_code=13, fault_points=4,
              device_disk_full_tested=False, physical_power_loss_tested=False)


def verify_android_filesystem_full_reference(proof):
  device = proof['device']
  if (proof['format'] != 'wordbook.p5.android-filesystem-enospc.v1'
      or proof['isolated'] is not True or device['kernelQemu'] != '1'
      or (device['airplane'], device['wifi'], device['data']) != ('1', '0', '0')
      or proof['native']['avd'] != device['avd']
      or any(proof[key] is not False for key in ('physicalDevice', 'powerLossTested',
                                               'realUserMigrationAllowed', 'releaseAllowed'))):
    raise ValueError('unexpected_android_filesystem_full_scope')
  native = proof['native']
  phases = ('initialization', 'adoption', 'forward', 'rollback')
  if any((native[phase]['availableDuringBytes'], native[phase]['writeErrno'],
          native[phase]['sqliteResultCode']) != (0, 28, 13)
         or min(native[phase]['availableBeforeBytes'], native[phase]['availableAfterBytes']) <= 0
         or not native[phase]['failedSql'] for phase in phases):
    raise ValueError('unexpected_android_filesystem_full_fault')
  checked = proof['checked']
  if (checked['integrity'] != 'ok' or checked['finalGeneration'] != 3
      or checked['uncommittedLedgerGenerations'] != [1, 2]
      or (checked['adoptionPrefixWords'], checked['replayedAdoptionWords']) != (1, 1)
      or checked['preservedWordIds'] != native['restoredWordIds']
      or checked['retainedRequests'] != [native[phase]['request'] for phase in ('forward', 'rollback')]
      or len(set(checked['retainedRequests'])) != 2):
    raise ValueError('unexpected_android_filesystem_full_recovery')
  return dict(scope='offline_emulator_filesystem_enospc', fault_points=len(phases),
              operating_system_errno=28, sqlite_result_code=13, final_generation=3,
              physical_android_device_tested=False, physical_power_loss_tested=False)


def verify_projected_50k_reference(windows, android):
  for platform, proof in (('windows', windows), ('android', android)):
    if (proof['format'] != 'wordbook.projected-real50k.native.v1'
        or proof['platform'] != platform or proof['isolated'] is not True
        or proof['releaseAllowed'] is not False or proof['realUserMigrationAllowed'] is not False
        or proof['packageFiles']['manifest.json'] != proof['packageSha256']
        or set(proof['models']) != {'legacy', 'canonical'}):
      raise ValueError('unexpected_projected_50k_scope')
    pids = set()
    for model in proof['models'].values():
      closed = model['closedDatabase']
      phases = model['phases']
      if (set(phases) != {'install', 'reopen'} or closed['integrity'] != 'ok'
          or (closed['words'], closed['queue'], closed['receipts'], closed['events'],
              closed['foreignKeyErrors']) != (50000, 50000, 2, 2, 0)
          or model['persistedBytes'] != sum(model['storageBytes'].values())):
        raise ValueError('unexpected_projected_50k_database')
      pids.update(phase['pid'] for phase in phases.values())
    old, new = (proof['models'][mode] for mode in ('legacy', 'canonical'))
    limit = old['persistedBytes'] * 3 // 5
    if (len(pids) != 4 or min(pids) < 1 or new['persistedBytes'] > limit
        or proof['comparison']['fortyPercentMaximum'] != limit
        or proof['comparison']['gatePassed'] is not True
        or (new['closedDatabase']['catalogVersion'], new['closedDatabase']['projectionRows']) != (3, 50000)
        or old['closedDatabase']['headwordOrderSha256'] != new['closedDatabase']['headwordOrderSha256']):
      raise ValueError('unexpected_projected_50k_capacity')
  emulator = android['emulator']
  if (android['physicalDevice'] is not False
      or not re.fullmatch(r'emulator-[0-9]+', emulator['serial'])
      or (emulator['airplane'], emulator['wifi'], emulator['data']) != ('1', '0', '0')
      or android['dedicatedInstanceClosed'] is not True):
    raise ValueError('unexpected_projected_50k_android_device')
  if (windows['sourceSha256'] != android['sourceSha256']
      or windows['packageFiles'] != android['packageFiles']
      or any(windows['models']['canonical']['closedDatabase'][key] !=
             android['models']['canonical']['closedDatabase'][key]
             for key in ('headwordOrderSha256', 'orderedItemIdentitySha256', 'receiptHeadwords'))):
    raise ValueError('unexpected_projected_50k_cross_platform_identity')


def tracked_json_sha256(path):
  return sha256(path.read_bytes().replace(b'\r\n', b'\n')).hexdigest()


def verify_full_directory_backup_reference(windows, android, opens):
  corpus = opens['scope']
  if (opens['format'] != 'wordbook.p6.directory-native-opens.v1'
      or opens['releaseAllowed'] is not False or opens['realUserMigrationAllowed'] is not False
      or (corpus['packages'], corpus['packagedItems'], corpus['filesVerified'], corpus['held'])
         != (967, 2218084, 4072, 0)):
    raise ValueError('unexpected_full_directory_corpus')
  ordered = set()
  for platform, mode, proof in (('windows', 'debug', windows), ('android', 'profile', android)):
    if (proof['format'] != 'wordbook.p6.native-directory-backup.v1'
        or proof['scope'] != corpus or proof['fixtureSha256'] != opens['fixtureSha256']
        or proof['isolated'] is not True or any(proof[key] is not False for key in (
            'realUserMigrationAllowed', 'releaseAllowed', 'physicalAndroidDeviceTested'))):
      raise ValueError('unexpected_full_directory_backup_scope')
    databases = proof['databases']
    if set(databases) != {'source', 'backup', 'restored'}:
      raise ValueError('unexpected_full_directory_backup_database')
    for label, db in databases.items():
      if ((db['books'], db['items'], db['packageFiles']) != (967, 2218084, 4072)
          or not re.fullmatch(r'[0-9a-f]{64}', db['orderedBookEvidenceSha256'])
          or db['sidecarBytes'].get('-wal', 0) != 0 or (label != 'source' and db['sidecarBytes'])):
        raise ValueError('unexpected_full_directory_backup_database')
      ordered.add(db['orderedBookEvidenceSha256'])
    reports = proof['reports']
    three_phases = {'install', 'backup', 'reopen'}
    allowed_phases = (three_phases,) if platform == 'android' else ({'backup', 'reopen'}, three_phases)
    if (reports.keys() not in allowed_phases or len({report['pid'] for report in reports.values()}) != len(reports)
        or any((report['platform'], report['buildMode'], report['catalogSha256'])
               != (platform, mode, opens['fixtureSha256']) for report in reports.values())
        or ('install' in reports and reports['backup']['installPid'] != reports['install']['pid'])
        or reports['reopen']['backupPid'] != reports['backup']['pid']
        or reports['backup']['backupDatabaseSha256'] != databases['backup']['sha256']):
      raise ValueError('unexpected_full_directory_backup_process')
  if len(ordered) != 1:
    raise ValueError('unexpected_full_directory_backup_order')
  device = android['androidDevice']
  if (device['inputFiles'] != 4073 or device['exportedFiles'] < 12225
      or (device['environment']['kernelQemu'], device['environment']['airplane'],
          device['environment']['wifi'], device['environment']['data']) != ('1', '1', '0', '0')):
    raise ValueError('unexpected_full_directory_backup_android_device')
  return dict(scope='isolated_full_directory_backup', books=967, ordered_items=2218084,
              package_files_per_copy=4072, platforms=2, physical_android_device_tested=False)


def verify_directory_restore_reference(proof, baseline, baseline_digest):
  prior = baseline['reports']['backup']
  source = baseline['databases']['backup']
  if (proof['format'] != 'wordbook.p6.native-directory-restore-only.v1'
      or proof['fixtureSha256'] != baseline['fixtureSha256'] or proof['scope'] != baseline['scope']
      or proof['isolated'] is not True or proof.get('physicalAndroidDeviceTested', False) is not False
      or any(proof[key] is not False for key in (
          'realUserMigrationAllowed', 'releaseAllowed'))):
    raise ValueError('unexpected_directory_restore_scope')
  if (proof['baselineProofSha256'] != baseline_digest or proof['backupDatabaseSha256'] != source['sha256']
      or proof['baselineRestoreMicros'] != prior['restoreMicros']):
    raise ValueError('unexpected_directory_restore_baseline')
  reports = proof['reports']
  if reports.keys() != {'restore-only', 'reopen-restore-only'}:
    raise ValueError('unexpected_directory_restore_process')
  restore, reopen = reports['restore-only'], reports['reopen-restore-only']
  if (restore['pid'] != reopen['backupPid'] or restore['pid'] == reopen['pid']
      or any((r['phase'], r['platform'], r['buildMode'], r['catalogSha256']) != (
          phase, prior['platform'], prior['buildMode'], baseline['fixtureSha256'])
          or type(r['pid']) is not int or r['pid'] <= 0 for phase, r in reports.items())
      or any(type(value) is not int or value <= 0
             for value in (proof['baselineRestoreMicros'], restore['restoreMicros'], reopen['openMicros']))):
    raise ValueError('unexpected_directory_restore_process')
  restored = proof['restoredDatabase']
  expected = baseline['databases']['restored']
  if (restored != dict(expected, sha256=restore['restoredDatabaseSha256'])
      or not re.fullmatch(r'[0-9a-f]{64}', restored['sha256'])
      or restore['backupDatabaseSha256'] != source['sha256'] or restore['books'] != expected['books']):
    raise ValueError('unexpected_directory_restore_database')
  if prior['platform'] == 'android':
    device = proof['androidDevice']
    env = device['environment']
    original = baseline['androidDevice']['environment']
    if (device['exportedFiles'] != expected['packageFiles'] + 4 or env['readOnly'] is not True
        or env['bootId'] == original['bootId'] or (env['kernelQemu'], env['airplane'], env['wifi'], env['data'])
        != ('1', '1', '0', '0') or any(env[key] != original[key] for key in ('api', 'abi', 'avd', 'serial'))):
      raise ValueError('unexpected_directory_restore_android_device')
  return dict(scope='isolated_full_directory_restore', books=restored['books'], ordered_items=restored['items'],
              package_files=restored['packageFiles'], platform=prior['platform'],
              baseline_restore_us=prior['restoreMicros'], restore_us=restore['restoreMicros'],
              physical_android_device_tested=False)


def verified_stage_references(docs, p3_evidence):
  relative_paths = {
    'p0_p2': 'p0_p2/acceptance.json',
    'p3': p3_evidence,
    'p3_local': LOCAL_REVIEW,
    'p3_pdf': PDF_REVIEW,
    'p3_pdf_story1': STORY1_COVERAGE,
    'p3_pdf_story2': STORY2_COVERAGE,
    'p3_pdf_story2_readback': STORY2_READBACK,
    'p3_pdf_story18': STORY18_ASSESSMENTS[-1],
    'p3_pdf_notes_headwords': next(reversed(NOTES_ASSESSMENTS)),
    'p3_editorial_lf': EDITORIAL_LF_BINDINGS,
    'p4_windows': 'runtime_v2/windows_bootstrap_20261120/read-variants-evidence.json',
    'p4_directory_update': 'runtime_v2/local_directory_20261120/directory-version-update.json',
    'p4_directory_interruption': 'runtime_v2/local_directory_20261120/directory-update-interruption.json',
    'p4_directory_interruption_android': 'runtime_v2/local_directory_20261120/directory-update-interruption-android.json',
    'p4_android_system_directory_picker': 'runtime_v2/local_directory_20261120/android-system-directory-picker.json',
    'p4_android_system_backup_roundtrip': 'runtime_v2/android-backup-writer-evidence.json',
    'p4_cross_platform_portable_transfer': 'runtime_v2/portable-cross-platform-transfer.json',
    'p4_package_media': 'runtime_v2/package-media-native-evidence.json',
    'p6_large_media_windows': 'runtime_v2/package-media-first-open-evidence.json',
    'p6_large_media_android': 'runtime_v2/package-media-android-first-open-evidence.json',
    'p5': 'migration_v2/windows_rollback_20261120/wal-budget-evidence.json',
    'p5_sqlite_capacity': 'migration_v2/sqlite-page-limit-evidence.json',
    'p5_android_filesystem_full': 'migration_v2/android-filesystem-full-evidence.json',
    'p5_real50k': 'migration_v2/real50k_shadow_20261121/roundtrip-evidence.json',
    'p5_real50k_previous_attempt': 'migration_v2/real50k_shadow_20261121/adoption-resume-evidence.json',
    'p5_android': 'migration_v2/android_rollback_20261121/evidence.json',
    'p5_android_interruption': 'migration_v2/android_rollback_20261121/interrupted-evidence.json',
    'p5_selection_process': 'migration_v2/windows_rollback_20261120/selection-process-evidence.json',
    'p6_android': 'runtime_v2/android_bootstrap_20261120/evidence.json',
    'p6_android_acceptance_build': 'runtime_v2/android_physical_preparation_20261121/refresh-build.json',
    'p6_android_acceptance': 'runtime_v2/android_physical_preparation_20261121/refresh-emulator-run.json',
    'p6_android_acceptance_databases': 'runtime_v2/android_physical_preparation_20261121/refresh-emulator-databases.json',
    'p6_android_audio': 'runtime_v2/android_audio_20261121/evidence.json',
    'p6_android_ime': 'runtime_v2/android_ime_20261121/evidence.json',
    'p6_android_voice': 'runtime_v2/android_voice_20261121/evidence.json',
    'p6_directory_android': 'runtime_v2/local_directory_20261120/android-word-it-runtime.json',
    'p6_directory_windows': 'runtime_v2/local_directory_20261120/windows-word-it-runtime.json',
    'p6_directory_collocations': 'runtime_v2/local_directory_20261120/collocation-cross-platform.json',
    'p6_directory_native_opens': 'runtime_v2/local_directory_20261120/native-all-package-opens.json',
    'p6_directory_full_windows': 'runtime_v2/local_directory_20261120/windows-all-package-backup.json',
    'p6_directory_full_android': 'runtime_v2/local_directory_20261120/android-all-package-backup.json',
    'p6_windows_full_android_system_restore': 'runtime_v2/local_directory_20261120/android-windows-system-full-restore.json',
    'p6_android_full_restore_optimized': 'runtime_v2/local_directory_20261120/android-windows-system-full-restore-optimized.json',
    'p6_directory_restore_windows': 'runtime_v2/local_directory_20261120/windows-restore-inventory-reuse.json',
    'p6_directory_restore_android': 'runtime_v2/local_directory_20261120/android-restore-inventory-reuse.json',
    'p6_catalog_reader_churn': 'runtime_v2/local_directory_20261120/catalog-reader-churn.json',
    'p6_windows_audio': 'runtime_v2/windows_audio_20261121/evidence.json',
    'p6_projected_50k_windows': 'runtime_v2/real50k_windows_20261120/projected-capacity-evidence.json',
    'p6_projected_50k_android': 'runtime_v2/real50k_android_20261120/projected-capacity-evidence.json',
    'p6_real50k_home_ready': 'runtime_v2/real50k-home-ready-evidence.json',
    'p6_real50k_profile_repeats': 'runtime_v2/real50k_android_20261120/pinned-profile-repeat-evidence.json',
    'p6_real50k_question_types': 'runtime_v2/real50k-question-types-evidence.json',
  }
  references = {label: {'path': path, 'sha256': digest(docs/path)}
                for label, path in relative_paths.items()}
  references['p0_p2']['sha256'] = tracked_json_sha256(docs/relative_paths['p0_p2'])
  source_lock = load(docs/'p0_p2/upstream.lock.json')
  references['p3_pdf_story1'].update(verify_story1_assessment(
      source_lock, load(docs/STORY1_COVERAGE),
      [(docs/path).read_bytes() for path in STORY1_ASSESSMENTS]))
  story2 = load(docs/STORY2_COVERAGE)
  references['p3_pdf_story2'].update(verify_story2_assessment(
      source_lock, story2,
      [(docs/path).read_bytes() for path in STORY2_ASSESSMENTS]))
  references['p3_pdf_story2_readback'].update(verify_story2_readback(
      story2, references['p3_pdf_story2']['sha256'], load(docs/STORY2_READBACK)))
  references['p3_pdf_story18'].update(verify_story18_assessment(
      source_lock, [(docs/path).read_bytes() for path in STORY18_ASSESSMENTS]))
  references['p3_pdf_notes_headwords'].update(verify_notes_headwords(
      source_lock, load(docs/'p3/pdf_notes_v1.json')['audit'],
      {path: (docs/path).read_bytes() for path in NOTES_ASSESSMENTS}))
  windows = load(docs/relative_paths['p4_windows'])
  migration = load(docs/relative_paths['p5'])
  android_rollback = load(docs/relative_paths['p5_android'])
  mobile = load(docs/relative_paths['p6_android'])
  audio = load(docs/relative_paths['p6_windows_audio'])
  android_capacity = references['p6_projected_50k_android']
  capacity = load(docs/android_capacity['path'])
  verify_projected_50k_reference(load(docs/relative_paths['p6_projected_50k_windows']), capacity)
  for label, verify in (('p6_real50k_home_ready', verify_home_ready_reference),
                        ('p6_real50k_profile_repeats', verify_profile_repeat_reference),
                        ('p6_real50k_question_types', verify_question_types_reference)):
    reference = references[label]
    reference.update(verify(load(docs/reference['path']), capacity), capacity_sha256=android_capacity['sha256'])
  ime = load(docs/relative_paths['p6_android_ime'])
  android_audio = load(docs/relative_paths['p6_android_audio'])
  android_voice = load(docs/relative_paths['p6_android_voice'])
  if (any(stage['releaseAllowed'] is not False for stage in (windows, migration, mobile))
      or windows['isolated'] is not True or mobile['isolated'] is not True
      or mobile['physicalDevice'] is not False
      or mobile['package']['hashes']['manifest.json'] != windows['package']['manifestSha256']):
    raise ValueError('unexpected_native_review_scope')
  if (audio['format'] != 'wordbook.runtime.windows-audio.v1'
      or audio['platform'] != 'windows' or audio['scope'] != 'isolated_process_audio'
      or audio['isolated'] is not True or audio['releaseAllowed'] is not False
      or audio['source']['manifest_sha256'] != windows['package']['manifestSha256']
      or audio['phases'].keys() != {'install', 'reopen'}
      or len({phase['pid'] for phase in audio['phases'].values()}) != 2):
    raise ValueError('unexpected_windows_audio_review_scope')
  verify_android_ime_reference(ime, windows['package']['manifestSha256'])
  references['p6_android_acceptance'].update(verify_android_acceptance_reference(
      load(docs/relative_paths['p6_android_acceptance_build']),
      load(docs/relative_paths['p6_android_acceptance']),
      load(docs/relative_paths['p6_android_acceptance_databases']),
      references['p6_android_acceptance']['sha256'], windows['package']['manifestSha256']))
  verify_android_audio_reference(android_audio, windows['package']['manifestSha256'])
  verify_android_voice_reference(android_voice, windows['package']['manifestSha256'])
  historical = digest(docs/'migration_v2/windows_rollback_20261120/historical-matrix-evidence.json')
  verify_android_rollback_reference(android_rollback, historical)
  verify_android_rollback_reference(load(docs/relative_paths['p5_android_interruption']), historical,
                                    interrupted=True)
  selection_process = references['p5_selection_process']
  selection_process.update(verify_selection_process_reference(load(docs/selection_process['path'])))
  directory_windows = load(docs/relative_paths['p6_directory_windows'])
  if directory_windows['androidEvidenceSha256'] != references['p6_directory_android']['sha256']:
    raise ValueError('offline_directory_evidence_digest_mismatch')
  verify_offline_directory_reference(directory_windows, load(docs/relative_paths['p6_directory_android']),
                                     load(docs/WORD_IT_REVIEW))
  directory = load(docs/relative_paths['p6_directory_collocations'])
  verify_collocation_directory_reference(directory, load(docs/COLLOCATION_REVIEW), digest(docs/COLLOCATION_REVIEW),
                                         directory_windows['fixtureSha256'])
  backups = {platform: references[f'p6_directory_full_{platform}'] for platform in ('windows', 'android')}
  baselines = {platform: (load(docs/ref['path']), ref['sha256']) for platform, ref in backups.items()}
  references['p6_directory_full_android'].update(verify_full_directory_backup_reference(
      baselines['windows'][0], baselines['android'][0], load(docs/relative_paths['p6_directory_native_opens'])))
  transferred = references['p6_windows_full_android_system_restore']
  prior_restore = load(docs/transferred['path'])
  transferred.update(verify_full_system_restore_reference(prior_restore, *baselines['windows'],
      baselines['android'][0]['androidDevice']['environment']))
  optimized = references['p6_android_full_restore_optimized']
  optimized.update(verify_full_system_restore_comparison(load(docs/optimized['path']), prior_restore,
      *baselines['windows']), baseline_restore_sha256=transferred['sha256'])
  for platform in ('windows', 'android'):
    reference = references[f'p6_directory_restore_{platform}']
    reference.update(verify_directory_restore_reference(load(docs/reference['path']), *baselines[platform]))
  references['p6_catalog_reader_churn'].update(verify_catalog_reader_churn_reference(
      load(docs/relative_paths['p6_catalog_reader_churn']), baselines))
  directory_update = load(docs/relative_paths['p4_directory_update'])
  verify_directory_update_reference(directory_update, directory)
  references['p4_directory_interruption'].update(verify_directory_interruption_reference(
      load(docs/relative_paths['p4_directory_interruption']), directory_update['windows']))
  references['p4_directory_interruption_android'].update(verify_android_directory_interruption_reference(
      load(docs/relative_paths['p4_directory_interruption_android']), directory_update['android']))
  references['p4_android_system_directory_picker'].update(verify_android_directory_picker_reference(
      load(docs/relative_paths['p4_android_system_directory_picker']), directory_update['android']))
  media = load(docs/relative_paths['p4_package_media'])
  references['p4_package_media'].update(verify_native_package_media_reference(media))
  readback = docs/'runtime_v2/android-backup-picker-evidence.json'
  backup_reference = references['p4_android_system_backup_roundtrip']
  backup_proof = load(docs/backup_reference['path'])
  backup_reference.update(verify_android_backup_roundtrip_reference(backup_proof, load(readback), media),
      fixture_readback_sha256=digest(readback))
  portable = references['p4_cross_platform_portable_transfer']
  portable.update(verify_portable_transfer_reference(load(docs/portable['path']), backup_proof,
                                                    backup_reference['sha256']))
  references['p6_large_media_android'].update(verify_android_large_media_reference(
      load(docs/relative_paths['p6_large_media_android']),
      load(docs/relative_paths['p6_large_media_windows'])))
  references['p4_windows'].update(scope='isolated_runtime', phases=len(windows['phases']))
  references['p4_directory_update'].update(scope='isolated_directory_update', platforms=2, items=1571)
  references['p5'].update(scope='isolated_rollback', phases=len(migration['stages']),
                           retained_wal_payload_bytes=migration['payloadBytes'])
  references['p5_sqlite_capacity'].update(verify_sqlite_capacity_reference(
      load(docs/relative_paths['p5_sqlite_capacity'])))
  references['p5_android_filesystem_full'].update(verify_android_filesystem_full_reference(
      load(docs/relative_paths['p5_android_filesystem_full'])))
  roundtrip = load(docs/relative_paths['p5_real50k'])
  previous_attempt = references['p5_real50k_previous_attempt']
  if roundtrip['proof']['previous_rejected_attempt_sha256'] != previous_attempt['sha256']:
    raise ValueError('unexpected_real50k_previous_attempt_digest')
  previous_attempt.update(verify_real50k_migration_reference(load(docs/relative_paths['p5_real50k_previous_attempt'])))
  references['p5_real50k'].update(verify_real50k_migration_reference(roundtrip))
  references['p5_android'].update(scope='offline_emulator_rollback', schemas=2, phases=10)
  references['p5_android_interruption'].update(scope='offline_emulator_wal_recovery', schemas=2, interruptions=2)
  references['p6_android'].update(scope='offline_emulator', phases=len(mobile['phases']))
  references['p6_android_audio'].update(scope=android_audio['scope'], phases=len(android_audio['phases']))
  references['p6_android_ime'].update(scope=ime['scope'], phases=len(ime['phases']))
  references['p6_android_voice'].update(scope=android_voice['scope'], phases=len(android_voice['phases']))
  for platform in ('windows', 'android'):
    references[f'p6_directory_{platform}'].update(scope='offline_directory', books=967, installed=3)
  references['p6_directory_collocations'].update(scope='offline_directory', books=967, installed=4,
                                                reviewedItems=8)
  references['p6_windows_audio'].update(scope=audio['scope'], phases=len(audio['phases']))
  references['p6_projected_50k_windows'].update(scope='isolated_windows_capacity', words=50000)
  references['p6_projected_50k_android'].update(scope='offline_emulator_capacity', words=50000)
  add_runtime_checkpoints(docs, references, capacity)
  return references


def write_ledger(path, sources):
  with path.open('x', encoding='utf-8', newline='\n') as output:
    for source in sources:
      output.write(json.dumps(source, ensure_ascii=False, sort_keys=True) + '\n')
  return {'path': path.name, 'sha256': digest(path), 'records': len(sources)}


def review(docs, notices, governance, android, windows, out, *,
           local_editorial_ledger=None, local_editorial_package=None, local_japanese_aiko=None):
  if (local_editorial_ledger is None) != (local_editorial_package is None):
    raise ValueError('local_editorial_requires_ledger_and_package')
  sources, disclosure, bundled, ledger_hash, p3_evidence = review_sources(docs, notices, governance)
  lock_path = docs/'release_review/retained_artifacts.json'
  lock = load(lock_path)
  if lock['format'] != 'wordbook.retained-artifact-baselines.v1':
    raise ValueError('unexpected_retained_artifact_format')
  artifacts = {
    name: artifact_review(name, path, lock[name], bundled)
    for name, path in (('android', android), ('windows', windows))
  }
  references = verified_stage_references(docs, p3_evidence)
  if local_editorial_ledger is not None:
    references['p3_local_editorial'] = verify_local_editorial(
        docs, local_editorial_ledger, local_editorial_package)
  if local_japanese_aiko is not None:
    references['p3_local_japanese_aiko'] = verify_japanese_aiko(docs, *local_japanese_aiko)
  scopes = collections.defaultdict(collections.Counter)
  for row in sources:
    scopes[row['scope']][row['classification']] += 1
  out.mkdir(parents=True, exist_ok=False)
  result = {
    'format': 'wordbook.release-preflight.v1',
    'state': 'release_held',
    'release_allowed': False,
    'real_user_migration_allowed': False,
    'source_scope_counts': {scope: dict(counter) for scope, counter in scopes.items()},
    'cleared_source_count': 0,
    'source_ledger': write_ledger(out/'sources.jsonl', sources),
    'source_lock_sha256': tracked_json_sha256(docs/'p0_p2/upstream.lock.json'),
    'structured_evidence_sha256': ledger_hash,
    'repository_disclosure': disclosure,
    'historical_asset_scope': {
      'lock_sha256': digest(lock_path),
      'use': 'preexisting_build_outputs',
      'artifacts': artifacts,
    },
    'stage_references': references,
    'open_gates': [
      'source_specific_rights_and_attribution',
      'content_semantics_and_unresolved_sources',
      'approved_candidate_builds_and_content_inventory',
      'physical_android_fault_and_scale_acceptance',
      'authorized_real_user_migration_and_rollout',
    ],
  }
  with (out/'review.json').open('x', encoding='utf-8', newline='\n') as output:
    output.write(json.dumps(result, ensure_ascii=False, indent=2, sort_keys=True) + '\n')
  return result


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  for option in ('notices', 'governance', 'android', 'windows', 'out'):
    parser.add_argument('--'+option, required=True, type=pathlib.Path)
  parser.add_argument('--local-editorial-ledger', type=pathlib.Path,
                      help='verified 32-book ledger for the optional local semantic candidate')
  parser.add_argument('--local-editorial-package', type=pathlib.Path,
                      help='actual local 15k package to verify with that ledger')
  parser.add_argument('--local-japanese-aiko', type=pathlib.Path, nargs=4,
                      metavar=('PRIOR_LEDGER', 'LEDGER', 'PRIOR_PACKAGE', 'PACKAGE'),
                      help='matched ledgers and packages for the held Japanese gloss correction')
  args = parser.parse_args()
  result = review(ROOT/'docs/wordbooks', args.notices, args.governance,
                  args.android, args.windows, args.out,
                  local_editorial_ledger=args.local_editorial_ledger,
                  local_editorial_package=args.local_editorial_package,
                  local_japanese_aiko=args.local_japanese_aiko)
  artifacts = result['historical_asset_scope']['artifacts']
  print(json.dumps({'state': result['state'], 'sources': result['source_ledger']['records'],
                    'artifacts': {key: item['status'] for key, item in artifacts.items()}}))
  return HELD


if __name__ == '__main__':
  raise SystemExit(main())
