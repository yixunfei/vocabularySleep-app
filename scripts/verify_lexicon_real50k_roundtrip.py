"""Verify the closed databases from the isolated 50,000-word rehearsal."""

import argparse
import hashlib
import json
import sqlite3
from contextlib import closing
from pathlib import Path


PROTECTED_TABLES = (
  'notes', 'todos', 'timer_records', 'downloaded_ambient_sounds', 'practice_session_queue',
)


def database_hash(path):
  with path.open('rb') as stream:
    return hashlib.file_digest(stream, 'sha256').hexdigest()


def open_checkpoint(root, path):
  assert path.is_relative_to(root), path
  for suffix in ('-wal', '-shm', '-journal'):
    assert not path.with_name(path.name + suffix).exists(), (path, suffix)
  return closing(sqlite3.connect(path.as_uri() + '?mode=ro&immutable=1', uri=True))


def verify_selections(root, paths, requests, canonical_hash):
  ledger = root / 'lexicon-runtime.sqlite'
  with open_checkpoint(root, ledger) as db:
    rows = db.execute(
      'select generation,database_path,request_id from runtime_selections order by generation'
    ).fetchall()
    assert [row[0] for row in rows] == [1, 2, 3]
    assert [(root / row[1]).resolve() for row in rows] == paths
    assert [row[2] for row in rows] == requests
    assert db.execute(
      'select generation,source_sha256 from runtime_rehearsal_rollbacks'
    ).fetchall() == [(3, canonical_hash)]
    assert not db.execute('pragma foreign_key_check').fetchall()
  return database_hash(ledger)


def verify_session(db, session, cursor):
  assert db.execute('pragma integrity_check').fetchall() == [('ok',)]
  assert not db.execute('pragma foreign_key_check').fetchall()
  raw, state = db.execute(
    'select cast(definition_json as blob),status from practice_session_recovery where session_id=?',
    [session],
  ).fetchone()
  assert state == 'paused'
  assert db.execute(
    'select cursor,total from practice_sessions where session_id=?', [session],
  ).fetchall() == [(cursor, 50000)]
  receipts = [hashlib.sha256(payload).hexdigest() for payload, in db.execute(
    'select cast(payload as blob) from practice_answer_receipts where session_id=? order by question_index',
    [session],
  )]
  assert len(receipts) == cursor
  return hashlib.sha256(raw).hexdigest(), receipts


def verify_writes(db, tracked, collection):
  word = tracked['edited_word_id']
  assert db.execute('select word from words where id=?', [word]).fetchall() == [
    (tracked['current_lemma'],),
  ]
  assert db.execute(
    "select json_extract(entry_json,'$.word') from legacy_adoption_practice_words where session_id=? and word_id=?",
    [tracked['session_id'], word],
  ).fetchall() == [(tracked['archived_next_lemma'],)]
  task = tracked['task_word_id']
  assert db.execute(f'select word_id from {collection} where word_id=?', [task]).fetchall() == [(task,)]


def verify_preserved_tables(original, restored):
  for table in PROTECTED_TABLES:
    rows = [db.execute(f'select rowid,* from {table} order by rowid') for db in (original, restored)]
    for index, (before, after) in enumerate(zip(*rows, strict=True)):
      assert before == after and tuple(map(type, before)) == tuple(map(type, after)), (table, index)


def verify(root):
  out = root / 'rt'
  assert (root / '.practice-process-test').is_file(), root
  origin, forward, tracked, replay, selected = (
    json.loads((out / name).read_text(encoding='utf-8-sig')) for name in (
      'input-evidence.json', 'forward-selection.json', 'forward-write.json',
      'forward-replay.json', 'rollback-selection.json')
  )
  legacy, canonical, rollback = [Path(path).resolve() for path in (
    origin['legacy_path'], forward['selected_database'], selected['database'],
  )]
  archived = Path(origin['original_legacy_snapshot']).resolve()
  assert archived.is_relative_to(out)
  assert database_hash(archived) == origin['original_legacy_sha256']
  assert all(path.is_relative_to(root) for path in (legacy, canonical, rollback))
  assert database_hash(legacy) == forward['legacy_sha256']
  assert database_hash(canonical) == tracked['application_sha256']
  assert database_hash(rollback) == selected['database_sha256']
  assert replay['fingerprint'] == tracked['terminal_fingerprint']
  assert replay['commits'] == tracked['commits'] > 0
  ledger_hash = verify_selections(root, [legacy, canonical, rollback],
                                  [None, forward['request'], selected['request']], tracked['application_sha256'])

  session = tracked['session_id']
  with (open_checkpoint(root, legacy) as old, open_checkpoint(root, canonical) as new,
        open_checkpoint(root, rollback) as restored):
    snapshots = [verify_session(db, session, cursor) for db, cursor in zip((old, new, restored), (2, 3, 4))]
    definitions, receipts = zip(*snapshots, strict=True)
    assert len(set(definitions)) == 1
    old_receipts, new_receipts, restored_receipts = receipts
    assert old_receipts == new_receipts[:2]
    assert new_receipts == restored_receipts[:3] == selected['original_receipts_sha256'] == tracked['receipt_sha256']
    verify_writes(new, tracked, 'v2_collection_members')
    verify_writes(restored, tracked, 'lexicon_rollback_collection_members')
    assert restored.execute(
      'select count(*) from legacy_adoption_practice_words where session_id=?', [session],
    ).fetchone() == (50000,)
    fields = set(old.execute('select id,word_id,field_key from word_fields'))
    missing = fields - set(restored.execute('select id,word_id,field_key from word_fields'))
    assert not missing, f'{len(missing)} legacy field identities missing: {sorted(missing)[:6]}'
    verify_preserved_tables(old, restored)

  return {
    'format': 'wordbook.real50k-isolated-roundtrip-independent.v1',
    'phases': [1, 2, 3], 'cursors': [2, 3, 4], 'references': 50000,
    'preserved_legacy_field_ids': len(fields), 'preserved_application_tables': PROTECTED_TABLES,
    'definition_sha256': definitions[0], 'retained_original_legacy_sha256': origin['original_legacy_sha256'],
    'sealed_legacy_sha256': forward['legacy_sha256'], 'canonical_sha256': tracked['application_sha256'],
    'rollback_sha256': selected['database_sha256'], 'runtime_ledger_sha256': ledger_hash,
    'retained_receipt_sha256': dict(zip(('legacy', 'canonical', 'rollback'), receipts, strict=True)),
    'applied_task_word_id': tracked['task_word_id'], 'edited_word_id': tracked['edited_word_id'],
    'wal_commits': tracked['commits'],
  }


def main():
  if not __debug__:
    raise RuntimeError('Run the SQLite verifier with assertions enabled')
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument('root', type=Path)
  args = parser.parse_args()
  root = args.root.resolve()
  result = verify(root)
  print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == '__main__':
  main()
