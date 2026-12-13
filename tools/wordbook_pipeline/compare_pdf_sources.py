"""Compare PDF candidates against accepted content from the locked source ledger."""
import argparse
import collections
import hashlib
import json
import pathlib
import unicodedata


ROOT = pathlib.Path(__file__).resolve().parents[2]
COMPLETE = 'structure_complete'
QUARANTINED = 'quarantined'
MATCH_ORDER = ('exact_lemma_and_gloss', 'exact_lemma', 'folded_lemma_and_gloss', 'folded_lemma')


def load(path):
  return json.loads(path.read_text(encoding='utf-8'))


def normalized(text):
  if not isinstance(text,str): raise ValueError('invalid_comparison_text')
  return ' '.join(unicodedata.normalize('NFC',text.replace('\u200b','')).split())


def ledger_rows(value, lock, classification):
  items = {f['path']:f for f in lock['files'] if f['classification']==classification}
  rows = {r['path']:r for r in value['files']}
  if (value['commit'] != lock['commit'] or value['expected'] != len(items)
      or value['processed'] != len(items) or len(rows) != len(value['files'])
      or rows.keys() != items.keys()
      or any(row['git_blob_sha1'] != items[path]['sha'] or row['release_allowed'] is not False
             for path,row in rows.items())):
    raise ValueError('comparison_ledger_scope_mismatch')
  return rows.values()


def pdf_candidates(rows):
  for source in rows:
    if source['status'] != 'extracted_pending_review' or not source['source_unchanged']:
      raise ValueError('incomplete_pdf_extraction')
    count = 0
    page_number = 0
    with pathlib.Path(source['output']).open(encoding='utf-8') as stream:
      for page_number,line in enumerate(stream,1):
        page = json.loads(line)
        if (page['page'] != page_number or page['source_sha256'] != source['sha256']
            or page['git_blob_sha1'] != source['git_blob_sha1']
            or page['source_id'] != 'lilinji/English:'+source['path']):
          raise ValueError('pdf_comparison_origin_mismatch')
        containers = (('pipe', page['rows']), ('layout', page.get('layout_rows',[])))
        for kind, lines in containers:
          for index,row in enumerate(lines,1):
            entries = row['candidates'] if kind=='layout' else [row['candidate_entry']]
            for part,entry in enumerate(entries,1):
              if entry is None: continue
              if entry['status'] != 'unreviewed' or not normalized(entry['lemma']) or not normalized(entry['gloss']):
                raise ValueError('invalid_pdf_candidate')
              count += 1
              yield {'path':source['path'],'source_sha256':source['sha256'],'page':page_number,
                     'kind':kind,'line':index,'part':part,'bbox':row['bbox'],
                     'through_line':row.get('through_line',index),'candidate':entry}
    if count != source['candidate_rows'] or page_number != source['pages']:
      raise ValueError('pdf_comparison_candidate_count_mismatch')


def verified_records(directory, manifest, name):
  descriptors = [f for f in manifest['files'] if f['path']==name]
  if len(descriptors)!=1: raise ValueError('comparison_stage_manifest_mismatch')
  descriptor = descriptors[0]
  sha = hashlib.sha256()
  size = 0
  with (directory/name).open('rb') as stream:
    for line in stream:
      size += len(line)
      sha.update(line)
      yield json.loads(line)
  if sha.hexdigest()!=descriptor['sha256'] or size!=descriptor['bytes']:
    raise ValueError('comparison_stage_file_changed')


