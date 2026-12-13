"""Process-isolated parse baseline: wall time and sampled RSS (not heap)."""
import argparse, gzip, hashlib, json, pathlib, platform, subprocess, sys, threading, time
import psutil

def measure(path, mode):
  stop=threading.Event(); proc=psutil.Process(); base=proc.memory_info().rss; peak=[base]
  def sample():
    while not stop.wait(.005): peak[0]=max(peak[0],proc.memory_info().rss)
  t=threading.Thread(target=sample); t.start(); start=time.perf_counter()
  if mode=='json':
    data=json.loads(path.read_text(encoding='utf-8-sig')); count=len(data['entries'])
  else:
    import ijson
    with path.open('rb') as f: count=sum(1 for _ in ijson.items(f,'entries.item',use_float=True))
  elapsed=time.perf_counter()-start; peak[0]=max(peak[0],proc.memory_info().rss); stop.set(); t.join()
  return dict(mode=mode,records=count,seconds=elapsed,rss_base=base,rss_sampled_peak=peak[0],rss_increment=peak[0]-base)

def main():
  ap=argparse.ArgumentParser(); ap.add_argument('source'); ap.add_argument('--mode'); a=ap.parse_args(); p=pathlib.Path(a.source)
  if a.mode: print(json.dumps(measure(p,a.mode))); return
  runs=[json.loads(subprocess.check_output([sys.executable,__file__,str(p),'--mode',m])) for m in ('json','stream') for _ in range(3)]
  raw=p.read_bytes()
  print(json.dumps(dict(path=str(p),sha256=hashlib.sha256(raw).hexdigest(),bytes=len(raw),gzip_bytes=len(gzip.compress(raw,mtime=0)),python=sys.version,platform=platform.platform(),method='3 independent processes per mode; warm OS cache uncontrolled; RSS sampled 5ms; no Flutter/UI claim',runs=runs),indent=2))
if __name__=='__main__': main()
