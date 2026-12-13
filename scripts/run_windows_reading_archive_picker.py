"""Run the Windows reading archive probe alongside its native dialogs."""

import argparse
import json
import os
import shutil
import subprocess
import time
from hashlib import sha256
from pathlib import Path

from reading_archive_evidence import DATABASE, verify_closed, verify_round_trip


KERNEL = 'data/flutter_assets/kernel_blob.bin'
PROBE = b'Windows system picker round trip of a reading material'
FILES_ENV = 'READING_ARCHIVE_WINDOWS_TEST_FILES'
MARKER_TIMEOUT = 210


def wait_for_marker(process, folder, step, log_path):
    path = folder / f'{step}.json'
    deadline = time.monotonic() + MARKER_TIMEOUT
    while time.monotonic() < deadline:
        if path.is_file():
            result = json.loads(path.read_bytes())
            if result['pid'] != process.pid:
                raise RuntimeError(f'Unexpected PID in {path}')
            return result
        if process.poll() is not None:
            raise RuntimeError(f'Probe exited before {step} with code {process.returncode}')
        if b'Some tests failed.' in log_path.read_bytes():
            raise RuntimeError(f'Probe failed before {step}. See {log_path}')
        time.sleep(.2)
    raise TimeoutError(f'Probe did not complete {step}')


def run_phase(executable, out, base, files, phase, instructions, stepwise):
    control = base / phase
    folder = control / phase
    folder.mkdir(parents=True)
    for path in (control, folder):
        (path / '.practice-process-test').touch(exist_ok=False)
    (control / 'phase').write_text(phase, encoding='ascii')
    env = {
        **os.environ,
        'PRACTICE_PROCESS_TEST_BASE': str(base),
        'PRACTICE_PROCESS_TEST_ROOT': str(control),
        FILES_ENV: str(files),
    }
    log_path = out / f'{phase}.log'
    with log_path.open('xb') as log:
        process = subprocess.Popen([str(executable)], cwd=executable.parent, env=env,
                                   stdout=log, stderr=subprocess.STDOUT)
        try:
            for marker, instruction in instructions:
                wait_for_marker(process, folder, marker, log_path)
                print(instruction, flush=True)
                if marker.startswith('before-'):
                    if stepwise:
                        input('Press Enter when the operator is ready. ')
                    (folder / f'{marker}.continue').touch(exist_ok=False)
            result = wait_for_marker(process, folder, 'result', log_path)
        finally:
            if process.poll() is None:
                process.terminate()
            process.wait(timeout=20)

    snapshot = out / f'closed-{phase}'
    (snapshot / 'support').mkdir(parents=True)
    for relative in ('result.json', DATABASE, DATABASE + '-wal', DATABASE + '-shm'):
        source = folder / relative
        if source.is_file():
            shutil.copyfile(source, snapshot / relative)
        elif relative in ('result.json', DATABASE):
            raise FileNotFoundError(source)
    return result


def run(executable, out, stepwise):
    if os.name != 'nt' or not __debug__:
        raise RuntimeError('Run on Windows with Python assertions enabled')
    kernel = executable.parent / KERNEL
    if not executable.is_file():
        raise FileNotFoundError(executable)
    kernel_bytes = kernel.read_bytes()
    if any(marker not in kernel_bytes for marker in (
        PROBE, FILES_ENV.encode('ascii'), b'Cancel this dialog (Esc)', b'importDirectory',
    )):
        raise ValueError('Expected the Windows reading archive picker build with path checks')
    out.mkdir()
    files = out / '阅读归档 样本'
    files.mkdir()
    base = out / 'sandbox'
    archive = files / '已保存 材料.json'
    (files / '取消预览 空目录').mkdir()
    broken = files / '损坏归档 样本' / '损坏 文件.json'
    broken.parent.mkdir()
    broken.write_text('{"format":', encoding='utf-8')
    exported = run_phase(executable, out, base, files, 'export', [
        ('system-save', f'Save the archive to {archive}'),
    ], stepwise)
    if not archive.is_file() or exported['pickerSelections'] != [str(archive)]:
        raise RuntimeError(f'The native save did not create {archive}')
    imported = run_phase(executable, out, base, files, 'import', [
        ('system-first', f'Open {archive}'),
        ('before-cancel', 'The next Open dialog must be cancelled with Esc.'),
        ('system-cancel', 'Cancel this dialog with Esc to keep the first preview.'),
        ('before-same-file', f'The next Open dialog must select {archive} again.'),
        ('system-same-file', f'Open {archive} again'),
        ('before-broken', f'The next Open dialog must select {broken}.'),
        ('system-broken', f'Open {broken}'),
    ], stepwise)
    assert imported['pickerSelections'] == [str(archive), None, str(archive), str(broken)]
    verify_round_trip(archive, exported, imported)
    counts = [verify_closed(out, 'export', exported), verify_closed(out, 'import', imported)]
    assert counts == [(1, 1), (2, 2)]
    (out / 'verified.json').write_text(json.dumps({
        'pids': [exported['pid'], imported['pid']],
        'archive': str(archive.relative_to(out)),
        'archiveSha256': sha256(archive.read_bytes()).hexdigest(),
        'kernelSha256': sha256(kernel_bytes).hexdigest(),
        'materialsAndIndexedTargets': counts,
        'sqliteQuickCheck': 'ok',
    }, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print('Verified Windows reading archive and both closed databases.', flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--exe', required=True, type=lambda value: Path(value).resolve())
    parser.add_argument('--out', required=True, type=lambda value: Path(value).resolve())
    parser.add_argument('--stepwise', action='store_true',
                        help='pause between the import dialogs')
    args = parser.parse_args()
    run(args.exe, args.out, args.stepwise)


if __name__ == '__main__':
    main()
