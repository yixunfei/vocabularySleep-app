"""Compile the contender's standard main and stage only its test APK assets."""
from contextlib import contextmanager
import hashlib
from pathlib import Path, PurePosixPath
import shutil
import subprocess
import zipfile

from run_android_practice_process_recovery import REPO, NO_WINDOW


def extract_bundle(apk, destination):
    if destination.exists():
        raise RuntimeError('Refusing an existing extracted bundle')
    with zipfile.ZipFile(apk) as archive:
        entries = []
        for info in archive.infolist():
            prefix = 'assets/flutter_assets/'
            if not info.filename.startswith(prefix) or info.is_dir():
                continue
            if info.orig_filename != info.filename:
                raise RuntimeError('Normalized or truncated Flutter asset path')
            relative = info.filename[len(prefix):]
            parts = PurePosixPath(relative).parts
            if not parts or '..' in parts or '\\' in relative or ':' in relative or relative.startswith('/'):
                raise RuntimeError('Unsafe Flutter asset path')
            entries.append((info, relative))
        if not any(relative == 'kernel_blob.bin' for _, relative in entries):
            raise RuntimeError('Contender APK lacks a compiled kernel')
        if len({relative.casefold() for _, relative in entries}) != len(entries):
            raise RuntimeError('Duplicate Flutter asset paths')
        destination.mkdir(parents=True)
        for info, relative in entries:
            output = destination / relative
            output.parent.mkdir(parents=True, exist_ok=True)
            with archive.open(info) as source, output.open('xb') as target:
                shutil.copyfileobj(source, target)


def prepare_bundle(run):
    run.verify_device()
    print(f'Compiling standard-main contender: {run.root}', flush=True)
    command = [run.flutter, 'build', 'apk', '--debug', '--no-pub', '--target-platform',
               'android-x64', '-t', 'integration_test/practice_process_contender.dart',
               *run.definitions('contender')]
    with (run.root / 'contender-build.log').open('w', encoding='utf-8') as output:
        subprocess.run(command, cwd=REPO, stdout=output, stderr=subprocess.STDOUT,
                       check=True, timeout=1800, creationflags=NO_WINDOW)
    apk = run.root / 'contender.apk'
    shutil.copyfile(REPO / 'build/app/outputs/flutter-apk/app-debug.apk', apk)
    bundle = run.root / 'contender-bundle'
    extract_bundle(apk, bundle)
    run.metadata['contender_apk_sha256'] = digest(apk)
    return bundle


def digest(path):
    with path.open('rb') as source:
        return hashlib.file_digest(source, 'sha256').hexdigest()


@contextmanager
def staged_bundle(project, source):
    target = project / 'android/app/src/debug/assets/ownership_flutter_assets'
    if target.exists() or target.is_symlink():
        raise RuntimeError('Refusing existing contender assets')
    if not target.resolve().is_relative_to(project.resolve()):
        raise RuntimeError('Contender assets must remain inside the project')
    owned_path = target.resolve()
    if not (source / 'kernel_blob.bin').is_file():
        raise RuntimeError('Missing contender kernel')
    expected = {}
    expected_directories = set()
    for file in source.rglob('*'):
        if file.is_symlink():
            raise RuntimeError('Symlinked contender assets are not allowed')
        if file.is_file():
            expected[file.relative_to(source).as_posix()] = digest(file)
        elif file.is_dir():
            expected_directories.add(file.relative_to(source).as_posix())
    try:
        shutil.copytree(source, target)
        yield
    finally:
        if target.is_symlink() or target.resolve() != owned_path:
            raise RuntimeError('Contender asset root changed externally; preserved for inspection')
        files = list(target.rglob('*')) if target.exists() else []
        if any(p.is_symlink() for p in files):
            raise RuntimeError('Contender assets contain external symlinks; preserved for inspection')
        actual = {p.relative_to(target).as_posix(): digest(p) for p in files if p.is_file()}
        actual_directories = {p.relative_to(target).as_posix() for p in files if p.is_dir()}
        if actual != expected or actual_directories != expected_directories:
            raise RuntimeError('Contender assets changed externally; preserved for inspection')
        # Delete only the complete, hash-verified owned tree, one path at a time.
        for file in files:
            if file.is_file():
                file.unlink()
        for directory in sorted((p for p in files if p.is_dir()), key=lambda p: len(p.parts), reverse=True):
            directory.rmdir()
        target.rmdir()
