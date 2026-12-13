"""Verify reading save and reopen with one APK on a dedicated offline AVD."""

import argparse
import json
import re
import shutil
import sqlite3
import subprocess
import tempfile
import time
from pathlib import Path

from capture_android_wordbook_audio import FLOOR, Device as AudioDevice, capture_phase, identify_qemu, rows
from inventory import digest
from local_capacity_android import APP, PRIVATE, Device, extract_batch, stopped, write
from local_directory_android import database_sidecars
from run_practice_process_recovery import REPO, stop_test_tree
from verify_reading_draft_process import PHASES as DRAFT_PHASES, verify as verify_draft_phases


TARGET = 'integration_test/reading_process_recovery_test.dart'
ROOT = f'{PRIVATE}/reading-recovery-648'
DATABASE = 'support/vocabulary.db'
WORDS = ('transfer', 'platform', 'wait')


def system_state(device, environment):
    state = {
        'bootId': device.read('shell', 'cat', '/proc/sys/kernel/random/boot_id'),
        'airplane': device.read('shell', 'settings', 'get', 'global', 'airplane_mode_on'),
        'wifi': device.read('shell', 'settings', 'get', 'global', 'wifi_on'),
        'data': device.read('shell', 'settings', 'get', 'global', 'mobile_data'),
        'display': device.read('shell', 'wm', 'size'),
        'density': device.read('shell', 'wm', 'density'),
        'fontScale': device.read('shell', 'settings', 'get', 'system', 'font_scale'),
    }
    if (state['bootId'], state['airplane'], state['wifi'], state['data']) != (
        environment['bootId'], '1', '0', '0',
    ):
        raise ValueError('expected the same offline emulator boot')
    connectivity = device.read('shell', 'dumpsys', 'connectivity')
    default = re.search(r'^\s*Active default network:\s*(\S+)', connectivity, re.MULTILINE)
    if default is None or default.group(1).lower() not in {'none', 'null'}:
        raise ValueError('the emulator must have no active default network')
    state['defaultNetwork'] = default.group(1)
    if 'soundEffects' in environment:
        state['soundEffects'] = device.read('shell', 'settings', 'get', 'system', 'sound_effects_enabled')
        if state['soundEffects'] != '0':
            raise ValueError('Android touch sound effects must be off during speech measurement')
    return state


def wait_for_report(device, process, filename, timeout):
    path = f'{ROOT}/{filename}'
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        contents = device.private('sh', '-c', f"'if test -s {path}; then cat {path}; fi'")
        if contents:
            try:
                return json.loads(contents)
            except json.JSONDecodeError:
                pass
        if process.poll() is not None:
            break
        time.sleep(.25)
    raise RuntimeError(f'No complete test report at {filename}')


def save_in_background(device, process, args):
    ready = wait_for_report(device, process, 'background-ready.json', 100)
    assert device.read('shell', 'pidof', APP).split() == [str(ready['pid'])]
    assert ready['previousParagraph'] == 0 and ready['targetParagraph'] == 2
    assert ready['scrollOffset'] > 0
    device.read('shell', 'input', 'keyevent', 'KEYCODE_HOME')
    report = wait_for_report(device, process, 'save.json', 45)
    assert report['pid'] == ready['pid'] and report['paragraph'] == ready['targetParagraph']
    assert report['backgroundState'] in {'hidden', 'paused'}
    for _ in range(20):
        focus = re.search(r'^\s*mCurrentFocus=(.+)$', device.read('shell', 'dumpsys', 'window'), re.M)
        if focus and focus.group(1) != 'null' and APP not in focus.group(1):
            write(args.out / 'home-focus.json', {'foregroundWindow': focus.group(1)})
            return report
        time.sleep(.25)
    raise RuntimeError('Home did not leave the reading application')


