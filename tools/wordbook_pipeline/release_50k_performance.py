"""Bind the archived native 50k performance evidence to the capacity fixture."""

import re

from release_runtime_evidence import is_sha256
from verify_native_home_ready import BUDGET_MICROS, PAGES, TRANSITIONS, distribution, home_sample_names
from verify_projected_real50k import WORD_COUNT
from verify_real50k_profile_repeats import ANSWER_COUNT, summarize_answer_timings
from verify_real50k_question_types import INSTALL_ANSWERS, MODES, TOTAL_ANSWERS, resolved, timings


def verify_scope(proof, baseline, evidence_format):
    if (proof['format'] != evidence_format or proof['isolated'] is not True
        or any(proof[key] is not False for key in ('physicalAndroidDeviceTested', 'physicalDisplayMeasured',
                                                   'realUserMigrationAllowed', 'releaseAllowed'))
        or any(proof[key] != baseline[key] for key in ('sourceSha256', 'packageSha256'))):
        raise ValueError('unexpected_real50k_performance_scope')


def verify_closed_catalog(db, baseline, *, receipts, queue):
    expected = baseline['models']['canonical']['closedDatabase']
    if (db['orderedItemIdentitySha256'] != expected['orderedItemIdentitySha256']
        or (db['catalogVersion'], db['words'], db['integrity'], db['foreignKeyErrors']) != (3, WORD_COUNT, 'ok', 0)
        or (db['queue'], db['receipts'], db['events']) != (queue, receipts, receipts)):
        raise ValueError('unexpected_real50k_performance_closed_catalog')


def verify_emulator(device, baseline):
    if (any(device[key] != baseline['emulator'][key] for key in ('serial', 'avd', 'api', 'abi'))
        or not re.fullmatch(r'emulator-\d+', device['serial'])
        or not re.fullmatch(r'[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}', device['bootId'])
        or not re.fullmatch(r'[0-9a-f]{40}', device['runtimeCommit'])):
        raise ValueError('unexpected_real50k_performance_emulator')


def verify_home_samples(run):
    warmup, measured = run['warmup'], run['samples']
    samples = warmup + measured
    if (len(warmup) != 2 or [row['name'] for row in samples] != home_sample_names()
        or len({(row['bookId'], row['wordsVersion']) for row in samples}) != 1
        or any(row['sameLoadedScope'] is not True or type(row['tapReturnedMicros']) is not int
               or type(row['readyMicros']) is not int or row['readyMicros'] <= 0
               or not 0 <= row['tapReturnedMicros'] <= row['readyMicros'] for row in samples)
        or any(type(row['startMicros']) is not int or row['startMicros'] <= 0 for row in samples)
        or any(a['startMicros'] + a['readyMicros'] > b['startMicros'] for a, b in zip(samples, samples[1:]))
        or set(run['groups']) != set(PAGES)):
        raise ValueError('unexpected_real50k_home_samples')
    summary = {}
    for page, warm in zip(PAGES, warmup, strict=True):
        group = run['groups'][page]
        expected = distribution([row['readyMicros'] for row in measured if row['name'].endswith(f'-{page}')])
        if (group['readyMicros'] != expected or group['warmupMicros'] != warm['readyMicros']
            or group['p95UnderBudget'] is not (expected['p95'] < BUDGET_MICROS)
            or group['allUnderBudget'] is not (expected['max'] < BUDGET_MICROS)):
            raise ValueError('unexpected_real50k_home_summary')
        for key in ('buildMicros', 'rasterMicros'):
            frames = group[key]
            quantiles = [frames[field] for field in ('min', 'p50', 'p95', 'max')]
            if (set(frames) != {'count', 'min', 'p50', 'p95', 'max'}
                or type(frames['count']) is not int or frames['count'] < TRANSITIONS
                or any(type(value) is not int or value < 0 for value in quantiles) or quantiles != sorted(quantiles)):
                raise ValueError('unexpected_real50k_home_frames')
        if group['buildMicros']['count'] != group['rasterMicros']['count']:
            raise ValueError('unexpected_real50k_home_frames')
        summary[page] = dict(p95_us=expected['p95'], max_us=expected['max'], all_under_budget=group['allUnderBudget'])
    return summary


