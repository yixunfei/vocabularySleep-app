"""Read the historical Android rehearsal archives without opening a live app database."""

import argparse
import hashlib
import json
import sqlite3
import tarfile
import tempfile
from contextlib import closing, contextmanager
from pathlib import Path, PurePosixPath

from inventory import digest


ROOT = Path(__file__).resolve().parents[2]
APP = 'group.zn.xianyushengxi'
PHASES = ('legacy', 'forward', 'prepare', 'resume', 'verify')
GENERATIONS = (1, 2, 3, 3, 3)
SESSIONS = ('rollback-process-fresh', 'rollback-process-historical')


def read_json(path):
    return json.loads(path.read_bytes())


class ClosedArchive:
    def __init__(self, tar, run_id, scratch):
        self.tar = tar
        self.run_id = run_id
        self.scratch = scratch
        self.files = {}
        for member in tar:
            path = PurePosixPath(member.name)
            assert path.parts[0] == run_id and '..' not in path.parts
            if member.isdir():
                continue
            assert member.isfile() and str(path) not in self.files, member.name
            self.files[str(path)] = member

    def path(self, path):
        remote = PurePosixPath(path)
        if remote.is_absolute():
            bases = (f'/data/user/0/{APP}/files', f'/data/data/{APP}/files')
            match = next(base for base in bases if remote.is_relative_to(base))
            remote = remote.relative_to(match).relative_to(PurePosixPath('lexicon-runtime') / self.run_id)
        assert '..' not in remote.parts
        return f'{self.run_id}/{remote}'

    def read(self, path):
        return self.tar.extractfile(self.files[self.path(path)]).read()

    @contextmanager
    def database(self, path):
        for suffix in ('-wal', '-journal'):
            sidecar = self.files.get(self.path(path) + suffix)
            assert sidecar is None or sidecar.size == 0, path
        with tempfile.TemporaryDirectory(dir=self.scratch) as work:
            target = Path(work) / 'closed.sqlite'
            target.write_bytes(self.read(path))
            with closing(sqlite3.connect(target.as_uri() + '?mode=ro&immutable=1', uri=True)) as db:
                assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)], path
                assert db.execute('PRAGMA foreign_key_check').fetchall() == [], path
                yield db


def verify_historical_database(db, version, final=False):
    assert db.execute('PRAGMA user_version').fetchone() == (version,)
    assert db.execute('PRAGMA application_id').fetchone() == (1234,)
    assert db.execute('SELECT rowid,word_id,hex(raw),hex(description),typeof(description) '
                      'FROM historical_extra').fetchall() == [(91, 29, '00FF80', 'FEFE', 'text')]
    assert db.execute("SELECT id,word FROM words WHERE wordbook_id=41 ORDER BY id").fetchall() == [
        (11, 'personal-0'), (29, 'current-after-capture' if final else 'personal-1')]
    assert db.execute("SELECT id,word_id,type,note FROM user_marks WHERE id=2").fetchall() == [
        (2, 11, 'important', 'historical note')]
    assert db.execute("SELECT value FROM settings WHERE key='historical-setting'").fetchone() == ('historic value',)
    assert db.execute('SELECT title,content FROM notes WHERE id=17').fetchone() == (
        'historical note', 'preserve extension data')
    assert db.execute('SELECT content,priority,note FROM todos WHERE id=23').fetchone() == (
        'historical task', 7, 'preserve scheduling')
    assert db.execute('SELECT start_time,duration_minutes FROM timer_records WHERE id=29').fetchone() == (
        '2026-04-12T23:45:00', 27)


