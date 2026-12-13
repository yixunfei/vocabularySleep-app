"""Fixed real-source acceptance, isolated outputs only; no source modifications."""
import hashlib,json,os,pathlib,subprocess,sys,time,threading
import psutil
ROOT=pathlib.Path(__file__).resolve().parents[2]
PY=sys.executable

def run(args):
  start=time.perf_counter(); p=subprocess.Popen([PY,'-X','utf8',str(ROOT/'tools/wordbook_pipeline/cli.py'),*map(str,args)],stdout=subprocess.PIPE,stderr=subprocess.PIPE)
  peak=0
  while p.poll() is None:
    try: parent=psutil.Process(p.pid); peak=max(peak,sum(proc.memory_info().rss for proc in [parent,*parent.children(recursive=True)]))
    except psutil.Error: pass
    time.sleep(.01)
  out,err=p.communicate()
  return dict(exit=p.returncode,seconds=time.perf_counter()-start,rss_sampled_peak=peak,stdout=out.decode('utf-8'),stderr=err.decode('utf-8'))

def main():
  out=pathlib.Path(sys.argv[1]);out.mkdir(parents=True,exist_ok=False)
  sources=[('15k',ROOT/'assets/en_zh_15000_wordbook.json'),('50k',pathlib.Path(os.environ.get('WORDBOOK_50K_SOURCE', ROOT/'build/en_zh_ecdict_real_50000.json')))]
  sources += [(f'upstream_{i}',ROOT/'build/wordbook_planning_629'/f'sample_{i}.{ext}') for i,ext in enumerate(['xlsx','xlsx','xlsx','xlsx','xls','txt'])]
  sources += [('polluted',ROOT/'修正的单词本/en_zh_15000_wordbook.json'),('v1_ja',ROOT/'修正的单词本/中日_12000.json')]
  report=[]
  for name,source in sources:
    print(name,flush=True); source_sha=hashlib.sha256(source.read_bytes()).hexdigest()
    dest=out/name
    args=['convert','--source',source,'--out',dest,'--source-id',name]
    if name=='upstream_4': args+=['--columns','word,meaning']
    if name=='v1_ja': args+=['--language','ja','--gloss-language','zh-Hans']
    result=dict(name=name,source=str(source),sha256=source_sha,convert=run(args))
    if (dest/'manifest.json').exists():
      m=json.loads((dest/'manifest.json').read_text(encoding='utf-8'));result['counts']=m['counts'];result['entries']=m['entries']
      result['jsonl_bytes']=(dest/'entries.jsonl').stat().st_size
    if result['convert']['exit']==0:
      result['validate']=run(['validate','--input',dest]); result['build']=run(['build','--input',dest,'--out',out/(name+'_package')]);result['rebuild']=run(['build','--input',dest,'--out',out/(name+'_repeat')])
      a=out/(name+'_package');b=out/(name+'_repeat')
      result['reproducible']=all(p.read_bytes()==(b/p.name).read_bytes() for p in a.iterdir())
      result['package_files']={p.name:dict(bytes=p.stat().st_size,sha256=hashlib.sha256(p.read_bytes()).hexdigest()) for p in a.iterdir()}
    result['source_unchanged']=hashlib.sha256(source.read_bytes()).hexdigest()==source_sha
    report.append(result)
    (out/'acceptance.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
  print(out/'acceptance.json')
if __name__=='__main__':main()
