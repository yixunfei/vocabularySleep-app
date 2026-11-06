"""Verify final native collection state and report actual mutation intervals."""
import json
from pathlib import Path
import sqlite3
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/'performance_584'))
from summarize_page import summarize

root = Path(sys.argv[1])
source = Path(sys.argv[2])
result = summarize(root, source)
data = json.loads((root/'collection-page-profile.json').read_text(encoding='utf-8'))
assert data['mutationStagesCompleted'] == 4 and data['sourceScopeRetained'] is True
stages = [s for s in data['stageIntervals'] if s['name'].startswith('toggle_')]
assert [s['name'] for s in stages] == [
    'toggle_favorite_0', 'toggle_favorite_1', 'toggle_task_0', 'toggle_task_1']
mutations = []
for stage in stages:
    frames = [f for f in data['frames'] if stage['startMicros'] <=
              f['timestampsMicros']['buildStart'] < stage['endMicros']]
    assert frames
    starts = sorted(f['timestampsMicros']['buildStart'] for f in frames)
    mutations.append(dict(name=stage['name'],
        durationMicros=stage['endMicros']-stage['startMicros'], frames=len(frames),
        maxBuildMicros=max(f['buildMicros'] for f in frames),
        maxRasterMicros=max(f['rasterMicros'] for f in frames),
        slowBuilds=sum(f['buildMicros'] > 16667 for f in frames),
        slowRasters=sum(f['rasterMicros'] > 16667 for f in frames),
        maxBuildStartGapMicros=max((b-a for a, b in zip(starts, starts[1:])), default=0)))
db = sqlite3.connect((root/'support/vocabulary.db').as_uri()+'?mode=ro', uri=True)
try:
    count = db.execute("SELECT COUNT(*) FROM words WHERE wordbook_id IN "
        "(SELECT id FROM wordbooks WHERE path='builtin:task')").fetchone()[0]
    assert count == 0
    favorite_setting = json.loads(db.execute(
        "SELECT value FROM settings WHERE key='favorites'").fetchone()[0])
    task_setting = json.loads(db.execute(
        "SELECT value FROM settings WHERE key='taskWords'").fetchone()[0])
    assert len(favorite_setting) == 3 and not task_setting
finally:
    db.close()
result.update(mutations=mutations, sourceScopeRetained=True, finalTaskWords=0,
              finalFavoriteSettingCount=3)
result['limits'] += ' Mutation intervals include 400ms settle; no prior native '
result['limits'] += 'mutation baseline. Zero-page-read assertions are AppState unit evidence.'
result['limits'] += ' Home-page flow and direct AppState getters do not cover the '
result['limits'] += 'free-practice subpage cold bucket build.'
(root/'collection-mutation-summary.json').write_text(json.dumps(result, indent=2)+'\n',
    encoding='utf-8', newline='\n')
print(json.dumps(result, indent=2))
