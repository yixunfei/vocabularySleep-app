"""Offline wordbook pipeline. Exit 2 means failure or quarantined content."""
import argparse, json, pathlib, sys
from adapters import read_rows
from inventory import digest
from logical import compact, expand
from pipeline import convert,validate,records,new_dir,write_json
from package import build,verify

def main():
  p=argparse.ArgumentParser(); sub=p.add_subparsers(dest='command',required=True)
  for command in ('inspect','convert','validate','diff','build','verify','compact','expand'):
    s=sub.add_parser(command)
    if command in ('inspect','convert'): s.add_argument('--source',required=True)
    if command in ('validate','build','verify','compact','expand'): s.add_argument('--input',required=True)
    if command in ('inspect','convert','diff','build','compact','expand'): s.add_argument('--out',required=True)
    if command=='build':
      s.add_argument('--compact-sqlite',action='store_true',help='Use 32 KiB SQLite pages')
      s.add_argument('--packed-sqlite',action='store_true',help='Use length-prefixed zlib for smaller SQLite JSON rows')
      s.add_argument('--media-root',help='Directory containing explicitly referenced content-addressed media files')
    if command=='convert':
      s.add_argument('--source-id',required=True); s.add_argument('--language',default='en'); s.add_argument('--gloss-language',default='zh'); s.add_argument('--registry'); s.add_argument('--columns',help='Explicit headerless column names, comma-separated')
    if command=='diff': s.add_argument('--before',required=True); s.add_argument('--after',required=True)
  a=p.parse_args()
  try:
    if a.command=='convert':
      result=convert(a.source,a.out,a.source_id,a.language,a.gloss_language,a.registry,a.columns.split(',') if a.columns else None)
      print(json.dumps({'complete':result['complete'],'counts':result['counts']})); return 0 if result['complete'] else 2
    if a.command=='validate': result={'valid':bool(validate(a.input))}
    elif a.command=='build': result=build(a.input,a.out,compact_sqlite=a.compact_sqlite,packed_sqlite=a.packed_sqlite,media_root=a.media_root)
    elif a.command=='verify': result=verify(a.input)
    elif a.command=='compact': result=compact(a.input,a.out)
    elif a.command=='expand': result=expand(a.input,a.out)
    elif a.command=='inspect':
      out=new_dir(a.out); n=0
      with (out/'rows.jsonl').open('w',encoding='utf-8') as f:
        for loc,row in read_rows(a.source):
          n+=1; f.write(json.dumps({'location':loc,'keys':list(row) if isinstance(row,dict) else [],'error':row.get('_error') if isinstance(row,dict) else 'not_object'},ensure_ascii=False)+'\n')
      result=dict(sha256=digest(pathlib.Path(a.source)),records=n); write_json(out/'inspection.json',result)
    else:
      validate(a.before,False); validate(a.after,False)
      before={e['entry_id']:e for e in records(pathlib.Path(a.before)/'entries.jsonl')}; after={e['entry_id']:e for e in records(pathlib.Path(a.after)/'entries.jsonl')}
      bi={i['item_id']:i['ordinal'] for i in records(pathlib.Path(a.before)/'items.jsonl')}; ai={i['item_id']:i['ordinal'] for i in records(pathlib.Path(a.after)/'items.jsonl')}
      result=dict(added=sorted(after.keys()-before.keys()),removed=sorted(before.keys()-after.keys()),changed=sorted(k for k in before.keys()&after.keys() if before[k]['revision']!=after[k]['revision']),reordered=sorted(k for k in bi.keys()&ai.keys() if bi[k]!=ai[k]))
      write_json(new_dir(a.out)/'diff.json',result)
    print(json.dumps(result)); return 0
  except Exception as ex:
    print(f'{type(ex).__name__}: {ex}',file=sys.stderr); return 2
if __name__=='__main__': sys.exit(main())
