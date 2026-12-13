"""Read-only source ledger. No historical repair scripts are imported."""
import hashlib, json, pathlib, re
ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / 'docs/wordbooks/p0_p2'
def digest(p):
  with p.open('rb') as f:
    return hashlib.file_digest(f, 'sha256').hexdigest()
def save(name, obj):
  (OUT/name).write_text(json.dumps(obj, ensure_ascii=False, indent=2)+'\n', encoding='utf-8')
def main():
  paths = set((ROOT/'修正的单词本').glob('*.json'))
  paths.update((ROOT/'assets').rglob('*wordbook*.json'))
  paths.update((ROOT/'wordbooks').rglob('*.json'))
  paths.update(ROOT.glob('*.json'))
  paths.update(ROOT.glob('*.txt'))
  files=[]
  for p in sorted(paths):
    rel=p.relative_to(ROOT).as_posix()
    row={'path':rel,'sha256':digest(p),'bytes':p.stat().st_size,'role':'pending', 'release':'blocked_unreviewed'}
    if rel.startswith('修正'): row['role']='corrected'
    elif rel.startswith('assets'): row['role']='bundled' if rel=='assets/en_zh_15000_wordbook.json' else 'asset_candidate'
    elif rel.startswith('wordbooks'): row['role']='example_template'
    if p.suffix=='.json':
      try:
        d=json.loads(p.read_text(encoding='utf-8-sig'))
        if isinstance(d,dict):
          es=d.get('entries',[]); b=d.get('book',d.get('metadata',{}))
          row.update(records=len(es),metadata=b)
          if es and isinstance(es[0],dict):
            e=es[0]; lemma=e.get('lemma',{})
            row['language_evidence']={'declared_source':b.get('source_language'),'declared_target':b.get('target_language'),'lemma':lemma.get('language') if isinstance(lemma,dict) else None,'first_gloss_languages':sorted({g.get('lang','und') for g in e.get('glosses',[]) if isinstance(g,dict)})}
      except (ValueError,UnicodeError) as ex: row['parse_error']=str(ex)
    row['use']='pubspec.yaml asset + current default' if row['role']=='bundled' else 'offline only; not replacement authority'
    files.append(row)
  save('local_sources.json',files)
  tree=json.loads((ROOT/'build/wordbook_planning_629/upstream-tree.json').read_text(encoding='utf-8'))
  assert not tree['truncated']
  structured=[x for x in tree['tree'] if pathlib.Path(x['path']).suffix.lower() in ('.xlsx','.xls','.txt')]
  def norm(s): return re.sub(r'[\W_]|学习版|复习版|词汇表|漫画版','',pathlib.Path(s).stem)
  rows=[]
  for x in tree['tree']:
    if x['type']!='blob': continue
    ext=pathlib.Path(x['path']).suffix.lower()
    row={k:x[k] for k in ('path','sha','size')}; row['sha_algorithm']='git-blob-sha1'
    row.update(language_pair=['en','zh'],license_status='unresolved_no_redistribution',commit=tree['commit'])
    row['classification']='structured' if ext in ('.xlsx','.xls','.txt') else 'associated_material'
    if ext=='.pdf':
      candidates=[s['path'] for s in structured if norm(s['path'])==norm(x['path'])]
      basename=pathlib.Path(x['path']).name
      material_kind=next((kind for marker,kind in [('词汇表','pdf_wordlist_candidate'),('漫画版','pdf_comic'),('学习版','pdf_learning'),('复习版','pdf_review')] if marker in basename),'pdf_needs_review')
      row.update(classification=material_kind,material_family=str(pathlib.Path(x['path']).parent).replace('\\','/'), structured_candidates=candidates, correspondence='filename_candidate_unverified' if candidates else 'no_filename_match_content_review_required', extraction_status='deferred_P3')
    rows.append(row)
  for row in rows:
    if row['path'].endswith('.pdf'):
      row['identical_blob_paths']=[other['path'] for other in rows if other['sha']==row['sha'] and other['path']!=row['path']]
  save('upstream.lock.json',{'commit':tree['commit'],'tree_sha256':digest(ROOT/'build/wordbook_planning_629/upstream-tree.json'),'files':rows})
  remote=[]
  for f in ('s3-wordbooks.json','s3-old-resources.json'):
    p=ROOT/'docs/learning/real_50k_524'/f
    remote.append({'inventory':str(p.relative_to(ROOT)),'inventory_sha256':digest(p),'objects':[dict(x,content_sha256=None,verification='historical_metadata_only') for x in json.loads(p.read_text())]})
  save('historical_remote.json',remote)
  save('coverage.json',{'local_files':len(files),'corrected':sum(r['role']=='corrected' for r in files),'structured':len(structured),'pdf':sum(r['path'].endswith('.pdf') for r in rows),'original_32':'not located as complete separate local collection; historical old_resources metadata retained; no fabricated content SHA','pdf_unique_count':None,'pdf_unique_reason':'requires P3 body comparison; filename mismatch does not prove uniqueness'})
if __name__=='__main__': main()
