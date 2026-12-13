"""Check the scope and cross-references of isolated runtime evidence."""

import re


def is_sha256(value):
  return isinstance(value, str) and re.fullmatch(r'[0-9a-f]{64}', value) is not None


def offline_emulator(environment, previous):
  return (environment['readOnly'] is True
          and re.fullmatch(r'emulator-\d+', environment['serial']) is not None
          and re.fullmatch(r'[a-f0-9-]{36}', environment['bootId']) is not None
          and environment['bootId'] != previous['bootId']
          and all(environment[key] == previous[key] for key in ('api', 'abi', 'avd', 'serial'))
          and tuple(environment[key] for key in ('kernelQemu', 'airplane', 'wifi', 'data'))
              == ('1', '1', '0', '0'))


def verify_android_backup_roundtrip_reference(proof, prior, media):
  if (proof['format'] != 'wordbook.p4.android-backup-picker.v2'
      or prior['format'] != 'wordbook.p4.android-backup-picker.v1'
      or any(proof[key] is not False for key in (
          'physicalAndroidDevice', 'releaseAllowed', 'realUserMigrationAllowed'))
      or not offline_emulator(proof['environment'], prior['environment'])
      or any(proof[key] is not True for key in (
          'cancelled', 'v1Preview', 'missingFrozenPayloadRejected', 'nativeCacheReleased',
          'exportCancelled', 'exportPayloadMismatchRejected', 'failedDestinationClean',
          'preexistingFilePreserved', 'sourceMovedBeforeConfirm', 'dedicatedInstanceClosed',
          'hostProfileArtifactsMatched'))):
    raise ValueError('unexpected_android_backup_roundtrip_scope')
  prepared, exported, confirmed, reopened = (
      proof[key] for key in ('prepared', 'exported', 'confirmed', 'reopened'))
  if (any(type(row['pid']) is not int or row['pid'] <= 0 for row in
          (prepared, exported, confirmed, reopened))
      or prepared['pid'] != exported['pid'] or exported['pid'] != confirmed['pid']
      or confirmed['pid'] == reopened['pid'] or confirmed['generation'] != 2
      or reopened['generation'] != confirmed['generation']
      or not re.fullmatch(r'b-[a-f0-9]{32}\.lxb', exported['directory'])
      or exported['display'] != f"LexiconBackupWritten/{exported['directory']}"
      or not re.fullmatch(r'r/r-[a-f0-9]{32}/application\.sqlite', confirmed['database'])
      or not re.fullmatch(r'[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}', reopened['studyId'])):
    raise ValueError('unexpected_android_backup_roundtrip_process')

  book, active, frozen = (prepared[key] for key in ('book', 'activePackage', 'frozen'))
  if ((book, active) != (media['bookId'], media['packageId']) or not is_sha256(frozen)
      or any(prepared[key] != prior['prepared'][key] for key in ('book', 'activePackage', 'frozen'))):
    raise ValueError('unexpected_android_backup_roundtrip_fixture')
  source, captured = proof['v2SourceSha256'], proof['archiveSha256']
  expected = {name: sha for name, sha in prior['v2SourceSha256'].items()
              if name.startswith('content/')}
  active_path = f'content/versions/{book}/{active}'
  if (len(expected) != 11 or expected.get(f'content/media/{frozen}') != frozen
      or any(expected.get(f'{active_path}/{name}') != sha
             for name, sha in media['sourceFilesSha256'].items())
      or {name: sha for name, sha in source.items()
          if name not in ('manifest.json', 'application.sqlite')} != expected
      or not all(is_sha256(source.get(name)) for name in ('manifest.json', 'application.sqlite'))):
    raise ValueError('unexpected_android_backup_roundtrip_payload')
  restored = confirmed['database'].rsplit('/', 1)[0]
  required = {confirmed['database'], f'{restored}/restored_from.json', 'support/vocabulary.db'}
  required.update(f'backup-picker-{phase}.json' for phase in
                  ('prepared', 'export-failed', 'exported', 'confirmed', 'reopened'))
  names = {f'{restored}/{name}' for name in expected} | required
  ui, logs = proof['uiSha256'], proof['logSha256']
  if (captured.keys() != names or logs.keys() != {'pick', 'reopen'}
      or {name[:9] for name in ui} != {f'window-{i:02}' for i in range(1, 24)}
      or len(ui) != 23 or any(not re.fullmatch(r'window-\d{2}-.+\.xml', name) for name in ui)
      or any(captured[f'{restored}/{name}'] != sha for name, sha in expected.items())
      or any(not is_sha256(sha) for sha in (*source.values(), *captured.values(), *ui.values(),
             *logs.values(), proof['runnerEvidenceSha256'], proof['probeApkSha256']))):
    raise ValueError('unexpected_android_backup_roundtrip_capture')
  return dict(scope='offline_emulator_system_backup_roundtrip', processes=2, package_versions=2,
              exported_files=len(source), matched_restored_payload_files=len(expected),
              physical_android_device_tested=False)


