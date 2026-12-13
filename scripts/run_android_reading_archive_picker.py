"""Drive the reading archive through Android DocumentsUI on an isolated AVD."""

import argparse
import json
import subprocess
from pathlib import Path

from inventory import digest
from local_capacity_android import APP, PRIVATE, Device, stopped, write
from local_directory_android import database_sidecars
from reading_archive_evidence import DATABASE, verify_closed, verify_round_trip
from run_android_lexicon_directory_picker import DocumentsUi, SHARED
from run_android_lexicon_directory_update_recovery import assert_pid, await_marker, capture
from run_android_reading_recovery import system_state
from run_practice_process_recovery import REPO, stop_test_tree


TARGET = 'integration_test/reading_archive_android_picker_test.dart'
ROOT = f'{PRIVATE}/reading-archive-658'
FOLDER = 'Plan658Reading'
SHARED_ROOT = f'{SHARED}/{FOLDER}'
EXPORTED = 'reading-materials.json'
BROKEN = 'broken.json'


def choose_in_documents(ui, name=None):
    ui.open_documents()
    ui.tap('test-folder', lambda node: ui.documents(node) and node['text'] == FOLDER)
    if name is None:
        ui.tap('save-archive', lambda node: ui.documents(node)
               and node['text'].casefold() == 'save' and node['enabled'] == 'true')
    else:
        ui.tap(name, lambda node: ui.documents(node) and node['text'] == name)


def exercise(device, args, phase, ui):
    device.private('sh', '-c', f"'printf %s {phase} > {ROOT}/phase'")
    phase_root = f'{ROOT}/{phase}'
    command = [
        str(args.flutter), 'drive', '--profile', '--no-pub', '--keep-app-running',
        '--timeout=240', '-d', args.device, '--target', TARGET,
        '--driver', 'test_driver/lexicon_android_acceptance.dart',
        '--use-application-binary', str(args.apk),
    ]
    with (args.out / f'{phase}.log').open('x', encoding='utf-8') as log:
        process = subprocess.Popen(command, cwd=REPO, stdout=log, stderr=subprocess.STDOUT,
                                   creationflags=subprocess.CREATE_NO_WINDOW)
        try:
            def ready(step):
                report = await_marker(device, phase_root, f'{step}.json', process, timeout=150)
                assert_pid(device, phase_root, report['pid'])
                return report

            if phase == 'export':
                ready('system-save')
                choose_in_documents(ui)
            else:
                for step, filename in [('first', EXPORTED), ('cancel', None),
                                       ('same-file', EXPORTED), ('broken', BROKEN)]:
                    ready(f'system-{step}')
                    if filename is None:
                        ui.cancel()
                    else:
                        choose_in_documents(ui, filename)

            if process.wait(timeout=60) != 0:
                raise RuntimeError(f'{phase} integration driver failed')
            if 'All tests passed.' not in (args.out / f'{phase}.log').read_text(encoding='utf-8'):
                raise RuntimeError(f'{phase} driver produced no passing run')
            report = json.loads(device.private('cat', f'{phase_root}/result.json'))
            assert_pid(device, phase_root, report['pid'])
        finally:
            stop_test_tree(process)
            device.read('shell', 'am', 'force-stop', APP)
    stopped(device)
    paths = ['result.json', DATABASE]
    paths.extend(f'{DATABASE}{suffix}' for suffix in
                 database_sidecars(device, phase_root, DATABASE))
    hashes = capture(device, phase_root, paths, args.out / f'closed-{phase}')
    assert json.loads((args.out / f'closed-{phase}/result.json').read_bytes()) == report
    print(f'Android {phase} passed in PID {report["pid"]}.', flush=True)
    return report, hashes


def capture_export(device, out):
    exported = out / EXPORTED
    remote = f'{SHARED_ROOT}/{EXPORTED}'
    device.read('pull', remote, str(exported))
    assert device.read('shell', 'sha256sum', remote).split()[0] == digest(exported)
    bad_file = out / BROKEN
    bad_file.write_text('{"format":', encoding='utf-8')
    device.read('push', str(bad_file), f'{SHARED_ROOT}/{BROKEN}')
    assert device.read('shell', 'sha256sum', f'{SHARED_ROOT}/{BROKEN}').split()[0] == digest(bad_file)
    return exported


def run(args):
    environment = json.loads(args.environment.read_bytes())
    if environment['readOnly'] is not True or (environment['serial'], environment['avd']) != (
        args.device, args.avd,
    ):
        raise ValueError('expected the nominated read-only emulator')
    device = Device(args.adb, args.device, args.avd)
    args.out.mkdir()
    system_state(device, environment)
    stopped(device)
    assert 'Success' in device.read('install', '-r', str(args.apk)).splitlines()
    device.read('shell', 'settings', 'put', 'system', 'font_scale', '1.4')
    device.private('mkdir', '-p', PRIVATE)
    assert device.private('sh', '-c', f"'test ! -e {ROOT} && echo absent'") == 'absent'
    assert device.read('shell', f'test ! -e {SHARED_ROOT} && echo absent') == 'absent'
    device.read('shell', 'mkdir', '-p', SHARED_ROOT)
    for folder in (ROOT, f'{ROOT}/export', f'{ROOT}/import'):
        device.private('mkdir', folder)
        device.private('touch', f'{folder}/.practice-process-test')

    ui = DocumentsUi(device, args.out)
    network = {'exportBefore': system_state(device, environment)}
    export, export_hashes = exercise(device, args, 'export', ui)
    network['exportAfter'] = system_state(device, environment)
    exported = capture_export(device, args.out)
    network['importBefore'] = system_state(device, environment)
    imported, import_hashes = exercise(device, args, 'import', ui)
    network['importAfter'] = system_state(device, environment)
    for report in (export, imported):
        assert report['viewport'] == [375, 667]
        assert abs(report['scaledText16'] - 22.4) < .1
    verify_round_trip(exported, export, imported)
    assert verify_closed(args.out, 'export', export) == (1, 1)
    assert verify_closed(args.out, 'import', imported) == (2, 2)
    windows = sorted(args.out.glob('window-*.xml'))
    write(args.out / 'verified.json', {
        'environment': environment, 'network': network,
        'apkSha256': digest(args.apk), 'probeSha256': digest(REPO / TARGET),
        'probeSupportSha256': digest(REPO / 'integration_test/support/reading_archive_picker_probe.dart'),
        'driverSha256': digest(Path(__file__)),
        'evidenceVerifierSha256': digest(Path(__file__).with_name('reading_archive_evidence.py')),
        'archiveBytes': exported.stat().st_size, 'archiveSha256': digest(exported),
        'closedFilesSha256': {'export': export_hashes, 'import': import_hashes},
        'pids': [export['pid'], imported['pid']],
        'systemWindowsSha256': {window.name: digest(window) for window in windows},
        'sqliteQuickCheck': 'ok', 'materials': [1, 2], 'indexedTargets': [1, 2],
        'readingProgressRestored': True, 'cancelPreservedPreview': True,
        'corruptInputRejected': True,
    })
    print('Verified native DocumentsUI export and import plus both closed SQLite databases.', flush=True)


def main():
    if not __debug__:
        raise RuntimeError('verification requires enabled assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('adb', 'flutter', 'apk', 'out', 'environment'):
        parser.add_argument(f'--{key}', type=lambda value: Path(value).resolve(), required=True)
    for key in ('device', 'avd'):
        parser.add_argument(f'--{key}', required=True)
    run(parser.parse_args())


if __name__ == '__main__':
    main()