def capture_reading_audio(device, process, args, environment):
    ready = wait_for_report(device, process, 'audio-save/ready.json', 160)
    audio_device = AudioDevice(args.adb, args.device, args.avd, ROOT.rsplit('/', 1)[-1])
    qemu = identify_qemu(environment['launcherPid'], audio_device)
    folder = args.out / 'audio-save'
    try:
        capture_phase(audio_device, 'save', folder, qemu, args.audio_meter)
    except TimeoutError:
        diagnostics = {
            'audio-service': ('shell', 'dumpsys', 'audio'),
            'audio-flinger': ('shell', 'dumpsys', 'media.audio_flinger'),
            'app-log': ('shell', 'run-as', APP, 'sh', '-c', f"'cat {ROOT}/support/logs/app-*.log'"),
            'app-logcat': ('logcat', '-d', '--pid', str(ready['pid']), '-t', '6000'),
        }
        for name, command in diagnostics.items():
            try:
                log = audio_device.call(*command, check=False)
                (folder / f'{name}.txt').write_bytes(log.stdout + log.stderr)
            except (OSError, subprocess.TimeoutExpired) as error:
                print(f'Could not save {name}: {error}', flush=True)
        raise
    (folder / 'audio-service.txt').write_text(device.read('shell', 'dumpsys', 'audio') + '\n', encoding='utf-8')
    markers = {}
    for name in ('reading-voice', 'paused-reading', 'paused-reading-end'):
        markers[name] = wait_for_report(device, process, f'audio-save/{name}.json', 15)
        write(folder / f'{name}.json', markers[name])
    capture = json.loads((folder / 'capture.json').read_bytes())
    best = min(capture['clock'], key=lambda sample: sample['hostAfterMs'] - sample['hostBeforeMs'])
    start = markers['paused-reading']['epochMs'] + best['hostAfterMs'] - best['guestMs']
    end = markers['paused-reading-end']['epochMs'] + best['hostBeforeMs'] - best['guestMs']
    samples = [peak for stamp, _, peak in rows(folder / 'audio-peaks.csv', qemu) if start <= stamp <= end]
    peak = max(samples, default=0.0)
    if end - start < 600 or len(samples) < 14 or peak >= FLOOR:
        raise RuntimeError(f'Paused reader PCM was {peak:.6g} across {len(samples)} samples in {end - start} ms')
    voice = markers['reading-voice']
    assert voice['locale'].startswith('en') and voice['network_required'] == '0'
    assert 'notInstalled' not in voice.get('features', '').split('\t')
    assert ready['installedEnUs'] is True and ready['paragraphNumber'] == 3 and ready['word'] == 'transfer'
    write(folder / 'reading-verified.json', {
        'ready': ready, 'voice': voice, 'qemuPid': qemu,
        'pausedReading': {'samples': len(samples), 'peak': peak, 'durationMs': end - start},
        'meterCsvSha256': digest(folder / 'audio-peaks.csv'),
    })


def drive(device, args, phase, environment):
    device.private('sh', '-c', f"'printf %s {phase} > {ROOT}/reading-phase'")
    command = [
        str(args.flutter), 'drive', '--profile', '--no-pub', '--keep-app-running',
        '--timeout=240', '-d', args.device, '--target', TARGET,
        '--driver', 'test_driver/lexicon_android_acceptance.dart',
        '--use-application-binary', str(args.apk),
    ]
    log_path = args.out / f'{phase}.log'
    with log_path.open('x', encoding='utf-8') as log:
        process = subprocess.Popen(
            command, cwd=REPO, stdout=log, stderr=subprocess.STDOUT,
            creationflags=subprocess.CREATE_NO_WINDOW,
        )
        try:
            if args.background and phase == 'save':
                report = save_in_background(device, process, args)
            else:
                if args.audio_meter is not None and phase == 'save':
                    capture_reading_audio(device, process, args, environment)
                if process.wait(timeout=360) != 0:
                    raise RuntimeError(f'Android {phase} failed. See {log_path}')
                if 'All tests passed.' not in log_path.read_text(encoding='utf-8'):
                    raise RuntimeError(f'Android {phase} reported no passing test')
                report = json.loads(device.private('cat', f'{ROOT}/{phase}.json'))
            pid = device.read('shell', 'pidof', APP)
            if pid.split() != [str(report['pid'])]:
                raise RuntimeError('report PID does not identify the active app')
        finally:
            stop_test_tree(process)
            device.read('shell', 'am', 'force-stop', APP)
    stopped(device)
    action = 'saved before force-stop' if args.background and phase == 'save' else 'passed'
    print(f'Android {phase} {action} in PID {report["pid"]}.', flush=True)
    return report