def verify_android_local_media_reference(proof, prior):
  environment = proof['environment']
  if (proof['format'] != 'wordbook.p4.android-backup-picker.v3'
      or any(proof[key] is not False for key in ('physicalAndroidDevice', 'releaseAllowed', 'realUserMigrationAllowed'))
      or any(proof[key] is not True for key in (
          'v1Preview', 'v2Preview', 'missingFrozenPayloadRejected', 'sourceMovedBeforeConfirm', 'nativeCacheReleased',
          'localInputsMovedBeforeSave', 'safetySnapshotVerified', 'dedicatedInstanceClosed', 'hostProfileArtifactsMatched'))
      or not re.fullmatch(r'emulator-\d+', environment['serial'])
      or not re.fullmatch(r'[a-f0-9-]{36}', environment['bootId'])
      or tuple(environment[key] for key in ('kernelQemu', 'airplane', 'wifi', 'data', 'readOnly')) != ('1', '1', '0', '0', True)):
    raise ValueError('unexpected_android_v3_backup_scope')
  confirmed, reopened = (proof[key] for key in ('confirmed', 'reopened'))
  if (not proof['prepared']['pid'] == proof['exported']['pid'] == confirmed['pid'] != reopened['pid']
      or any(type(row['pid']) is not int or row['pid'] <= 0 for row in (confirmed, reopened))
      or confirmed['generation'] != reopened['generation'] or confirmed['generation'] != 2
      or not re.fullmatch(r'r/r-[a-f0-9]{32}/application\.sqlite', confirmed['database'])
      or not re.fullmatch(r'b/b-[a-f0-9]{32}\.lxb', confirmed['safety'])):
    raise ValueError('unexpected_android_v3_backup_process')
  media = reopened['localMedia']
  formats = {'sample.png': 'image/png', 'sample.jpeg': 'image/jpeg',
             'sample.webp': 'image/webp', 'sample.wav': 'audio/wav'}
  if ({name: row['mimeType'] for name, row in media['files'].items()} != formats
      or media['decoded'] != {name: {'width': 12, 'height': 10} for name in formats if name.endswith(('.png', '.jpeg', '.webp'))}
      or not 2000 < media['playbackMillis'] < 12000
      or any(not is_sha256(row['sha256']) or type(row['bytes']) is not int or row['bytes'] <= 0
             for row in media['files'].values())):
    raise ValueError('unexpected_android_v3_backup_media')
  source, closed = (proof[key] for key in ('v3SourceSha256', 'archiveSha256'))
  payload = {name: sha for name, sha in prior['v2SourceSha256'].items() if name.startswith('content/')}
  payload.update({f"content/media/{row['sha256']}": row['sha256'] for row in media['files'].values()})
  restored = confirmed['database'].rsplit('/', 1)[0]
  safety = confirmed['safety']
  if (len(closed) < 43 or len(payload) != 15 or source.keys() != {*payload, 'application.sqlite', 'manifest.json'}
      or any(source[name] != sha or closed.get(f'{restored}/{name}') != sha or closed.get(f'{safety}/{name}') != sha
             for name, sha in payload.items())
      or len({closed.get(name) for name in (confirmed['database'], 'support/vocabulary.db', f'{safety}/application.sqlite')}) != 3
      or any(not is_sha256(closed.get(name)) for name in (
          confirmed['database'], 'support/vocabulary.db', f'{safety}/application.sqlite', f'{safety}/manifest.json'))
      or any(not is_sha256(value) for value in (*source.values(), *closed.values(), *proof['logSha256'].values(),
                                               proof['runnerEvidenceSha256'], proof['apkSha256']))):
    raise ValueError('unexpected_android_v3_backup_payload')
  return dict(scope='offline_emulator_v3_system_backup_roundtrip', processes=2, exported_files=len(source),
              local_attachments=len(formats), decoded_images=len(media['decoded']),
              physical_android_device_tested=False)


