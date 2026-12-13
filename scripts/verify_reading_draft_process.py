"""Verify three reading draft process reports against their closed SQLite databases."""

import argparse
import json
import shutil
import sqlite3
import tempfile
import uuid
from contextlib import closing
from pathlib import Path


PHASES = ('save', 'reopen', 'verify')
DATABASE = 'support/vocabulary.db'
WORDS = [('platform', '站台'), ('delay', '延误'), ('announce', '宣布')]
TITLE = 'Mia changes platforms'
SOURCE = 'Station story words'


def read_phase(archive, phase):
    root = archive / phase
    report = json.loads((root / f'{phase}.json').read_bytes())
    assert report['phase'] == phase and report['pid'] > 0
    assert report['viewport'] == {'widthDp': 375, 'heightDp': 667}
    assert abs(report['scaledText16'] - 22.4) < .1
    assert report['offlineApplicationHttp'] == (report['platform'] == 'windows')
    source = root / DATABASE
    with tempfile.TemporaryDirectory(prefix='reading-draft-db-', dir=archive) as scratch:
        copy = Path(scratch) / source.name
        for suffix in ('', '-wal', '-shm', '-journal'):
            sidecar = source.with_name(source.name + suffix)
            if not suffix or sidecar.is_file():
                shutil.copyfile(sidecar, copy.with_name(copy.name + suffix))
        with closing(sqlite3.connect(copy.as_uri() + '?mode=ro', uri=True)) as db:
            assert db.execute('PRAGMA quick_check').fetchall() == [('ok',)]
            drafts = db.execute('''
                SELECT id,revision,payload FROM study_reading_draft_v1 ORDER BY edit_order DESC,id
            ''').fetchall()
            assert report['drafts'] == [dict(id=i, revision=r, payload=p) for i, r, p in drafts]
            assert all(uuid.UUID(i).version == 4 for i, _, _ in drafts)
            materials = db.execute('''
                SELECT id,title,payload,progress FROM study_reading_material_v1 ORDER BY created_at DESC,id
            ''').fetchall()
            assert report['materials'] == [dict(id=i, progress=p) for i, _, _, p in materials]
            index = db.execute('''
                SELECT material_id,target_index,word FROM study_reading_target_v1 ORDER BY material_id,target_index
            ''').fetchall()
            assert index == sorted((i, n, word) for i, _, _, _ in materials for n, (word, _) in enumerate(WORDS))
            for i, title, payload, _ in materials:
                material = json.loads(payload)
                assert i == material['id'] and title == material['title'] == TITLE
                assert [(item['word'], item['meaning']) for item in material['targets']] == WORDS
                assert {item['sourceName'] for item in material['targets']} == {SOURCE}
                assert material['genre'] == 'story' and material['language'] == 'en'
                assert material['translationLanguage'] == 'zh' and material['source'] == 'template'
            tables = {name for (name,) in db.execute("SELECT name FROM sqlite_schema WHERE type='table'")}
            ledger = {'practice_sessions', 'practice_session_recovery', 'practice_answer_receipts', 'word_memory_events'}
            for table in sorted(ledger & tables):
                assert db.execute(f'SELECT count(*) FROM {table}').fetchone() == (0,)
    return report, {i: (json.loads(payload), json.loads(progress)) for i, _, payload, progress in materials}


def verify(archive):
    if not __debug__:
        raise RuntimeError('verification requires enabled assertions')
    (saved, before), (reopened, after), (verified, final) = (
        read_phase(archive, phase) for phase in PHASES
    )
    reports = [saved, reopened, verified]
    pids = [item['pid'] for item in reports]
    assert len(set(pids)) == 3
    (platform,) = {item['platform'] for item in reports}
    assert platform in {'android', 'windows'}
    alternate, staged = saved['drafts']
    promoted, alternate_after = reopened['drafts']
    assert promoted['id'] == staged['id'] and promoted['revision'] == staged['revision'] + 1
    assert alternate['id'] != staged['id'] and alternate == alternate_after
    assert verified['drafts'] == reopened['drafts']
    blank = json.loads(alternate['payload'])
    assert alternate['revision'] == 1 and [target['word'] for target in blank['targets']] == ['announce']
    assert 'preview' not in blank and 'candidate' not in blank

    earlier = json.loads(staged['payload'])
    original = json.loads(earlier['preview'])
    candidate = json.loads(earlier['candidate']['material'])
    assert original['id'] != candidate['id']
    assert earlier['previewRequestKey'] != earlier['candidate']['requestKey']
    assert earlier['topicPreset'] == 'travel' and earlier['length'] == 'standard'
    assert earlier['translationLanguage'] == 'zh'
    assert json.loads(promoted['payload']) == (
        {k: v for k, v in earlier.items() if k != 'candidate'} | {
            'preview': earlier['candidate']['material'],
            'previewRequestKey': earlier['candidate']['requestKey'],
        }
    )
    assert original['targets'] == candidate['targets']
    assert len(original['paragraphs']) == 1 and len(candidate['paragraphs']) == 2
    assert candidate['paragraphs'][0] == original['paragraphs'][0]
    assert set(before) == {original['id']}
    assert set(after) == set(final) == {original['id'], candidate['id']}
    assert before[original['id']] == after[original['id']] == final[original['id']]
    assert before[original['id']][0] == original
    assert before[original['id']][1]['status'] == 0 and before[original['id']][1]['openedAt'] == 0
    assert after[candidate['id']][0] == final[candidate['id']][0] == candidate
    promoted_progress = after[candidate['id']][1]
    resumed_progress = final[candidate['id']][1]
    assert resumed_progress == promoted_progress | {'openedAt': resumed_progress['openedAt']}
    assert resumed_progress['openedAt'] > promoted_progress['openedAt'] > 0
    assert resumed_progress['status'] == 1 and resumed_progress['paragraph'] == 0
    assert resumed_progress['unfamiliar'] == [1] and resumed_progress['translations'] == [0]
    return dict(platform=platform, sqliteQuickCheck='ok', pids=pids,
                primaryDraft=staged['id'], untouchedDraft=alternate['id'],
                beforeRevision=staged['revision'], afterRevision=promoted['revision'],
                originalMaterial=original['id'], promotedMaterial=candidate['id'],
                originalParagraphs=1, promotedParagraphs=2, source=SOURCE,
                translatedParagraphs=[0], unfamiliarTargets=[1], receipts=0, memoryEvents=0)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('archive', type=Path)
    args = parser.parse_args()
    print(json.dumps(verify(args.archive), indent=2, ensure_ascii=False))
