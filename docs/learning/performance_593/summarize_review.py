"""Reuse full SQL/content validation and require actual sort readiness timings."""
import json
from pathlib import Path
import subprocess
import sys
root, source = Path(sys.argv[1]), Path(sys.argv[2])
base = Path(__file__).resolve().parents[1]
subprocess.run([sys.executable, str(base/'performance_592/summarize_dense.py'),str(root),str(source)],check=True,capture_output=True,text=True)
data=json.loads((root/'dense-collection-profile.json').read_text(encoding='utf-8'))
result=json.loads((root/'dense-collection-summary.json').read_text(encoding='utf-8'))
ready={}
for index in [1,2,3,0]:
    value=data[f'order{index}ReadyMicros']
    stage=next(s for s in result['stages'] if s['name']==f'review_order_{index}')
    assert isinstance(value,int) and 0 < value < stage['durationMicros']
    ready[f'order{index}ReadyMicros']=value
result['sortReadyMicros']=ready
result['limits']+=' Sort readiness excludes the subsequent 400ms settle; explicit ready result required. Initial raster stalls remain separate from build timings.'
(root/'review-summary.json').write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8',newline='\n')
print(json.dumps(result,indent=2))