def verify_home_ready_reference(proof, baseline):
    verify_scope(proof, baseline, 'wordbook.p6.loaded-home-profile.v1')
    runs = proof['runs']
    if (set(runs) != {'windows', 'android'} or proof['readyBudgetMicros'] != BUDGET_MICROS
        or proof['measuredPairsPerPlatform'] != TRANSITIONS
        or any(runs['windows'][key] != runs['android'][key] for key in ('baseCommit', 'probeSha256'))):
        raise ValueError('unexpected_real50k_home_platforms')
    summary = {}
    for platform, run in runs.items():
        verify_closed_catalog(run['database'], baseline, receipts=0, queue=0)
        viewport = run['viewport']
        if (run['platform'] != platform or type(run['pid']) is not int or run['pid'] <= 0
            or not re.fullmatch(r'[0-9a-f]{40}', run['baseCommit'])
            or any(not is_sha256(run[key]) for key in (
                'logSha256', 'reportSha256', 'probeSha256', 'selectionSha256'))
            or any(type(viewport[key]) not in (int, float) or not 0 < viewport[key] < float('inf')
                   for key in ('width', 'height', 'pixelRatio'))
            or not is_sha256(run['database']['sha256'])):
            raise ValueError('unexpected_real50k_home_run')
        summary[platform] = verify_home_samples(run)
    environment = runs['android']['androidEnvironment']
    verify_emulator(environment['device'], baseline)
    if (environment['device']['runtimeCommit'] != runs['android']['baseCommit']
        or tuple(runs['android']['viewport'][key] for key in ('width', 'height', 'pixelRatio')) != (750, 1334, 2)
        or environment['exportedFiles'] != len(baseline['packageFiles']) + 3
        or any(not is_sha256(environment[key]) for key in (
            'apkSha256', 'deviceSha256', 'transportSha256', 'hostArtifactRestoreSha256'))
        or not is_sha256(runs['windows']['runnerArtifactsSha256'])):
        raise ValueError('unexpected_real50k_home_capture')
    return dict(scope='isolated_loaded_home_profile', words=WORD_COUNT, samples_per_page=TRANSITIONS,
                ready_budget_us=BUDGET_MICROS, platforms=summary,
                physical_android_device_tested=False, physical_display_measured=False)