def verify_portable_transfer_reference(proof, origin, origin_sha256):
  if (proof['format'] != 'wordbook.p4.native-portable-transfer.v1'
      or proof['isolated'] is not True or any(proof[key] is not False for key in (
          'releaseAllowed', 'realUserMigrationAllowed', 'physicalAndroidDeviceTested'))
      or any(proof[key] is not True for key in (
          'androidSourceMovedBeforeConfirm', 'androidPickerCacheReleased', 'dedicatedAndroidInstanceClosed'))):
    raise ValueError('unexpected_portable_transfer_scope')
  prepared = origin['prepared']
  if (proof['sourceEvidenceSha256'] != origin_sha256
      or (proof['bookId'], proof['packageId'], proof['frozenSha256'], proof['studyId'])
      != (prepared['book'], prepared['activePackage'], prepared['frozen'], origin['reopened']['studyId'])
      or proof['originalFilesSha256'] != origin['v2SourceSha256']):
    raise ValueError('unexpected_portable_transfer_origin')
  original, returned = proof['originalFilesSha256'], proof['returnedFilesSha256']
  content = {name: sha for name, sha in original.items() if name.startswith('content/')}
  retained = proof['retainedPackageId']
  if (len(original) != 13 or original.keys() != returned.keys()
      or not is_sha256(retained) or retained == prepared['activePackage']
      or content.get(f"content/versions/{prepared['book']}/{retained}/manifest.json") != retained
      or any(returned[name] != sha for name, sha in content.items())
      or any(returned[name] == original[name] for name in ('application.sqlite', 'manifest.json'))
      or any(not is_sha256(sha) for sha in returned.values())):
    raise ValueError('unexpected_portable_transfer_archive')
  for platform in ('windows', 'android'):
    run = proof[platform]
    pids = [run[key] for key in ('confirmedPid', 'reopenedPid')]
    if (any(type(pid) is not int or pid <= 0 for pid in pids) or pids[0] == pids[1]
        or (run['generation'], run['retainedPackages'], run['copiedContentFiles']) != (2, 2, len(content))
        or run['originalDatabaseSha256'] == run['restoredDatabaseSha256']
        or any(not is_sha256(run[key]) for key in ('originalDatabaseSha256', 'restoredDatabaseSha256',
                'safetyManifestSha256', 'selectionSha256', 'receiptSha256'))):
      raise ValueError('unexpected_portable_transfer_receiver')
  if ((proof['answerReceipts'], proof['memoryEvents'], proof['androidClosedFiles']) != (1, 1, 25)
      or len(proof['androidWindowsSha256']) < 4
      or any(not is_sha256(sha) for sha in (
          *proof['androidWindowsSha256'].values(), *(proof[key] for key in (
              'answerPayloadSha256', 'androidDeviceSha256', 'androidApkSha256', 'windowsProbeSha256',
              'androidTransportSha256'))))):
    raise ValueError('unexpected_portable_transfer_evidence')
  return dict(scope='isolated_native_portable_backup_transfer', processes=4, files_each_direction=len(original),
              retained_package_versions=2, preserved_answer_receipts=1, physical_android_device_tested=False)


