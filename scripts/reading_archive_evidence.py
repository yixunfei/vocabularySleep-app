"""Inspect portable reading archives against closed application databases."""

import json
import shutil
import sqlite3
import tempfile
from contextlib import closing
from pathlib import Path


DATABASE = 'support/vocabulary.db'


def verify_closed(out, phase, report):
    archive = out / f'closed-{phase}'
    with tempfile.TemporaryDirectory(prefix='closed-db-', dir=out) as work:
        copies = Path(work)
        for source in (archive / 'support').iterdir():
            shutil.copyfile(source, copies / source.name)
        db_path = (copies / 'vocabulary.db').as_uri()
        with closing(sqlite3.connect(db_path + '?mode=ro', uri=True)) as db:
            assert db.execute('PRAGMA quick_check').fetchall() == [('ok',)]
            assert db.execute("PRAGMA foreign_key_check('study_reading_target_v1')").fetchall() == []
            rows = db.execute(
                'SELECT id,title,payload,progress FROM study_reading_material_v1 ORDER BY id'
            ).fetchall()
            assert [
                {'title': title, 'material': json.loads(payload), 'progress': json.loads(progress)}
                for _, title, payload, progress in rows
            ] == report['materials']
            targets = []
            for material_id, _, payload, _ in rows:
                entry = json.loads(payload)
                assert entry['id'] == material_id
                targets.extend((material_id, i, target['word'].lower())
                               for i, target in enumerate(entry['targets']))
            assert db.execute(
                'SELECT material_id,target_index,word FROM study_reading_target_v1'
                ' ORDER BY material_id,target_index'
            ).fetchall() == targets
            assert json.loads(db.execute(
                'SELECT payload FROM study_reading_draft_v1'
            ).fetchone()[0]) == report['draft']
            tables = {name for (name,) in db.execute(
                "SELECT name FROM sqlite_schema WHERE type='table'")}
            for table in {'practice_answer_receipts', 'word_memory_events'} & tables:
                assert db.execute(f'SELECT count(*) FROM {table}').fetchone()[0] == 0
    return len(rows), len(targets)


def verify_round_trip(exported, export, imported):
    assert export['phase'] == 'export' and imported['phase'] == 'import'
    assert export['pid'] != imported['pid']
    assert export['before'] == export['after'] and imported['before'] != imported['after']
    assert export['draft']['targets'][0]['word'] == 'station'
    assert imported['draft']['targets'][0]['word'] == 'platform'
    payload = json.loads(exported.read_bytes())
    assert payload == {'format': 'study.reading.archive', 'version': 1, 'materials': export['materials']}
    original, = payload['materials']
    assert original['title'] == 'My departure notice'
    assert original['progress'] == {
        'status': 1, 'paragraph': 1, 'openedAt': 1500,
        'unfamiliar': [0], 'translations': [1], 'answers': [0],
    }
    assert len(imported['materials']) == 2
    rows = {entry['title']: entry for entry in imported['materials']}
    local = rows['Local platform note']
    assert local['material']['id'] == original['material']['id']
    assert local['material']['targets'][0]['word'] == 'station'
    assert local['progress'] == {
        'status': 0, 'paragraph': 0, 'openedAt': 0,
        'unfamiliar': [], 'translations': [], 'answers': [],
    }
    duplicate = rows[original['title']]
    assert duplicate['material']['id'] != original['material']['id']
    assert duplicate['material'] | {'id': original['material']['id']} == original['material']
    assert duplicate['progress'] == original['progress']
