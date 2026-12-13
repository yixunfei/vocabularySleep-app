"""Find source-row witnesses for all remaining literal 无 glosses."""

import argparse
import collections
import json
import re
from pathlib import Path

from compare_pdf_sources import ledger_rows, verified_records
from inventory import digest
from prepare_accented_placeholders import normalize, pending_queue, read


HAN = re.compile(r'[㐀-鿿]')
PLACEHOLDERS = {'无', '找不到解释', '暂无', '无释义', '无解释', '不详', '无翻译', '无解析'}


def candidate_id(candidate):
    return candidate['path'], candidate['entry_id'], candidate['location']


def read_stage(row):
    root = Path(row['output'])
    manifest = read(root / 'manifest.json')
    assert (row['status'], row['release_allowed'], manifest['release_allowed']) == ('structure_complete', False, False)
    assert manifest['source']['source_id'] == 'lilinji/English:' + row['path']
    assert manifest['source']['sha256'] == row['sha256']
    assert (manifest['entries'], manifest['items']) == (row['entries'], row['items'])
    entries = {}
    for entry in verified_records(root, manifest, 'entries.jsonl'):
        assert entry['entry_id'] not in entries
        glosses = [gloss for sense in entry['senses'] for gloss in sense['glosses']]
        chinese = tuple(normalize(gloss['text']) for gloss in glosses if gloss['language'] == 'zh')
        eligible = chinese if chinese and all(g not in PLACEHOLDERS and HAN.search(g) for g in chinese) else ()
        source = entry.get('extensions', {}).get('source', {})
        entries[entry['entry_id']] = {
            'word': normalize(entry['lemma']), 'revision': entry['revision'],
            'placeholder': glosses == [{'language': 'zh', 'text': '无'}],
            'glosses': eligible, 'ipa': [source.get('ipa_uk'), source.get('ipa_us')],
        }
    assert len(entries) == manifest['entries']
    items = list(verified_records(root, manifest, 'items.jsonl'))
    assert len(items) == manifest['items']
    assert all(item['source_ref']['sha256'] == row['sha256'] for item in items)
    ordinals = {item['ordinal']: entries[item['entry_id']]['word'] for item in items}
    assert len(ordinals) == len(items)
    row_decisions = manifest['adapter_config'].get('table_profile', {}).get('rows', {})
    return entries, items, ordinals, row_decisions


def corroboration(candidate, entry, item, ordinals, row, row_decisions):
    if candidate['path'] == row['path']:
        return None
    if any(a and b and a != b for a, b in zip(candidate['ipa'], entry['ipa'], strict=True)):
        return None
    offsets = sorted(
        int(offset) for offset, word in candidate['near'].items()
        if ordinals.get(item['ordinal'] + int(offset)) == word
    )
    distinct = {candidate['near'][str(offset)] for offset in offsets} - {candidate['word']}
    if len(distinct) < 2:
        return None
    location = item['source_ref']['location']
    decision = row_decisions.get(location, {})
    return {
        'path': row['path'], 'git_blob_sha1': row['git_blob_sha1'], 'source_sha256': row['sha256'],
        'entry_id': item['entry_id'], 'item_id': item['item_id'], 'location': location,
        'revision': entry['revision'], 'glosses': entry['glosses'], 'ipa': entry['ipa'],
        'offsets': offsets, 'distinct': len(distinct), 'both_sides': min(offsets) < 0 < max(offsets),
        'gloss_origin': 'reviewed_correction' if 'meaning' in decision else 'source_gloss',
    }


def scan(row, candidates, by_word, observed, witnesses, definitions):
    entries, items, ordinals, row_decisions = read_stage(row)
    placeholders = set()
    for item in items:
        entry = entries[item['entry_id']]
        word = entry['word']
        key = row['path'], item['entry_id'], item['source_ref']['location']
        if entry['placeholder']:
            candidate = candidates[key]
            assert candidate['item_id'] == item['item_id'] and candidate['ordinal'] == item['ordinal']
            assert candidate['source_sha256'] == row['sha256'] and candidate['git_blob_sha1'] == row['git_blob_sha1']
            assert candidate['revision'] == entry['revision'] and candidate['word'] == word and candidate['ipa'] == entry['ipa']
            assert all(ordinals.get(item['ordinal'] + int(n)) == value for n, value in candidate['near'].items())
            placeholders.add(item['entry_id'])
            observed.add(key)
        if word not in by_word or not entry['glosses']:
            continue
        definitions[word][row['path']] += 1
        for candidate in by_word[word]:
            witness = corroboration(candidate, entry, item, ordinals, row, row_decisions)
            if witness is not None:
                witnesses[candidate_id(candidate)].append(witness)
    assert placeholders == {key for key, entry in entries.items() if entry['placeholder']}