def verify_rollback_db(db, proof, fixture):
    verify_historical_database(db, 10, final=True)
    expected_cursor = 1 if proof['phase'] == 'prepare' else 2
    status = 'paused' if expected_cursor == 1 else 'completed'
    rows = db.execute('SELECT session_id,cursor,status FROM practice_sessions '
                      'JOIN practice_session_recovery USING(session_id) ORDER BY session_id').fetchall()
    assert rows == [(session, expected_cursor, status) for session in SESSIONS]
    hashes = {}
    for session, index, payload in db.execute('SELECT session_id,question_index,payload FROM practice_answer_receipts'):
        reference = json.loads(payload)['contentReference']['schema']
        assert reference == ('lexicon.ref.v2' if session == SESSIONS[-1] else 'lexicon.legacy.ref.v1')
        hashes[f'{session}/{index}'] = hashlib.sha256(payload.encode('utf-8')).hexdigest()
    assert len(hashes) == 2 * expected_cursor and hashes == proof['receiptSha256']
    assert hashes[f'{SESSIONS[-1]}/0'] == fixture['historicalReceiptSha256']
    assert db.execute('SELECT count(*) FROM word_memory_events').fetchone() == (2 * expected_cursor,)
    progress = db.execute('SELECT word_id,times_played,times_correct FROM progress ORDER BY word_id').fetchall()
    assert progress == ([(11, 6, 5), (29, 2, 1)] if expected_cursor == 2 else [(11, 6, 5)])
    assert db.execute('SELECT 1 FROM practice_writer_lease').fetchall() == []
    assert db.execute('SELECT 1 FROM practice_task_outbox').fetchall() == []
    task_ids = db.execute('SELECT m.word_id FROM lexicon_rollback_collection_members m '
                          "JOIN wordbooks b ON b.id=m.collection_wordbook_id WHERE b.path='builtin:task'").fetchall()
    assert task_ids == ([(29,)] if expected_cursor == 2 else [])
    if ambient := fixture['historical'].get('ambient'):
        sound = db.execute("SELECT id,relative_path,file_path FROM downloaded_ambient_sounds "
                           "WHERE sound_id='offline-ambient'").fetchall()
        assert sound == [(63, 'tone.wav', ambient['path'])]
    return hashes


def verify_forward(archive, proof, fixture):
    history = proof['walHistory']
    assert 0 < history['answerCommit'] < history['finalCommit']
    assert [s['epoch'] for s in history['replayedStates']] == [1, 2]
    assert [s['commit'] for s in history['replayedStates']] == [history['answerCommit'], history['finalCommit']]
    assert 256 * 1024 <= history['archivePayloadBytes'] <= 4 * 1024 * 1024
    committed_wal = verify_wal_archives(archive, history)
    word_versions = []
    for replay in history['replayedStates']:
        path = str(PurePosixPath(replay['restored']) / 'application.sqlite')
        with archive.database(path) as db:
            payload = db.execute('SELECT payload FROM practice_answer_receipts '
                                 'WHERE session_id=? AND question_index=0', (SESSIONS[-1],)).fetchone()[0]
            assert hashlib.sha256(payload.encode('utf-8')).hexdigest() == fixture['historicalReceiptSha256']
            word_versions.append(db.execute('SELECT word FROM words WHERE id=29').fetchone()[0])
    assert word_versions == ['personal-1', 'current-after-capture']
    return {'answer_commit': history['answerCommit'], 'final_commit': history['finalCommit'],
            'archive_payload_bytes': history['archivePayloadBytes'], 'committed_wal_bytes': committed_wal,
            'words': word_versions}


