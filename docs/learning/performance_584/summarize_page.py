"""Validate sparse collection state and group frames by build start."""
import hashlib
import json
from pathlib import Path
import sqlite3
import sys


def summarize(root, source):
    data = json.loads((root/'collection-page-profile.json').read_text(encoding='utf-8'))
    assert data['failure'] is None
    assert data['matchedIds'] == data['expectedIds']
    assert data['favoritesCount'] == 3
    stages = [s for s in data['stageIntervals'] if s['name'].startswith('reload_')]
    assert [s['name'] for s in stages] == [f'reload_{i}' for i in range(6)]
    seen = set()
    for f in data['frames']:
        t = f['timestampsMicros']
        assert t['buildFinish']-t['buildStart'] == f['buildMicros']
        assert t['rasterFinish']-t['rasterStart'] == f['rasterMicros']
        assert f['deliveredAtMicros'] >= t['rasterFinish']
        assert f['frameNumber'] not in seen
        seen.add(f['frameNumber'])
    groups = []
    for stage in stages:
        frames = [f for f in data['frames'] if stage['startMicros'] <=
                  f['timestampsMicros']['buildStart'] < stage['endMicros']]
        assert frames
        starts = sorted(f['timestampsMicros']['buildStart'] for f in frames)
        gaps = [b-a for a, b in zip(starts, starts[1:])]
        groups.append(dict(name=stage['name'], frames=len(frames),
            durationMicros=stage['endMicros']-stage['startMicros'],
            maxBuildMicros=max(f['buildMicros'] for f in frames),
            maxRasterMicros=max(f['rasterMicros'] for f in frames),
            maxBuildStartGapMicros=max(gaps, default=0),
            slowBuilds=sum(f['buildMicros'] > 16667 for f in frames),
            slowRasters=sum(f['rasterMicros'] > 16667 for f in frames)))
    db = sqlite3.connect((root/'support/vocabulary.db').as_uri()+'?mode=ro', uri=True)
    try:
        book = data['wordbookId']
        ids = [r[0] for r in db.execute(
            'SELECT id FROM words WHERE wordbook_id=? ORDER BY sort_index,id', (book,))]
        assert len(ids) == 50000
        expected = [ids[i] for i in [0, 25000, 49999]]
        assert expected == data['matchedIds']
        favorites = db.execute("SELECT id FROM wordbooks WHERE path='builtin:favorites'").fetchone()[0]
        original = list(db.execute('SELECT word,meaning,entry_uid FROM words WHERE id IN (?,?,?) ORDER BY word', expected))
        copied = list(db.execute('SELECT word,meaning,entry_uid FROM words WHERE wordbook_id=? ORDER BY word', (favorites,)))
        assert original == copied and len(copied) == 3
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
    finally:
        db.close()
    sha = hashlib.sha256(source.read_bytes()).hexdigest()
    assert sha == '33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d'
    return dict(stages=groups, matchedIds=expected, sourceWords=50000,
        favorites=3, integrity='ok', sourceSha256=sha,
        limits='Single native run, first stage warmup. Includes loading and settle; '
               'frames grouped by buildStart, not delivery. Build-start gaps include '
               'idle/scheduling and cannot prove dropped frames alone. No operation p95 or device proof.')


if __name__ == '__main__':
    root = Path(sys.argv[1])
    result = summarize(root, Path(sys.argv[2]))
    (root/'collection-page-summary.json').write_text(json.dumps(result, indent=2)+'\n',
        encoding='utf-8', newline='\n')
    print(json.dumps(result, indent=2))