def verify_question_types_reference(proof, baseline, *, platforms=('windows', 'android')):
    verify_scope(proof, baseline, 'wordbook.p6.real50k-question-types.v1')
    runs = proof['platforms']
    if runs.keys() != set(platforms) or proof['words'] != WORD_COUNT:
        raise ValueError('unexpected_real50k_question_types_scope')
    probe = runs['android']['probeSha256']
    if (len(probe) != 2 or not all(is_sha256(value) for value in probe.values())
        or any(run['probeSha256'] != probe for run in runs.values())):
        raise ValueError('unexpected_real50k_question_types_scope')

    scope = {}
    orders = set()
    for platform, run in runs.items():
        cases = run['cases']
        phases = run['phases']
        if (cases.keys() != set(MODES) or len({case['sessionId'] for case in cases.values()}) != len(MODES)
            or run['memoryEvents'] != len(MODES) * TOTAL_ANSWERS
            or run['installedFiles'] != len(baseline['packageFiles'])
            or not all(is_sha256(run[key]) for key in ('databaseSha256', 'runnerEvidenceSha256'))
            or phases.keys() != {'install', 'reopen'} or phases['install']['pid'] == phases['reopen']['pid']):
            raise ValueError('unexpected_real50k_question_types_runtime')
        for phase, row in phases.items():
            if ((row['phase'], row['platform'], row['buildMode'], row['words']) != (phase, platform, 'profile', WORD_COUNT)
                or type(row['pid']) is not int or row['pid'] <= 0
                or any(row[key] != baseline[key] for key in ('sourceSha256', 'packageSha256'))
                or not all(is_sha256(row[key]) for key in ('logSha256', 'reportSha256'))):
                raise ValueError('unexpected_real50k_question_types_runtime')
        scope[platform] = {}
        for mode, case in cases.items():
            if ((case['queue'], case['receipts']) != (WORD_COUNT, TOTAL_ANSWERS)
                or case['remembered'] != sum(index % 4 != 2 for index in range(TOTAL_ANSWERS))
                or not is_sha256(case['orderedItemsSha256'])):
                raise ValueError('unexpected_real50k_question_types_session')
            orders.add(case['orderedItemsSha256'])
            samples = [case['firstResume'], *case['continued']]
            if [row['index'] for row in samples] != list(range(INSTALL_ANSWERS, TOTAL_ANSWERS)):
                raise ValueError('unexpected_real50k_question_types_samples')
            for row in samples:
                index = row['index']
                kind = resolved(mode, index)
                evaluation = row['evaluationMicros']
                if ((row['resolvedType'], row['nextType']) != (kind, resolved(mode, index + 1))
                    or row['remembered'] is not (index % 4 != 2)
                    or type(row['nextScrolled']) is not bool
                    or (evaluation is not None if kind == 'flashcard' else type(evaluation) is not int or evaluation <= 0)
                    or any(type(row[key]) is not int or row[key] <= 0 for key in ('interactiveMicros', 'settledMicros'))
                    or row['interactiveMicros'] > row['settledMicros']):
                    raise ValueError('unexpected_real50k_question_types_samples')
            advance = timings(samples[1:], 'interactiveMicros')
            if case['advance'] != advance or case['objectiveEvaluation'] != timings(samples[1:], 'evaluationMicros'):
                raise ValueError('unexpected_real50k_question_types_measurement')
            scope[platform][mode] = dict(advance_p95_us=advance['p95Micros'],
                                        evaluation_p95_us=case['objectiveEvaluation']['p95Micros'])
    device = runs['android']['android']['device']
    ordered = baseline['models']['canonical']['closedDatabase']['orderedItemIdentitySha256']
    if (orders != {ordered} or not re.fullmatch(r'emulator-\d+', device['serial'])
        or not re.fullmatch(r'[a-f0-9-]{36}', device['bootId'])
        or (device['kernelQemu'], device['airplane'], device['wifi'], device['data'], device['readOnly'])
        != ('1', '1', '0', '0', True)
        or runs['android']['android']['exportedFiles'] != runs['android']['installedFiles'] + 4
        or not is_sha256(runs['android']['android']['apkSha256'])):
        raise ValueError('unexpected_real50k_question_types_capture')
    return dict(scope='isolated_real50k_other_question_types', words=WORD_COUNT, receipts_per_mode=TOTAL_ANSWERS,
                platforms=scope, physical_android_device_tested=False, physical_display_measured=False)


def verify_question_types_layout_comparison(before, after, baseline):
    summaries = [verify_question_types_reference(run, baseline, platforms=('android',)) for run in (before, after)]
    old, new = (run['platforms']['android'] for run in (before, after))
    old_env, new_env = (report['android']['device'] for report in (old, new))
    expected_view = {'width': 750.0, 'height': 1334.0, 'pixelRatio': 2.0}
    if (not old_env.get('avdHome')
        or any(old_env[key] != new_env.get(key) for key in ('serial', 'avd', 'api', 'abi', 'avdHome'))
        or old_env['bootId'] == new_env['bootId'] or old['android']['apkSha256'] == new['android']['apkSha256']
        or old['probeSha256'] != new['probeSha256']
        or any(phase['viewport'] != expected_view for run in (old, new) for phase in run['phases'].values())):
        raise ValueError('unexpected_real50k_choice_layout_comparison')
    results = {}
    for label, run, summary in zip(('baseline', 'optimized'), (old, new), summaries, strict=True):
        cases = run['cases']
        results[label] = {mode: dict(summary['platforms']['android'][mode],
                                    scrolled=sum(row['nextScrolled'] for row in (case['firstResume'], *case['continued'])))
                          for mode, case in cases.items()}
    return dict(scope='offline_emulator_narrow_practice_layout', screen_dp=[375, 667], words=WORD_COUNT,
                receipts_per_mode=TOTAL_ANSWERS, physical_android_device_tested=False, runs=results)