def verify_full_system_restore_reference(proof, baseline, baseline_sha256, previous_device):
  if (proof['format'] != 'wordbook.p6.full-android-documents-restore.v1'
      or (proof['sourcePlatform'], proof['destinationPlatform']) != ('windows', 'android')
      or any(proof[key] is not False for key in (
          'releaseAllowed', 'realUserMigrationAllowed', 'physicalAndroidDeviceTested'))
      or any(proof[key] is not True for key in (
          'isolated', 'nativeCacheReleased', 'sourceMovedBeforeConfirm',
          'dedicatedAndroidInstanceClosed', 'hostProfileArtifactsMatched'))
      or not offline_emulator(proof['androidDevice'], previous_device)):
    raise ValueError('unexpected_full_system_restore_scope')
  origin, restored = baseline['databases']['backup'], proof['restoredDatabase']
  if (proof['sourceProofSha256'] != baseline_sha256 or proof['scope'] != baseline['scope']
      or proof['fixtureSha256'] != baseline['fixtureSha256']
      or (proof['sourceDatabaseSha256'], proof['sourceDatabaseBytes']) != (origin['sha256'], origin['bytes'])
      or any(restored[key] != origin[key] for key in (
          'books', 'items', 'packageFiles', 'orderedBookEvidenceSha256'))
      or restored['sidecarBytes'] != {} or restored['sha256'] == origin['sha256']):
    raise ValueError('unexpected_full_system_restore_content')

  phases = proof['reports']
  picked, preview, confirmed, reopened = (phases[key] for key in ('pick', 'preview', 'confirmed', 'reopened'))
  if (len(phases) != 4 or any(type(row['pid']) is not int or row['pid'] <= 0 for row in phases.values())
      or not picked['pid'] == preview['pid'] == confirmed['pid'] != reopened['pid']
      or (confirmed['generation'], reopened['generation']) != (2, 2)
      or confirmed['database'] != reopened['database']
      or not re.fullmatch(r'r/r-[a-f0-9]{32}/application\.sqlite', confirmed['database'])
      or any(type(value) is not int or value <= 0 for value in (
          preview['previewMicros'], confirmed['confirmMicros'], reopened['openMicros']))):
    raise ValueError('unexpected_full_system_restore_processes')

  counts = (proof['inputFiles'], proof['closedFiles'], restored['packageFiles'])
  storage = proof['storage']
  if (counts != (4074, 4086, 4072) or proof['sourceDatabaseBytes'] <= 2**31
      or storage.keys() != {'beforeStageBytes', 'afterStageBytes', 'afterPreviewBytes',
                            'afterRestoreBytes', 'afterReopenBytes', 'sourceBytes'}
      or any(type(value) is not int or value <= 0 for value in storage.values())
      or storage['sourceBytes'] <= proof['sourceDatabaseBytes'] + proof['scope']['packageBytes']
      or not storage['beforeStageBytes'] > storage['afterStageBytes'] > storage['afterPreviewBytes']
      or any(not is_sha256(value) for value in (
          restored['sha256'], *proof['original'].values(), *(proof[key] for key in (
              'selectionSha256', 'stageSha256', 'transportSha256',
              'probeApkSha256', 'selectedBeforeReopenSha256'))))):
    raise ValueError('unexpected_full_system_restore_capture')
  return dict(scope='windows_full_backup_through_android_system_directory', processes=2,
              books=restored['books'], ordered_items=restored['items'], source_files=counts[0],
              source_database_bytes=proof['sourceDatabaseBytes'], physical_android_device_tested=False)