def verify(archive, save, reopen, sidecars, *, deleted_source=False, audio=None):
    assert save['pid'] != reopen['pid']
    assert save['title'] == reopen['title'] == 'Station transfer'
    assert save['targets'] == reopen['targets']
    assert tuple(target['word'] for target in reopen['targets']) == WORDS
    assert all(target['sourceName'] == 'Station words' for target in reopen['targets'])
    if deleted_source:
        book = save['deletedSourceBookId']
        assert type(book) is int and book > 0 and book == reopen['deletedSourceBookId']
        assert {target['book'] for target in reopen['targets']} == {book}
        assert reopen['practiceCandidates'] == 0
    assert reopen['progress']['openedAt'] > save['progress']['openedAt']
    assert reopen['resumedParagraph'] == save['paragraph'] == 2
    for phase, report in [('save', save), ('reopen', reopen)]:
        paragraph = 2 if phase == 'save' else 3
        assert report['phase'] == phase and report['platform'] == 'android'
        assert not report['offlineApplicationHttp']
        assert report['viewport'] == {'widthDp': 375, 'heightDp': 667}
        assert report['scaledText16'] > 16
        assert report['paragraph'] == paragraph
        assert report['progress'] | {'openedAt': 0} == {
            'status': 1, 'paragraph': paragraph, 'openedAt': 0, 'unfamiliar': [0],
            'translations': [2], 'answers': [0],
        }
        assert report['receipts'] == report['memoryEvents'] == 0

    with tempfile.TemporaryDirectory(prefix='reading-verify-', dir=archive.parent) as scratch:
        copy = Path(scratch) / 'reading.db'
        shutil.copyfile(archive / DATABASE, copy)
        for suffix in sidecars:
            shutil.copyfile(archive / f'{DATABASE}{suffix}', copy.with_name(copy.name + suffix))
        db = sqlite3.connect(copy.as_uri() + '?mode=ro', uri=True)
        try:
            assert db.execute('PRAGMA quick_check').fetchall() == [('ok',)]
            ((material_id, title, payload, progress),) = db.execute(
                'SELECT id,title,payload,progress FROM study_reading_material_v1'
            ).fetchall()
            assert title == reopen['title']
            assert json.loads(payload)['targets'] == reopen['targets']
            assert json.loads(progress) == reopen['progress']
            assert db.execute(
                'SELECT target_index,word FROM study_reading_target_v1 '
                'WHERE material_id=? ORDER BY target_index', [material_id],
            ).fetchall() == list(enumerate(WORDS))
            tables = {name for (name,) in db.execute(
                "SELECT name FROM sqlite_schema WHERE type='table'")}
            empty_tables = {'practice_answer_receipts', 'word_memory_events'}
            if deleted_source:
                empty_tables.add('practice_sessions')
                assert db.execute('SELECT 1 FROM wordbooks WHERE id=?', [book]).fetchall() == []
                assert db.execute('SELECT 1 FROM words WHERE wordbook_id=?', [book]).fetchall() == []
            if audio is not None:
                played = audio['ready']
                assert db.execute(
                    'SELECT word,wordbook_id FROM words WHERE id=?', [played['wordId']],
                ).fetchall() == [(played['word'], played['wordbookId'])]
            for table in empty_tables & tables:
                assert db.execute(f'SELECT count(*) FROM {table}').fetchone()[0] == 0
        finally:
            db.close()


def capture_draft_phases(device, args, environment):
    archive = args.out / 'closed'
    observed, digests = {}, {}
    for phase in DRAFT_PHASES:
        observed[f'{phase}Before'] = system_state(device, environment)
        report = drive(device, args, phase, environment)
        observed[f'{phase}After'] = system_state(device, environment)
        sidecars = database_sidecars(device, ROOT, DATABASE)
        paths = [f'{phase}.json', DATABASE, *(f'{DATABASE}{suffix}' for suffix in sidecars)]
        digests[phase] = device.hashes(ROOT, paths)
        destination = archive / phase
        destination.mkdir(parents=True)
        extract_batch(device, ROOT, paths, digests[phase], destination)
        assert json.loads((destination / f'{phase}.json').read_bytes()) == report
    evidence = verify_draft_phases(archive)
    write(args.out / 'verified.json', {
        'apkSha256': digest(args.apk),
        'probeSha256': {path: digest(REPO / path) for path in (
            TARGET, 'integration_test/reading_draft_process_case.dart',
        )},
        'environment': environment,
        'networkAndViewport': observed,
        'closedFilesSha256': digests,
        **evidence,
    })
    print('Verified drafts, saved versions and reading progress in three offline Android processes.', flush=True)