def verify_wal_archives(archive, history):
    timeline = PurePosixPath(history['timeline'])
    with archive.database(str(timeline / 'timeline.sqlite')) as db:
        epochs = db.execute('SELECT id,start_commit,end_commit,seed,seed_sha256,archive,archive_sha256, '
                            'baseline_fingerprint,terminal_fingerprint FROM wal_timeline_epochs ORDER BY id').fetchall()
        assert db.execute('SELECT archive_bytes_limit,rotate_at_wal_bytes FROM wal_timeline_budget').fetchall() == [
            (4 * 1024 * 1024, 256 * 1024)]
    assert [row[:3] for row in epochs] == [(1, 0, history['answerCommit']),
                                            (2, history['answerCommit'], history['finalCommit'])]
    assert epochs[0][8] == epochs[1][7]
    payload_bytes = committed_wal = 0
    for _, start, end, seed, seed_hash, sealed, sealed_hash, base_fp, terminal_fp in epochs:
        assert PurePosixPath(seed).parent == PurePosixPath(sealed).parent
        baseline = archive.read(str(timeline / PurePosixPath(sealed).parent / 'baseline.sqlite'))
        baseline_hash = hashlib.sha256(baseline).hexdigest()
        payload_bytes += len(baseline)
        for name, expected_sha, count, fingerprint in (
                (seed, seed_hash, 1, base_fp), (sealed, sealed_hash, end - start + 1, terminal_fp)):
            directory = timeline / name
            manifest = archive.read(str(directory / 'history.json'))
            descriptor = json.loads(manifest)
            wal = archive.read(str(directory / 'committed.wal'))
            assert hashlib.sha256(manifest).hexdigest() == expected_sha
            assert hashlib.sha256(wal).hexdigest() == descriptor['wal']['sha256']
            assert len(wal) == descriptor['wal']['bytes']
            assert descriptor['baseline'] == {'bytes': len(baseline), 'sha256': baseline_hash}
            assert descriptor['baseline_fingerprint'] == base_fp and descriptor['terminal_fingerprint'] == fingerprint
            assert wal[:4] in (b'\x37\x7f\x06\x82', b'\x37\x7f\x06\x83')
            page_size = int.from_bytes(wal[8:12], 'big')
            assert 512 <= page_size <= 65536 and page_size & (page_size - 1) == 0
            stride = page_size + 24
            assert (len(wal) - 32) % stride == 0
            commits = sum(wal[frame + 4:frame + 8] != bytes(4) for frame in range(32, len(wal), stride))
            assert commits == count == descriptor['commits']
            payload_bytes += len(manifest) + len(wal)
            if name == sealed:
                committed_wal += len(wal)
    assert payload_bytes == history['archivePayloadBytes']
    return committed_wal


def verify_delta(archive, before, after, fixture):
    delta = after['delta']
    for proof in (before, after):
        checkpoint = proof['checkpoint']
        assert hashlib.sha256(archive.read(checkpoint['path'])).hexdigest() == checkpoint['sha256']
    for direction, expected in (('forward', after), ('reverse', before)):
        path = PurePosixPath(delta[direction]['directory']) / 'application.sqlite'
        with archive.database(str(path)) as db:
            verify_rollback_db(db, expected, fixture)
    return delta['changedTables']