def verify_full_system_restore_comparison(proof, previous, baseline, baseline_sha256):
  result = verify_full_system_restore_reference(proof, baseline, baseline_sha256, previous['androidDevice'])
  if (proof['probeApkSha256'] == previous['probeApkSha256']
      or proof['storage']['sourceBytes'] != previous['storage']['sourceBytes']
      or proof['sourceProofSha256'] != previous['sourceProofSha256']
      or proof['sourceDatabaseSha256'] != previous['sourceDatabaseSha256']):
    raise ValueError('unexpected_full_system_restore_comparison')
  before, after = previous['reports'], proof['reports']
  preview_before, preview_after = (report['preview']['previewMicros'] for report in (before, after))
  return dict(result, baseline_preview_us=preview_before, optimized_preview_us=preview_after,
              preview_saved_us=preview_before - preview_after,
              baseline_confirm_us=before['confirmed']['confirmMicros'],
              optimized_confirm_us=after['confirmed']['confirmMicros'],
              system_file_cache_controlled=False, host_load_controlled=False)


def verify_staged_restore_comparison(before, after, baseline, baseline_sha256):
  old_env, new_env = (run['androidDevice'] for run in (before, after))
  if not old_env.get('avdHome') or old_env['avdHome'] != new_env.get('avdHome'):
    raise ValueError('unexpected_staged_restore_environment')
  verify_full_system_restore_reference(before, baseline, baseline_sha256, after['androidDevice'])
  checked = verify_full_system_restore_comparison(after, before, baseline, baseline_sha256)
  phases = {}
  for label, run in (('baseline', before), ('optimized', after)):
    timing, reports = (run[key] for key in ('pickerTiming', 'reports'))
    copied, ready = (timing[key] for key in ('grantToLastStagedPayloadMicros', 'grantToPreviewMicros'))
    read_us = reports['reopened']['readBooksMicros']
    if (any(type(value) is not int for value in (copied, ready, read_us)) or not 0 < copied < ready
        or ready > reports['preview']['previewMicros'] + 5_000_000 or read_us <= 0):
      raise ValueError('unexpected_staged_restore_phase_timing')
    phases[label] = dict(picker_copy_us=copied, after_copy_to_preview_us=ready-copied,
                         confirm_us=reports['confirmed']['confirmMicros'],
                         reopen_us=reports['reopened']['openMicros'], read_books_us=read_us)
  return dict(checked, phases=phases)


def verify_selection_process_reference(proof):
  points = ['forward-before', 'forward-after', 'rollback-before', 'rollback-after']
  cases = proof['cases']
  if (proof['format'] != 'wordbook.p5.selection-process.v1'
      or proof['isolated'] is not True or proof['complete'] is not True
      or proof['realUserMigrationAllowed'] is not False or proof['releaseAllowed'] is not False
      or [case['point'] for case in cases] != points):
    raise ValueError('unexpected_selection_process_scope')
  for case in cases:
    point = case['point']
    rollback, before = point.startswith('rollback'), point.endswith('before')
    generation = 3 if rollback else 2
    start = generation - 1 if before else generation
    interrupted, recovered, reopened = (case[key] for key in ('interrupted', 'recovered', 'reopened'))
    pids = [row['pid'] for row in (interrupted, recovered, reopened)]
    journal = interrupted['journal_bytes']
    nonce = interrupted['nonce']
    if (any(type(pid) is not int or pid <= 0 for pid in pids) or len(set(pids)) != 3
        or not re.fullmatch(r'[0-9a-f]{32}', nonce)
        or any((row['point'], row['nonce']) != (point, nonce) for row in (interrupted, recovered, reopened))
        or not interrupted['executable'].lower().endswith('flutter_tester.exe')
        or type(interrupted['runner_exit']) is not int or interrupted['runner_exit'] == 0
        or type(journal) is not int or (journal <= 512 if before else journal != 0)
        or interrupted['generation'] != start
        or [row['phase'] for row in (recovered, reopened)] != ['recover', 'reopen']
        or (recovered['generationAtOpen'], reopened['generationAtOpen']) != (start, generation)
        or any(row['generation'] != generation for row in (recovered, reopened))
        or recovered['selectedDatabase'] != reopened['selectedDatabase']):
      raise ValueError('unexpected_selection_process_boundary')
    closed = case['closed']
    answers = 2 if rollback else 0
    if (closed['generations'] != list(range(1, generation + 1)) or closed['requests'] != 1
        or closed['integrity'] != 'ok' or (closed['answer_receipts'], closed['memory_events']) != (answers, answers)
        or any(row['cursor'] != (2 if rollback else None) for row in (recovered, reopened))
        or not all(is_sha256(closed[key]) for key in ('source_sha256', 'selected_sha256'))):
      raise ValueError('unexpected_selection_process_recovery')
  return dict(scope='windows_isolated_selection_process', cases=len(cases), before_commit_cases=2,
              after_commit_cases=2, rollback_practice_reopen_cases=2)