def run(args):
    environment = json.loads(args.environment.read_bytes())
    if environment['readOnly'] is not True or (environment['serial'], environment['avd']) != (
        args.device, args.avd,
    ):
        raise ValueError('expected a named read-only emulator')
    if args.audio_meter is not None and (
        not args.audio_meter.is_file() or type(environment.get('launcherPid')) is not int
        or environment['launcherPid'] <= 0
        or environment.get('soundEffects') != '0'
    ):
        raise ValueError('capturing audio requires the owned emulator launcher PID, meter and touch sounds off')
    device = Device(args.adb, args.device, args.avd)
    args.out.mkdir()
    system_state(device, environment)
    stopped(device)
    install = device.read('install', '-r', str(args.apk))
    if 'Success' not in install.splitlines():
        raise RuntimeError(f'Android test APK installation failed: {install}')
    device.read('shell', 'settings', 'put', 'system', 'font_scale', '1.4')
    device.private('mkdir', '-p', PRIVATE)
    if device.private('sh', '-c', f"'test ! -e {ROOT} && echo absent'") != 'absent':
        raise ValueError('isolated reading root already exists')
    device.private('mkdir', ROOT)
    device.private('touch', f'{ROOT}/.practice-process-test')
    if args.draft_versions:
        capture_draft_phases(device, args, environment)
        return
    observed = {}
    reports = []
    for phase in ('save', 'reopen'):
        observed[f'{phase}Before'] = system_state(device, environment)
        reports.append(drive(device, args, phase, environment))
        observed[f'{phase}After'] = system_state(device, environment)

    sidecars = database_sidecars(device, ROOT, DATABASE)
    paths = ['save.json', 'reopen.json', DATABASE, *(f'{DATABASE}{suffix}' for suffix in sidecars)]
    if args.background:
        paths.append('background-ready.json')
    hashes = device.hashes(ROOT, paths)
    archive = args.out / 'closed'
    archive.mkdir()
    extract_batch(device, ROOT, paths, hashes, archive)
    for phase, report in zip(('save', 'reopen'), reports, strict=True):
        assert json.loads((archive / f'{phase}.json').read_bytes()) == report
    evidence = {}
    audio = None
    if args.audio_meter is not None:
        audio = json.loads((args.out / 'audio-save/reading-verified.json').read_bytes())
        assert audio['ready']['pid'] == reports[0]['pid']
        evidence['audio'] = audio
    verify(archive, *reports, sidecars, deleted_source=args.deleted_source, audio=audio)
    if args.background:
        ready = json.loads((archive / 'background-ready.json').read_bytes())
        assert ready['pid'] == reports[0]['pid'] and ready['previousParagraph'] == 0
        assert ready['targetParagraph'] == reports[0]['paragraph'] == reports[1]['resumedParagraph']
        assert ready['scrollOffset'] > 0 and reports[0]['backgroundState'] in {'hidden', 'paused'}
        focus = json.loads((args.out / 'home-focus.json').read_bytes())
        assert focus['foregroundWindow'] != 'null' and APP not in focus['foregroundWindow']
        evidence['background'] = {
            'ready': ready, 'state': reports[0]['backgroundState'], **focus,
        }
    if args.deleted_source:
        evidence['deletedSource'] = {
            'wordbookId': reports[1]['deletedSourceBookId'],
            'practiceCandidates': reports[1]['practiceCandidates'],
        }
    write(args.out / 'verified.json', {
        'apkSha256': digest(args.apk), 'probeSha256': digest(REPO / TARGET),
        'driverSha256': digest(Path(__file__)),
        'environment': environment, 'networkAndViewport': observed,
        'closedFilesSha256': hashes, 'sqliteQuickCheck': 'ok', 'pids': [
            report['pid'] for report in reports
        ], 'paragraphNumbers': {
            'saved': reports[0]['paragraph'] + 1,
            'resumed': reports[1]['resumedParagraph'] + 1,
            'afterWordList': reports[1]['paragraph'] + 1,
        }, 'materialCount': 1, 'targetCount': 3, 'receipts': 0, 'memoryEvents': 0,
        **evidence,
    })
    print('Verified two offline app processes and the archived SQLite rows.', flush=True)


def main():
    if not __debug__:
        raise RuntimeError('verification requires enabled assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('adb', 'flutter', 'apk', 'out', 'environment'):
        parser.add_argument(f'--{key}', type=lambda value: Path(value).resolve(), required=True)
    for key in ('device', 'avd'):
        parser.add_argument(f'--{key}', required=True)
    workflow = parser.add_mutually_exclusive_group()
    workflow.add_argument('--background', action='store_true',
                          help='Press Home while the reading gesture is held, then stop and reopen')
    workflow.add_argument('--deleted-source', action='store_true',
                          help='Verify the source wordbook was deleted and replay remains unavailable')
    workflow.add_argument('--draft-versions', action='store_true',
                          help='Verify staged reading drafts and stored versions in three offline processes')
    workflow.add_argument('--audio-meter', type=lambda value: Path(value).resolve(),
                          help='Capture the reader and queue on the dedicated emulator')
    run(parser.parse_args())


if __name__ == '__main__':
    main()