def write_queue(out, candidates, witnesses, definitions):
    counts = collections.Counter(dict.fromkeys((
        'rows_with_gloss_elsewhere', 'rows_with_neighbor_match', 'rows_with_source_gloss_match',
        'rows_with_reviewed_gloss_match', 'rows_with_neighbors_both_sides',
        'rows_with_consistent_neighbor_gloss',
    ), 0))
    with out.open('x', encoding='utf-8', newline='\n') as queue:
        for key, candidate in sorted(candidates.items()):
            matches = sorted(witnesses.get(key, ()), key=lambda row: (
                not row['both_sides'], -row['distinct'], row['path'], row['location'],
            ))
            priority = [row for row in matches if row['both_sides'] and row['distinct'] >= 3]
            word_definitions = definitions[candidate['word']]
            gloss_count = sum(word_definitions.values()) - word_definitions[candidate['path']]
            if gloss_count:
                counts['rows_with_gloss_elsewhere'] += 1
            if matches:
                counts['rows_with_neighbor_match'] += 1
            if any(row['gloss_origin'] == 'source_gloss' for row in matches):
                counts['rows_with_source_gloss_match'] += 1
            if any(row['gloss_origin'] == 'reviewed_correction' for row in matches):
                counts['rows_with_reviewed_gloss_match'] += 1
            if priority:
                counts['rows_with_neighbors_both_sides'] += 1
                if len({row['glosses'] for row in priority}) == 1:
                    counts['rows_with_consistent_neighbor_gloss'] += 1
            queue.write(json.dumps({
                'candidate': candidate, 'matches': matches,
                'nonplaceholder_gloss_occurrences': gloss_count, 'disposition': 'semantic_review_pending',
            }, ensure_ascii=False, separators=(',', ':')) + '\n')
    return dict(counts)


def main():
    if not __debug__:
        raise RuntimeError('Run witness verification with assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('governance', 'lock', 'queue', 'scan-summary', 'out'):
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--earlier', type=Path, action='append', required=True)
    args = parser.parse_args()
    ledger, lock, initial_scan = map(read, (args.governance, args.lock, args.scan_summary))
    assert digest(args.queue) == initial_scan['queue_sha256']
    assert ledger['commit'] == lock['commit'] == initial_scan['fixed_commit']
    rows = list(ledger_rows(ledger, lock, 'structured'))
    candidates = {}
    by_word = collections.defaultdict(list)
    for candidate in pending_queue(args.queue, list(map(read, args.earlier))):
        key = candidate_id(candidate)
        assert key not in candidates
        candidates[key] = candidate
        by_word[candidate['word']].append(candidate)
    observed = set()
    witnesses = collections.defaultdict(list)
    definitions = collections.defaultdict(collections.Counter)
    for row in rows:
        scan(row, candidates, by_word, observed, witnesses, definitions)
    assert observed == candidates.keys()
    args.out.mkdir()
    queue = args.out / 'queue.jsonl'
    counts = write_queue(queue, candidates, witnesses, definitions)
    summary = {
        'format': 'wordbook.p3.placeholder-source-witnesses.v1', 'upstream_commit': lock['commit'],
        'source_lock_sha256': digest(args.lock), 'current_ledger_sha256': digest(args.governance),
        'prior_queue_sha256': digest(args.queue), 'review_sha256': [digest(path) for path in args.earlier],
        'witness_queue_sha256': digest(queue), 'sources_scanned': len(rows),
        'entries_scanned': sum(row['entries'] for row in rows), 'items_scanned': sum(row['items'] for row in rows),
        'pending_entries': len({key[:2] for key in observed}), 'pending_rows': len(observed),
        'pending_sources': len({key[0] for key in observed}), 'pending_lemmas': len(by_word),
        **counts, 'semantic_review': 'pending', 'release_allowed': False,
    }
    (args.out / 'summary.json').write_text(
        json.dumps(summary, ensure_ascii=False, indent=2) + '\n', encoding='utf-8', newline='\n',
    )
    print(json.dumps(summary, ensure_ascii=False))


if __name__ == '__main__':
    main()