def verify_repeat_samples(run):
    samples = run['samples']
    if [sample['questionIndex'] for sample in samples] != list(range(1, ANSWER_COUNT + 1)):
        raise ValueError('unexpected_real50k_repeat_question_indices')
    for sample in samples:
        names = ('interactiveMicros', 'rasterFinishMicros', 'commitMicros', 'buildMicros', 'rasterMicros')
        if (any(type(sample[key]) is not int or sample[key] <= 0 for key in names)
            or type(sample['scrolled']) is not bool
            or sample['rasterFinishMicros'] < sum(sample[key] for key in names[2:])):
            raise ValueError('unexpected_real50k_repeat_samples')
    stats = summarize_answer_timings(samples[1:])
    if (run['followingInteractive'] != stats['interactiveMicros']
        or run['followingRasterFinish'] != stats['rasterFinishMicros']):
        raise ValueError('unexpected_real50k_repeat_summary')


def verify_profile_repeat_reference(proof, baseline):
    verify_scope(proof, baseline, 'wordbook.p6.real50k-android-profile-repeats.v1')
    rounds = proof['rounds']
    if (len(rounds) != 2 or (proof['platform'], proof['buildMode'], proof['screenDp'], proof['answersPerRound'])
        != ('android', 'profile', [375, 667], ANSWER_COUNT)):
        raise ValueError('unexpected_real50k_repeat_rounds')
    if (len({run['device']['bootId'] for run in rounds}) != len(rounds)
        or len({run['device']['runtimeCommit'] for run in rounds}) != 1
        or any(len({run[key] for run in rounds}) != len(rounds) for key in ('sessionId', 'traceSha256'))
        or len({run['closedDatabase']['applicationSha256'] for run in rounds}) != len(rounds)):
        raise ValueError('unexpected_real50k_repeat_independence')
    for run in rounds:
        verify_emulator(run['device'], baseline)
        closed = run['closedDatabase']
        verify_closed_catalog(closed, baseline, receipts=ANSWER_COUNT + 1, queue=WORD_COUNT)
        if (closed['projectionRows'] != WORD_COUNT or not is_sha256(closed['applicationSha256'])
            or run['installPid'] == run['reopenPid']
            or any(type(run[key]) is not int or run[key] <= 0 for key in ('installPid', 'reopenPid'))
            or run['transport']['files'] != len(baseline['packageFiles']) + 5
            or not is_sha256(run['transport']['sha256'])
            or any(not is_sha256(run[key]) for key in ('deviceSha256', 'traceSha256', 'hostArtifactRestoreSha256',
                'installLogSha256', 'reopenLogSha256', 'installReportSha256', 'reopenReportSha256'))):
            raise ValueError('unexpected_real50k_repeat_capture')
        verify_repeat_samples(run)
    stats = summarize_answer_timings([sample for run in rounds for sample in run['samples'][1:]])
    if proof['pooledFollowing'] != stats:
        raise ValueError('unexpected_real50k_repeat_pooled_summary')
    return dict(scope='offline_emulator_flashcard_profile', words=WORD_COUNT, rounds=len(rounds),
                answers_per_round=ANSWER_COUNT, following_samples=stats['interactiveMicros']['count'],
                interactive_p95_us=stats['interactiveMicros']['p95Micros'],
                raster_finish_p95_us=stats['rasterFinishMicros']['p95Micros'],
                physical_android_device_tested=False, physical_display_measured=False)
