"""Build and verify the isolated ARM64 reading acceptance kit."""

import hashlib
import json
import re
import shutil
import sqlite3
import subprocess
from contextlib import closing
from pathlib import Path
from zipfile import ZipFile


APP = 'group.zn.xianyushengxi.lexiconacceptance'
ABI = 'arm64-v8a'
APK = 'reading-arm64-debug.apk'
DATABASE = 'vocabulary.db'
FORMAT = 'android-reading-acceptance.v1'
MATERIAL = 'study_reading_material_v1'
INDEX = 'study_reading_target_v1'
TARGETS = ('transfer', 'platform', 'wait')
CATALOG = 'lib/l10n/catalog/app_texts.csv'
NATIVE = ('libflutter.so', 'libsqlite3.so', 'libfjs.so')
EMPTY_LEDGERS = ('practice_sessions', 'practice_answer_receipts', 'word_memory_events')


def sha256(file):
    with file.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def _read_object(path):
    value = json.loads(path.read_bytes())
    if not isinstance(value, dict):
        raise ValueError(f'{path.name} must contain a JSON object.')
    return value


def _output(command):
    result = subprocess.run(
        command, capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=60,
    )
    if result.returncode:
        raise ValueError(f'APK check failed: {result.stderr.strip() or result.stdout.strip()}')
    return result.stdout


def inspect_apk(apk, tools):
    badging = _output([tools / 'aapt.exe', 'dump', 'badging', apk])
    package = re.search(r"^package: name='([^']+)'", badging, re.MULTILINE)
    if not package or package.group(1) != APP or 'application-debuggable' not in badging.splitlines():
        raise ValueError(f'The APK must be the debuggable {APP} build.')
    signature = _output([tools / 'apksigner.bat', 'verify', '--verbose', apk])
    if 'Verified using v2 scheme (APK Signature Scheme v2): true' not in signature:
        raise ValueError('The expected APK v2 signature is missing.')
    with ZipFile(apk) as archive:
        names = archive.namelist()
        for library in NATIVE:
            name = f'lib/{ABI}/{library}'
            if names.count(name) != 1:
                raise ValueError(f'Expected exactly one {name}.')
            with archive.open(name) as stream:
                header = stream.read(20)
            if header[:6] != bytes.fromhex('7f454c460201') or header[18:20] != b'\xb7\x00':
                raise ValueError(f'{library} is not a little-endian AArch64 ELF64 library.')
        for entry in (CATALOG, 'kernel_blob.bin'):
            if names.count(f'assets/flutter_assets/{entry}') != 1:
                raise ValueError(f'The Flutter debug asset {entry} is missing or duplicated.')
        with archive.open(f'assets/flutter_assets/{CATALOG}') as stream:
            catalog = hashlib.file_digest(stream, 'sha256').hexdigest()
        abis = sorted({name.split('/')[1] for name in names
                       if name.startswith('lib/') and name.endswith('.so')})
    return {'apkSha256': sha256(apk), 'catalogSha256': catalog, 'includedAbis': abis,
            'aarch64Libraries': list(NATIVE)}


def _snapshot(connection):
    if connection.execute('PRAGMA quick_check').fetchall() != [('ok',)]:
        raise ValueError('The reading fixture failed SQLite quick_check.')
    row, = connection.execute(f'SELECT id,title,digest,status,opened_at,payload,progress FROM {MATERIAL}').fetchall()
    material_id, title, digest, status, opened_at, payload, raw_progress = row
    material = json.loads(payload)
    progress = json.loads(raw_progress)
    targets = connection.execute(
        f'SELECT target_index,word FROM {INDEX} WHERE material_id=? ORDER BY target_index',
        (material_id,),
    ).fetchall()
    if (title != 'Station transfer' or material['language'] != 'en' or
            targets != list(enumerate(TARGETS)) or
            tuple(target['word'] for target in material['targets']) != TARGETS or
            (status, opened_at) != (progress['status'], progress['openedAt'])):
        raise ValueError('The saved material or its index differs from the reading fixture.')
    tables = {name for name, in connection.execute("SELECT name FROM sqlite_schema WHERE type='table'")}
    for table in tables.intersection(EMPTY_LEDGERS):
        if connection.execute(f'SELECT 1 FROM {table} LIMIT 1').fetchone():
            raise ValueError('The reading fixture contains a formal practice record.')
    word = material['targets'][0]
    source = connection.execute(
        'SELECT w.word,b.name FROM words w JOIN wordbooks b ON b.id=w.wordbook_id '
        'WHERE w.id=? AND w.wordbook_id=?', (word['wordId'], word['book']),
    ).fetchone()
    if source != ('transfer', 'Station words'):
        raise ValueError('The test source needed to resume playback is missing.')
    return {'id': material_id, 'title': title, 'digest': digest, 'payload': payload,
            'progress': progress, 'words': list(TARGETS),
            'playbackWord': {'word': source[0], 'wordbook': source[1],
                             'wordId': word['wordId'], 'wordbookId': word['book']}}