def verify_interruption(run, report, fixture, host):
    cut = report['interruption']
    marker = cut['proof']
    assert cut['exitCode'] != 0 and cut['termination'] == {
        'pid': marker['pid'], 'signal': 9, 'workerAbsent': True}
    assert marker['phase'] == 'forward-interrupt' and marker['platform'] == 'android'
    assert marker['runtimeGeneration'] == 2 and marker['pid'] > 0
    assert marker['pid'] not in {stage['proof']['pid'] for stage in report['stages']}
    forward = next(stage['proof'] for stage in report['stages'] if stage['phase'] == 'forward')
    assert forward['recoveredAfterPid'] == marker['pid']
    assert all(marker[key] == forward[key] for key in ('historicalSnapshot', 'historicalReceiptSha256',
                                                       'manifestSha256', 'legacySha256', 'requestId'))
    log = run / 'forward-interrupt.log'
    assert 'All tests passed!' not in log.read_text(encoding='utf-8-sig')
    archive_path = run / 'forward-interrupt.tar'
    assert digest(archive_path) == cut['archive']['sha256']
    with tarfile.open(archive_path, 'r:') as tar:
        archive = ClosedArchive(tar, run.name, host)
        assert json.loads(archive.read('rollback-forward-interrupt.json')) == marker
        assert archive.path(marker['selectedDatabasePath']) == archive.path(fixture['canonical'])
        database = marker['selectedDatabasePath']
        wal = archive.read(database + '-wal')
        visible = marker['walBytes']
        assert 256 * 1024 <= visible <= len(wal)
        assert hashlib.sha256(wal[:visible]).hexdigest() == marker['walSha256']
        timeline = PurePosixPath(forward['walHistory']['timeline'])
        ledger_path = str(timeline / 'timeline.sqlite')
        with archive.database(ledger_path) as db:
            assert db.execute('SELECT id,start_commit,end_commit FROM wal_timeline_epochs').fetchall() == [
                (1, 0, None)]
        with tempfile.TemporaryDirectory(dir=host) as scratch:
            target = Path(scratch) / 'from-killed-process.sqlite'
            target.write_bytes(archive.read(database))
            target.with_name(target.name + '-wal').write_bytes(wal)
            with closing(sqlite3.connect(target.as_uri() + '?mode=rw', uri=True)) as db:
                assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
                assert db.execute('PRAGMA foreign_key_check').fetchall() == []
                session = SESSIONS[-1]
                rows = db.execute('SELECT cursor,status,snapshot_id FROM practice_sessions '
                                  'JOIN practice_session_recovery USING(session_id) '
                                  'JOIN v2_practice_session_content USING(session_id) '
                                  'WHERE session_id=?', (session,)).fetchall()
                assert rows == [(1, 'paused', marker['historicalSnapshot'])]
                index, payload = db.execute('SELECT question_index,payload FROM practice_answer_receipts '
                                            'WHERE session_id=?', (session,)).fetchone()
                assert index == 0 and hashlib.sha256(payload.encode('utf-8')).hexdigest() == marker['historicalReceiptSha256']
                assert db.execute('SELECT count(*) FROM word_memory_events').fetchone() == (1,)
    with tarfile.open(run / 'forward.tar', 'r:') as tar:
        recovered = ClosedArchive(tar, run.name, host)
        with recovered.database(ledger_path) as db:
            sealed, end = db.execute('SELECT archive,end_commit FROM wal_timeline_epochs WHERE id=1').fetchone()
        committed = recovered.read(str(timeline / sealed / 'committed.wal'))
    assert committed == wal[:len(committed)]
    assert end == forward['walHistory']['answerCommit']
    return {'killed_pid': marker['pid'], 'recovered_pid': forward['pid'], 'signal': 9,
            'phase_runner_exit': cut['exitCode'], 'wal_bytes': len(wal), 'sealed_prefix_bytes': len(committed),
            'recovered_global_commit': end, 'receipt_sha256': marker['historicalReceiptSha256'],
            'snapshot_id': marker['historicalSnapshot'], 'archive_sha256': digest(archive_path),
            'log_sha256': digest(log)}