def verify_sweep(sweep, books, peak):
  before, after, sampled = (sweep[key] for key in ('beforeRss', 'afterRss', 'sampledPeakRss'))
  if (any(type(value) is not int or value <= 0 for value in (before, after, sampled))
      or max(before, after) > sampled or sampled > peak):
    raise ValueError('unexpected_catalog_reader_churn_memory')
  for key in ('firstMicros', 'repeatMicros'):
    stats = sweep[key]
    quantiles = [stats[q] for q in ('p50', 'p95', 'p99', 'max')]
    if (stats['count'] != books or any(type(value) is not int or value <= 0 for value in quantiles)
        or quantiles != sorted(quantiles)):
      raise ValueError('unexpected_catalog_reader_churn_timings')


def verify_catalog_reader_churn_reference(proof, baselines):
  canonical = proof['canonicalFirstItemsSha256']
  scope, fixture = proof['scope'], proof['fixtureSha256']
  if (proof['format'] != 'wordbook.p6.catalog-reader-churn.v1'
      or proof['isolated'] is not True or proof['sweepsPerProcess'] != 3
      or any(proof[key] is not False for key in ('systemFileCacheControlled', 'physicalAndroidDeviceTested',
                                                 'releaseAllowed', 'realUserMigrationAllowed'))
      or not is_sha256(canonical)):
    raise ValueError('unexpected_catalog_reader_churn_scope')
  for platform in ('windows', 'android'):
    baseline, baseline_sha = baselines[platform]
    archived, run = baseline['reports']['reopen'], proof[platform]
    if (scope != baseline['scope'] or fixture != baseline['fixtureSha256']
        or (run['platform'], run['buildMode']) != (archived['platform'], archived['buildMode'])
        or run['baselineSha256'] != baseline_sha
        or run['sealedDatabaseSha256'] != baseline['databases']['restored']['sha256']
        or run['canonicalFirstItemsSha256'] != canonical):
      raise ValueError('unexpected_catalog_reader_churn_baseline')
    if (type(run['pid']) is not int or run['pid'] <= 0
        or [sweep['sweep'] for sweep in run['sweeps']] != [1, 2, 3]
        or any(not is_sha256(run[key]) for key in (
            'reportSha256', 'logSha256', 'nativeFirstWordsSha256', 'detailSha256'))):
      raise ValueError('unexpected_catalog_reader_churn_capture')
    peak = run['memory']['processPeakRss']
    if (type(peak) is not int or peak <= 0
        or any(type(run['memory'][key]) is not int or not 0 < run['memory'][key] <= peak for key in (
            'beforeOpenRss', 'catalogOpenRss', 'catalogClosedRss', 'databaseClosedRss'))):
      raise ValueError('unexpected_catalog_reader_churn_memory')
    for sweep in run['sweeps']:
      verify_sweep(sweep, scope['books'], peak)
  device = proof['android']['androidDevice']
  if (not is_sha256(device['apkSha256'])
      or not offline_emulator(device['environment'], baselines['android'][0]['androidDevice']['environment'])):
    raise ValueError('unexpected_catalog_reader_churn_android_device')
  return dict(scope='isolated_catalog_first_detail_sweeps', books=scope['books'], platforms=2,
              sweeps_per_platform=3, first_reads_per_platform=scope['books'] * 3,
              repeat_reads_per_platform=scope['books'] * 3, physical_android_device_tested=False)
