"""Independent SQL fixture and raw-frame validation for the dense route run."""
import hashlib
import json
from pathlib import Path
import sqlite3
import sys

root, source = Path(sys.argv[1]), Path(sys.argv[2])
data = json.loads((root/'dense-collection-profile.json').read_text(encoding='utf-8'))
assert data['failure'] is None
assert data['favoriteKeys'] == 50000
assert data['reviewFullMapSha256'] == '5e2103c88123702583fcb6eb78012ac493506d0fa341b716b90b8810df7dbffa'
db = sqlite3.connect((root/'support/vocabulary.db').as_uri()+'?mode=ro', uri=True)
try:
    book = data['wordbookId']
    favorite = db.execute("SELECT id FROM wordbooks WHERE path='builtin:favorites'").fetchone()[0]
    ids = [r[0] for r in db.execute('SELECT id FROM words WHERE wordbook_id=? ORDER BY sort_index,id', (book,))]
    assert len(ids) == 50000 and ids == data['reviewIds']
    columns = [r[1] for r in db.execute('PRAGMA table_info(words)') if r[1] not in ('id','wordbook_id')]
    names = ','.join('"'+c+'"' for c in columns)
    original = db.execute(f'SELECT {names} FROM words WHERE wordbook_id=? ORDER BY sort_index,id',(book,)).fetchall()
    copied = db.execute(f'SELECT {names} FROM words WHERE wordbook_id=? ORDER BY sort_index,id',(favorite,)).fetchall()
    assert len(copied)==50000 and original==copied
    field_query = ('SELECT w.sort_index,f.field_key,f.field_label,f.field_value_json,f.style_json,f.sort_order '
                   'FROM words w JOIN word_fields f ON f.word_id=w.id WHERE w.wordbook_id=? '
                   'ORDER BY w.sort_index,w.id,f.sort_order,f.id')
    fields = db.execute(field_query,(book,)).fetchall()
    assert fields == db.execute(field_query,(favorite,)).fetchall()
    assert db.execute('PRAGMA integrity_check').fetchall()==[('ok',)]
finally:
    db.close()
sha=hashlib.sha256(source.read_bytes()).hexdigest()
assert sha=='33232279d8ba053f8e4668da909702cedccf6038441e96f8db737474b77cdc5d'
seen=set()
for frame in data['frames']:
    t=frame['timestampsMicros']
    assert t['buildFinish']-t['buildStart']==frame['buildMicros']
    assert t['rasterFinish']-t['rasterStart']==frame['rasterMicros']
    assert frame['deliveredAtMicros'] >= t['rasterFinish']
    assert frame['frameNumber'] not in seen
    seen.add(frame['frameNumber'])
expected=['open_progress','open_freePractice','open_favorite_review']+[f'review_order_{i}' for i in [1,2,3,0]]
assert [s['name'] for s in data['stageIntervals']]==expected
stages=[]
for stage in data['stageIntervals']:
    frames=[f for f in data['frames'] if stage['startMicros']<=f['timestampsMicros']['buildStart']<stage['endMicros']]
    assert frames
    stages.append(dict(name=stage['name'],durationMicros=stage['endMicros']-stage['startMicros'],frames=len(frames),
        maxBuildMicros=max(f['buildMicros'] for f in frames),maxRasterMicros=max(f['rasterMicros'] for f in frames),
        slowBuilds=sum(f['buildMicros']>16667 for f in frames),slowRasters=sum(f['rasterMicros']>16667 for f in frames)))
result=dict(sourceWords=50000,favoriteCopies=50000,fieldsPerBook=len(fields),integrity='ok',sourceSha256=sha,
    fullContentSha256=data['reviewFullMapSha256'],readyMicros={k:data[k] for k in ['progressReadyMicros','freePracticeReadyMicros','reviewReadyMicros']},
    stages=stages,limits=data['limits'])
(root/'dense-collection-summary.json').write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8',newline='\n')
print(json.dumps(result,indent=2))
