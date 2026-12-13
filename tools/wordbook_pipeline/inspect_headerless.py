"""Generate review evidence for sources rejected due to missing column headers."""
import collections
import json
import pathlib
import sys
import openpyxl
import xlrd
from pipeline import write_json

def inspect(source):
  if source.suffix == '.xlsx':
    book = openpyxl.load_workbook(source, read_only=True, data_only=False)
    sheets = [(s.title, list(s.iter_rows(values_only=True))) for s in book]
    book.close()
  else:
    book = xlrd.open_workbook(source, on_demand=True)
    sheets = [(s.name, [s.row_values(i) for i in range(s.nrows)]) for s in book.sheets()]
    book.release_resources()
  return [dict(sheet=name, rows=len(rows), widths=dict(collections.Counter(len(r) for r in rows)),
               samples=[rows[i] for i in sorted({0, len(rows)//2, len(rows)-1})] if rows else [])
          for name, rows in sheets]

def main():
  old = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding='utf-8'))
  acquired = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding='utf-8'))
  sources = {x['path']: x for x in acquired['files']}
  result = []
  for book in old['files']:
    if not any(k.startswith('ValueError:unsupported_or_duplicate_header:') for k in book.get('reasons', {})): continue
    source = sources[book['path']]
    sheets = inspect(pathlib.Path(source['local']))
    result.append(dict(path=book['path'], git_blob_sha1=book['git_blob_sha1'], sha256=source['sha256'],
                       sheets=sheets, columns=['word', 'meaning'], review_status='pending'))
  output = pathlib.Path(sys.argv[3])
  if output.exists(): raise FileExistsError(output)
  write_json(output, result)
  print(json.dumps(dict(files=len(result), non_two_column=[r['path'] for r in result
        if any(set(s['widths'])-{2} for s in r['sheets'])])))

if __name__ == '__main__': main()