def collect_structured(row, targets, matches):
  directory = pathlib.Path(row['output'])
  manifest = load(directory/'manifest.json')
  source = manifest['source']
  status = row['status']
  if (status not in (COMPLETE,QUARANTINED) or manifest['complete'] != (status==COMPLETE)
      or manifest['release_allowed'] is not False or source['source_id']!='lilinji/English:'+row['path']
      or source['sha256']!=row['sha256'] or manifest['entries']!=row['entries'] or manifest['items']!=row['items']):
    raise ValueError('comparison_staging_scope_mismatch')
  selected = collections.defaultdict(list)
  seen = 0
  for entry in verified_records(directory,manifest,'entries.jsonl'):
    seen += 1
    if entry['language'].split('-')[0].lower()!='en': continue
    word = normalized(entry['lemma'])
    pairs = targets.get(word.casefold())
    if not pairs: continue
    glosses = {normalized(g['text']) for sense in entry['senses'] for g in sense['glosses']
               if g['language'].split('-')[0].lower()=='zh'}
    for key in pairs:
      kind = 'exact_lemma' if key[0]==word else 'folded_lemma'
      if key[1] in glosses: kind += '_and_gloss'
      slot = matches[key][status]
      if kind in slot: continue
      witness = {'path':row['path'],'git_blob_sha1':row['git_blob_sha1'],
                 'source_sha256':source['sha256'],'entry_id':entry['entry_id']}
      slot[kind] = witness
      selected[entry['entry_id']].append(witness)
  if seen!=manifest['entries']: raise ValueError('comparison_stage_entry_count_mismatch')
  if selected:
    item_count = 0
    for item in verified_records(directory,manifest,'items.jsonl'):
      item_count += 1
      if item['entry_id'] not in selected: continue
      ref = item['source_ref']
      if ref['sha256']!=source['sha256'] or ref['source_id']!=source['source_id'] or not ref['location']:
        raise ValueError('comparison_structured_origin_mismatch')
      for witness in selected.pop(item['entry_id']):
        witness.update(location=ref['location'],item_id=item['item_id'])
    if selected or item_count!=manifest['items']: raise ValueError('comparison_structured_witness_missing')
  return seen


def best_match(matches):
  for kind in MATCH_ORDER:
    for scope in (COMPLETE,QUARANTINED):
      if kind in matches.get(scope,{}): return f'{kind}:{scope}'
  return 'no_accepted_witness'


def compare(extraction, governance, lock, out):
  pdfs = list(ledger_rows(extraction,lock,'pdf_wordlist_candidate'))
  structured = list(ledger_rows(governance,lock,'structured'))
  candidates = list(pdf_candidates(pdfs))
  targets = collections.defaultdict(set)
  for row in candidates:
    entry = row['candidate']
    key = normalized(entry['lemma']),normalized(entry['gloss'])
    targets[key[0].casefold()].add(key)
  matches = collections.defaultdict(lambda:collections.defaultdict(dict))
  rows_counted = sum(collect_structured(row,targets,matches) for row in structured)
  out.mkdir(parents=True,exist_ok=False)
  counts = collections.Counter()
  per_source = {row['path']:collections.Counter() for row in pdfs}
  with (out/'candidates.jsonl').open('x',encoding='utf-8',newline='\n') as stream:
    for row in candidates:
      entry = row['candidate']
      key = normalized(entry['lemma']),normalized(entry['gloss'])
      found = matches.get(key,{})
      status = best_match(found)
      counts[status] += 1
      per_source[row['path']][status] += 1
      stream.write(json.dumps(dict(row,comparison=status,witnesses=found),ensure_ascii=False)+'\n')
  summary = {'format':'wordbook.pdf-structured-comparison.v1','commit':lock['commit'],
             'structured_sources':len(structured),'structured_accepted_entries_scanned':rows_counted,
             'pdf_sources':len(pdfs),'pdf_candidates':len(candidates),'relation_counts':dict(counts),
             'release_allowed':False,'semantic_review':'pending',
             'files':[{'path':r['path'],'source_sha256':r['sha256'],'git_blob_sha1':r['git_blob_sha1'],
                       'pages':r['pages'],'candidate_rows':r['candidate_rows'],
                       'relation_counts':dict(per_source[r['path']])} for r in pdfs]}
  (out/'comparison.json').write_text(json.dumps(summary,ensure_ascii=False,indent=2)+'\n',
                                    encoding='utf-8',newline='\n')
  return summary


def main():
  parser = argparse.ArgumentParser()
  parser.add_argument('--extraction',required=True,type=pathlib.Path)
  parser.add_argument('--governance',required=True,type=pathlib.Path)
  parser.add_argument('--out',required=True,type=pathlib.Path)
  args = parser.parse_args()
  summary = compare(load(args.extraction),load(args.governance),
                    load(ROOT/'docs/wordbooks/p0_p2/upstream.lock.json'),args.out)
  print(json.dumps(summary['relation_counts'],ensure_ascii=False))
  return 0


if __name__ == '__main__': raise SystemExit(main())
