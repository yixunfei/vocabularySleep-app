"""Bounded source adapters; all data rows, including blanks, reach disposition."""
import csv, json, pathlib, re, zipfile
from contextlib import closing
import ijson
from model import ReviewedSourceRow, sha
from table_review import apply_table_review
MAX_SOURCE=256*1024*1024
MAX_ROW=4*1024*1024
HEADERS={'单词':'word','释义':'meaning','英音':'ipa_uk','美音':'ipa_us','word':'word','lemma':'word','meaning':'meaning','translation':'meaning','id':'id'}

class SourceHeader(dict):
  """Adapter-owned marker; source JSON cannot impersonate a skipped header."""

class SourceBlankLine(dict):
  """Adapter-owned marker for a verified blank at an approved position."""

def table_rows(rows, sheet, columns=None, *, reviews=None, cell_kind=None, formula_rows=None):
  header=columns
  fields=[HEADERS.get(k,k) for k in header] if header is not None else None
  for number, row in enumerate(rows,1):
    cells=[c.value for c in row] if reviews is not None else row
    loc=f'{sheet}!{number}'
    formula_columns = formula_rows.get(number) if formula_rows is not None else None
    if formula_columns:
      yield loc, {'_error':'formula_not_evaluated','cells':list(cells),
                  'formula_columns':formula_columns}
      if header is None:
        raise ValueError(f'formula_header:{loc}')
      if reviews is not None and loc in reviews:
        raise ValueError(f'table_review_unsupported_xls_formula:{loc}')
      continue
    if header is None:
      if not any(x is not None and x!='' for x in cells):
        yield loc, {'_error':'blank_before_header'}; continue
      header=[str(x).strip() if x is not None else '' for x in cells]
      fields=[HEADERS.get(x,x) for x in header]
      if len(set(fields))!=len(fields) or 'word' not in fields:
        raise ValueError(f'unsupported_or_duplicate_header:{sheet}:{header}')
      yield loc, SourceHeader(cells=list(cells))
      continue
    if len(cells)>len(header):
      yield loc, {'_error':'extra_columns','cells':cells}; continue
    data=dict(zip(fields,cells))
    if any(isinstance(v,str) and v.startswith('=') for v in cells): data['_error']='formula_not_evaluated'
    if columns is None and [str(v).strip() for v in cells]==header: data['_error']='repeated_header'
    if reviews is not None and loc in reviews:
      data=apply_table_review(data, fields, row, reviews.pop(loc), cell_kind)
    yield loc,data

def corrected_text_fields(raw, decision):
  word = decision['word']
  if (not isinstance(raw, str) or sha(raw) != decision['before_sha256']
      or not re.match(re.escape(word) + r'\s+\S', raw.lstrip())):
    raise ValueError('text_review_original_mismatch')
  return {'word': word, 'meaning': decision['meaning']}


def text_rows(path, profile):
  # POS boundary preserves multi-word phrases; no arbitrary whitespace split.
  standard_pos = re.compile(r'^(.+?)\s+((?:n|v|vt|vi|adj|adv|prep|pron|conj|interj|num|art|aux|abbr)\..+)$')
  reviewed_pos = {int(n): tag for n, tag in profile['pos_lines'].items()} if profile else {}
  blank_lines = set(profile['blank_lines']) if profile else set()
  quarantined = {int(n): reason for n, reason in profile['quarantine_lines'].items()} if profile else {}
  corrected = {int(n): decision for n, decision in profile.get('corrected_lines', {}).items()} if profile else {}
  with path.open(encoding=profile['encoding'] if profile else 'utf-8-sig') as source:
    for n, line in enumerate(source, 1):
      raw = line.rstrip('\r\n')
      content = raw.strip()
      loc = f'line:{n}'
      if n in blank_lines:
        if content: raise ValueError(f'text_profile_expected_blank:{loc}')
        blank_lines.remove(n)
        yield loc, SourceBlankLine(raw=raw)
        continue
      if n in quarantined:
        if not content: raise ValueError(f'text_profile_expected_content:{loc}')
        yield loc, {'_error': quarantined.pop(n), 'raw': raw}
        continue
      if n in corrected:
        decision = corrected.pop(n)
        yield loc, ReviewedSourceRow(corrected_text_fields(raw, decision), raw, {'text_review': decision})
        continue
      match = standard_pos.match(content)
      if n in reviewed_pos:
        tag = reviewed_pos.pop(n)
        # An explicit decision adds rows that the original adapter could not parse.
        reviewed = re.fullmatch(rf'(.+?)\s+({re.escape(tag)}\.\s*\S.*)', content)
        if match or not reviewed: raise ValueError(f'text_profile_pos_mismatch:{loc}')
        match = reviewed
      yield loc, {'word': match[1], 'meaning': match[2]} if match else {'_error': 'txt_unrecognized', 'raw': raw}
  if reviewed_pos or blank_lines or quarantined or corrected:
    raise ValueError('text_profile_location_missing')