def _has_unarchived_changes(database):
    for suffix in ('-wal', '-journal'):
        sidecar = database.with_name(database.name + suffix)
        if sidecar.exists() and sidecar.stat().st_size:
            return True
    return False


def prepare_fixture(source, destination):
    evidence = source / 'verified.json'
    report = _read_object(evidence)
    files = report['closedFilesSha256']
    original = source / 'closed' / 'support' / DATABASE
    original_sha = sha256(original)
    if (report['sqliteQuickCheck'] != 'ok' or report['materialCount'] != 1 or
            report['targetCount'] != 3 or report['receipts'] != 0 or report['memoryEvents'] != 0 or
            files.get(f'support/{DATABASE}') != original_sha or
            any(name.startswith(f'support/{DATABASE}-') for name in files) or
            _has_unarchived_changes(original)):
        raise ValueError('The verified closed database and its inventory are required.')
    if destination.exists():
        raise FileExistsError(destination)
    # The recorded digest identifies a complete closed snapshot. Immutable
    # access also avoids SQLite creating auxiliary files beside that evidence.
    with closing(sqlite3.connect(original.as_uri() + '?mode=ro&immutable=1', uri=True)) as db:
        before = _snapshot(db)
    ready = report['audio']['ready']
    if not all(before['playbackWord'][key] == ready[key] for key in ('word', 'wordId', 'wordbookId')):
        raise ValueError('The fixture source does not match the original playback evidence.')
    shutil.copyfile(original, destination)
    if sha256(destination) != original_sha:
        raise ValueError('The closed database changed during the copy.')
    reset = {'status': 0, 'paragraph': 0, 'openedAt': 0, 'unfamiliar': [],
             'translations': [], 'answers': []}
    with closing(sqlite3.connect(destination)) as db:
        if db.execute('PRAGMA journal_mode=DELETE').fetchone() != ('delete',):
            raise ValueError('The fixture copy must be a standalone SQLite file.')
        with db:
            updated = db.execute(
                f'UPDATE {MATERIAL} SET status=0, opened_at=0, progress=? WHERE id=?',
                (json.dumps(reset, separators=(',', ':')), before['id']),
            )
            if updated.rowcount != 1:
                raise ValueError('The test material could not be reset.')
        after = _snapshot(db)
    if (after != (before | {'progress': reset}) or sha256(original) != original_sha or
            _has_unarchived_changes(original)):
        raise ValueError('The fixture copy changed its reading material or original source.')
    return {'title': after['title'], 'materialDigest': after['digest'], 'targets': after['words'],
            'playbackWord': after['playbackWord'], 'progress': reset,
            'fixtureSha256': sha256(destination), 'sourceSha256': original_sha,
            'sourceEvidenceSha256': sha256(evidence)}


def build_kit(apk, build_record, source, catalog, tools, output):
    recorded = _read_object(build_record)
    actual = inspect_apk(apk, tools)
    if (recorded.get('sha256') != actual['apkSha256'] or recorded.get('applicationId') != APP or
            recorded.get('target') != 'lib/main.dart' or recorded.get('abi') != ABI or
            recorded.get('variant') != 'debug' or actual['catalogSha256'] != sha256(catalog) or
            not re.fullmatch(r'[0-9a-f]{40}', recorded.get('git', ''))):
        raise ValueError('The APK does not match the recorded ARM64 debug build.')
    output.mkdir()
    target = output / APK
    shutil.copyfile(apk, target)
    if sha256(target) != actual['apkSha256']:
        raise ValueError('The archived APK differs from the verified build.')
    fixture = prepare_fixture(source, output / DATABASE)
    summary = {'format': FORMAT, 'applicationId': APP, 'requiredAbi': ABI, 'build': recorded,
               'apk': actual, 'fixture': fixture}
    with (output / 'kit.json').open('x', encoding='utf-8') as file:
        json.dump(summary, file, ensure_ascii=False, indent=2)
        file.write('\n')
    return summary


def read_kit(path):
    receipt = _read_object(path / 'kit.json')
    if (receipt.get('format'), receipt.get('applicationId'), receipt.get('requiredAbi')) != (FORMAT, APP, ABI):
        raise ValueError('The kit does not target the isolated ARM64 reading application.')
    if (receipt['apk']['apkSha256'] != sha256(path / APK) or
            receipt['fixture']['fixtureSha256'] != sha256(path / DATABASE)):
        raise ValueError('The kit files differ from their recorded SHA-256 digests.')
    return receipt