def verify_sample(run, source, host):
    version = source['schemaVersion']
    fixture = read_json(run / 'rollback-fixture.json')
    report = read_json(run / 'evidence.json')
    device = report['device']
    assert device['offline'] is True and device['physicalAndroidDevice'] is False
    assert device['serial'].startswith('emulator-')
    assert [stage['phase'] for stage in report['stages']] == list(PHASES)
    assert len({stage['proof']['pid'] for stage in report['stages']}) == len(PHASES)
    assert fixture['historical']['sourceVersion'] == version and fixture['wordIds'] == [11, 29]
    schema = f'schema-{version}.sql'
    assert digest(ROOT / 'test/fixtures/lexicon_historical' / schema) == source['fixtureSql']['sha256']
    results, receipts = [], {}
    for stage, generation in zip(report['stages'], GENERATIONS, strict=True):
        phase, proof = stage['phase'], stage['proof']
        assert stage['exitCode'] == 0 and proof['platform'] == 'android'
        assert proof['phase'] == phase and proof['runtimeGeneration'] == generation and proof['pid'] > 0
        log = run / f'{phase}.log'
        assert 'All tests passed!' in log.read_text(encoding='utf-8-sig')
        archive_path = run / f'{phase}.tar'
        assert digest(archive_path) == stage['archive']['sha256']
        with tarfile.open(archive_path, 'r:') as tar:
            archive = ClosedArchive(tar, run.name, host)
            assert json.loads(archive.read(f'rollback-{phase}.json')) == proof
            assert hashlib.sha256(archive.read(schema)).hexdigest() == source['fixtureSql']['sha256']
            tagged = fixture['historical']['tagged']
            assert hashlib.sha256(archive.read(tagged)).hexdigest() == fixture['historical']['taggedEvidence']['sha256']
            assert hashlib.sha256(archive.read(fixture['legacy'])).hexdigest() == fixture['legacySha256']
            if phase == 'legacy':
                with archive.database(tagged) as db:
                    verify_historical_database(db, version)
                    assert db.execute('SELECT times_played,times_correct FROM progress WHERE word_id=11').fetchone() == (4, 3)
            if version == 9:
                ambient = fixture['historical']['ambient']
                assert hashlib.sha256(archive.read(ambient['path'])).hexdigest() == ambient['sha256']
            with archive.database('lexicon-runtime.sqlite') as db:
                selected = db.execute('SELECT generation,database_path FROM runtime_selections ORDER BY generation').fetchall()
                assert [row[0] for row in selected] == list(range(1, generation + 1))
                assert archive.path(selected[-1][1]) == archive.path(proof['selectedDatabasePath'])
            if phase == 'forward':
                assert hashlib.sha256(archive.read(fixture['canonical'])).hexdigest() == fixture['canonicalSha256']
                wal = verify_forward(archive, proof, fixture)
            if generation == 3:
                with archive.database(proof['selectedDatabasePath']) as db:
                    current = verify_rollback_db(db, proof, fixture)
                assert all(current[key] == value for key, value in receipts.items())
                receipts = current
            if phase == 'prepare':
                prepared = proof
            if phase == 'resume':
                changed_tables = verify_delta(archive, prepared, proof, fixture)
        results.append({'phase': phase, 'pid': proof['pid'], 'generation': generation,
                        'archive_sha256': stage['archive']['sha256'], 'log_sha256': digest(log)})
    result = {'schema_version': version, 'source_release': source['release'], 'schema_sha256': source['fixtureSql']['sha256'],
              'run_id': run.name,
              'device': device, 'stages': results, 'wal': wal, 'word_ids': [11, 29], 'task_word_id': 29,
              'source_sha256': fixture['legacySha256'], 'tagged_sha256': fixture['historical']['taggedEvidence']['sha256'],
              'answer_receipts': receipts, 'delta_changed_tables': changed_tables,
              'historical_media_sha256': fixture['historical'].get('ambient', {}).get('sha256')}
    if 'interruption' in report:
        result['interruption'] = verify_interruption(run, report, fixture, host)
    return result


def main():
    if not __debug__:
        raise RuntimeError('run verification with Python assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('schema7', 'schema9', 'host', 'out'):
        parser.add_argument(f'--{name}', required=True, type=Path)
    parser.add_argument('--require-interruption', action='store_true')
    args = parser.parse_args()
    windows = ROOT / 'docs/wordbooks/migration_v2/windows_rollback_20261120/historical-matrix-evidence.json'
    source = read_json(windows)['samples']
    assert [row['schemaVersion'] for row in source] == [7, 9]
    restored = read_json(args.host / 'original.json')
    assert (args.host / 'artifacts-restored.status').read_text().strip() == 'passed'
    assert len(restored) == 3
    for item in restored:
        assert digest(Path(item['original'])) == digest(Path(item['backup'])) == item['sha256'].lower()
    samples = [verify_sample(run.resolve(), fact, args.host.resolve())
               for run, fact in zip((args.schema7, args.schema9), source, strict=True)]
    assert all(('interruption' in sample) == args.require_interruption for sample in samples)
    version = 'interrupted.v1' if args.require_interruption else 'v1'
    proof = {'format': f'lexicon.android-historical-rollback.{version}', 'source_definition_evidence_sha256': digest(windows),
             'restored_host_debug_artifacts': len(restored), 'samples': samples,
             'real_user_migration_allowed': False, 'release_allowed': False}
    with args.out.open('x', encoding='utf-8', newline='\n') as report:
        report.write(json.dumps(proof, indent=2) + '\n')
    checks = ', including two SIGKILL and WAL recovery checkpoints' if args.require_interruption else ''
    print('Verified two historical schemas, ten archived Android phases and six rollback checkpoints' + checks)


if __name__ == '__main__':
    main()