def read_rows(path, columns=None, text_profile=None, table_profile=None):
  path=pathlib.Path(path)
  if path.stat().st_size>MAX_SOURCE: raise ValueError('source_size_limit')
  ext=path.suffix.lower()
  reviews=dict(table_profile['rows']) if table_profile is not None else None
  if ext=='.json':
    with path.open('rb') as f:
      first=next(ijson.parse(f),None)
    if first is None: raise ValueError('empty_json')
    prefix='item' if first[1]=='start_array' else 'entries.item'
    if prefix=='entries.item':
      with path.open('rb') as f:
        if not any(p=='entries' and e=='start_array' for p,e,v in ijson.parse(f)): raise ValueError('missing_entries_array')
    with path.open('rb') as f:
      for n,row in enumerate(ijson.items(f,prefix,use_float=True)):
        yield f'/entries/{n}' if prefix!='item' else f'/{n}',row
  elif ext in ('.csv','.tsv'):
    with path.open(encoding='utf-8-sig',newline='') as f:
      yield from table_rows(csv.reader(f,delimiter='\t' if ext=='.tsv' else ',',strict=True),'records',columns)
  elif ext=='.xlsx':
    import openpyxl
    with zipfile.ZipFile(path) as z:
      if sum(x.file_size for x in z.infolist())>MAX_SOURCE or len(z.infolist())>10000: raise ValueError('zip_limit')
    book=openpyxl.load_workbook(path,read_only=True,data_only=False,keep_links=reviews is None)
    try:
      for sheet in book:
        # Merged/hidden cells are not silently treated as ordinary data.
        with zipfile.ZipFile(path) as z:
          raw=z.read(sheet._worksheet_path)
          if b'<mergeCell ' in raw or b'hidden="1"' in raw or sheet.sheet_state!='visible':
            raise ValueError(f'unsupported_merged_or_hidden:{sheet.title}')
        yield from table_rows(sheet.iter_rows(values_only=reviews is None),sheet.title,columns,
                              reviews=reviews,cell_kind=lambda c: ('xlsx',c.data_type))
    finally: book.close()
  elif ext=='.xls':
    import xlrd
    from xls_formulas import formula_rows
    book=xlrd.open_workbook(path,on_demand=True)
    try:
      sheets = (book.sheet_by_index(i) for i in range(book.nsheets))
      with closing(formula_rows(book,path)) as formulas:
        for sheet, formula_columns in zip(sheets, formulas, strict=True):
          if max(formula_columns, default=0) > sheet.nrows:
            raise ValueError(f'unmapped_biff_formula:{sheet.name}')
          read_row=sheet.row_values if reviews is None else sheet.row
          yield from table_rows((read_row(i) for i in range(sheet.nrows)),sheet.name,columns,
                                reviews=reviews,cell_kind=lambda c: ('xls',c.ctype),
                                formula_rows=formula_columns)
    finally: book.release_resources()
  elif ext=='.txt':
    yield from text_rows(path, text_profile)
  else: raise ValueError('unsupported_format')
  if reviews: raise ValueError('table_review_location_missing')

def metadata(path):
  if pathlib.Path(path).suffix.lower()!='.json': return {}
  result={}
  for key in ('book','metadata','schema_version'):
    with open(path,'rb') as f:
      result.update({key:v for v in ijson.items(f,key,use_float=True)})
  return result
