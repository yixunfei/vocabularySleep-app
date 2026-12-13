"""Bind approved English glosses to immutable workbook rows that contain only 无."""

import argparse
import collections
import json
import unicodedata
from pathlib import Path

import openpyxl

from adapters import HEADERS
from inventory import digest
from model import sha
from pipeline import records


DEFINITIONS = Path(__file__).with_name('accented_placeholder_glosses.json')
DICTIONARY = 'https://www.merriam-webster.com/dictionary/'


def read(path):
    return json.loads(path.read_bytes())


def write(path, document):
    with path.open('x', encoding='utf-8', newline='\n') as stream:
        stream.write(json.dumps(document, ensure_ascii=False, indent=2) + '\n')


def normalize(value):
    return ' '.join(unicodedata.normalize('NFC', value).split()) if isinstance(value, str) else ''


def pending_queue(queue, earlier):
    decided = set()
    for review in earlier:
        if isinstance(review, list):
            decided.update((row['source_path'], row['entry_id']) for row in review if row['before'] == '无')
        else:
            assert review['queue_sha256'] == digest(queue)
            decided.update((row['path'], row['entry_id']) for row in review['rows'])
    for record in records(queue):
        candidate = record['candidate']
        if (candidate['path'], candidate['entry_id']) not in decided:
            yield candidate


def inspect_source(path, candidates, source, ledger, terms):
    source_path = Path(source['local'])
    stage = Path(ledger['output'])
    manifest = read(stage / 'manifest.json')
    assert source['status'] == 'verified' and ledger['status'] == 'structure_complete'
    assert ledger['release_allowed'] is False and manifest['release_allowed'] is False
    assert manifest['source']['source_id'] == 'lilinji/English:' + path
    blob = source['git_blob_sha1']
    expected_hash = source['sha256']
    assert digest(source_path) == expected_hash == ledger['sha256'] == manifest['source']['sha256']
    ids = {row['entry_id'] for row in candidates}
    by_location = {row['location']: row for row in candidates}
    assert len(by_location) == len(candidates)
    previous_items = {row['source_ref']['location']: row for row in records(stage / 'items.jsonl')
                      if row['entry_id'] in ids}
    assert previous_items.keys() == by_location.keys(), path
    prior = {row['entry_id']: row for row in records(stage / 'entries.jsonl') if row['entry_id'] in ids}
    assert set(prior) == ids
    by_sheet = collections.defaultdict(list)
    for candidate in candidates:
        assert (candidate['source_sha256'], candidate['git_blob_sha1']) == (expected_hash, blob)
        entry = prior[candidate['entry_id']]
        assert entry['revision'] == candidate['revision'] and normalize(entry['lemma']) == candidate['word']
        assert [g for sense in entry['senses'] for g in sense['glosses']] == [{'language': 'zh', 'text': '无'}]
        assert previous_items[candidate['location']]['item_id'] == candidate['item_id']
        sheet, position = candidate['location'].rsplit('!', 1)
        by_sheet[sheet].append((int(position), candidate))
    adapter = manifest['adapter_config']
    column_profile = adapter.get('columns')
    approved_rows = {}
    witnesses = []
    workbook = openpyxl.load_workbook(source_path, read_only=True, data_only=False, keep_links=False)
    try:
        for name, requested in sorted(by_sheet.items()):
            rows = list(workbook[name].iter_rows(max_row=max(n for n, _ in requested) + 3))
            headers = column_profile or [str(cell.value).strip() if cell.value is not None else ''
                                         for cell in rows[0]]
            fields = [HEADERS.get(header, header) for header in headers]
            lemma_col, gloss_col = fields.index('word'), fields.index('meaning')
            for number, candidate in sorted(requested, key=lambda pair: pair[0]):
                lemma, gloss = (rows[number - 1][col] for col in (lemma_col, gloss_col))
                assert lemma.data_type in {'s', 'inlineStr'} and normalize(lemma.value) == candidate['word']
                assert gloss.data_type in {'s', 'inlineStr'} and gloss.value == '无', (path, candidate['location'])
                raw = dict(zip(fields, (cell.value for cell in rows[number - 1]), strict=True))
                context = {str(index - number): normalize(rows[index - 1][lemma_col].value)
                           for index in range(max(number - 3, 1), min(number + 4, len(rows) + 1))
                           if index != number and normalize(rows[index - 1][lemma_col].value)}
                meaning, reference = terms[candidate['word']]
                revision = sha(raw)
                location = candidate['location']
                assert location not in adapter.get('table_profile', {}).get('rows', {})
                approved_rows[location] = dict(action='correct_placeholder_gloss', before_sha256=revision,
                                               column=gloss_col + 1, meaning=meaning, reference=reference)
                witnesses.append(dict(path=path, location=location, entry_id=candidate['entry_id'],
                                      item_id=candidate['item_id'], lemma=candidate['word'], source_sha256=expected_hash,
                                      before_revision=candidate['revision'], raw_sha256=revision, context=context))
    finally:
        workbook.close()
    assert len(approved_rows) == len(candidates)
    return dict(path=path, git_blob_sha1=blob, sha256=expected_hash, review_status='table_rows_reviewed',
                table_profile=dict(sha256=expected_hash, rows=approved_rows)), witnesses


def editorial_terms(editorial):
    return {
        term: (meaning, reference if reference.startswith('https://') else DICTIONARY + reference)
        for term, (meaning, reference) in read(editorial)['terms'].items()
    }


def profile_name(editorial):
    return ('accented_placeholder_profiles.json' if editorial.resolve() == DEFINITIONS
            else f'{editorial.stem}_profiles.json')


def main():
    if not __debug__:
        raise RuntimeError('run source review with Python assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--queue', required=True, type=Path)
    parser.add_argument('--scan-summary', required=True, type=Path)
    parser.add_argument('--earlier', required=True, action='append', type=Path)
    parser.add_argument('--editorial', default=DEFINITIONS, type=Path)
    parser.add_argument('--previous', required=True, type=Path)
    parser.add_argument('--acquisition', required=True, type=Path)
    parser.add_argument('--out', required=True, type=Path)
    args = parser.parse_args()
    scan = read(args.scan_summary)
    assert digest(args.queue) == scan['queue_sha256']
    ledger = read(args.previous)
    acquired = read(args.acquisition)
    assert ledger['commit'] == acquired['commit'] == scan['fixed_commit']
    assert len(ledger['files']) == ledger['expected'] == scan['sources_scanned']
    terms = editorial_terms(args.editorial)
    by_file = collections.defaultdict(list)
    pending = list(pending_queue(args.queue, list(map(read, args.earlier))))
    for candidate in pending:
        if candidate['word'] in terms and candidate['path'].lower().endswith('.xlsx'):
            by_file[candidate['path']].append(candidate)
    assert set(terms) == {row['word'] for rows in by_file.values() for row in rows}
    sources = {row['path']: row for row in acquired['files']}
    previous = {row['path']: row for row in ledger['files']}
    args.out.mkdir()
    profiles = []
    witnesses = []
    for path, candidates in sorted(by_file.items()):
        profile, reviewed = inspect_source(path, candidates, sources[path], previous[path], terms)
        profiles.append(profile)
        witnesses.extend(reviewed)
        if len(profiles) % 30 == 0:
            print(f'{len(profiles)} workbooks checked', flush=True)
    observations = dict(queue_sha256=digest(args.queue), prior_ledger_sha256=digest(args.previous),
                        previous_rows=len(pending),
                        previous_entries=len({(row['path'], row['entry_id']) for row in pending}),
                        rows=witnesses)
    write(args.out / profile_name(args.editorial), dict(profiles=profiles))
    write(args.out / 'row-witnesses.json', observations)
    print(f'{len(profiles)} workbooks, {len(witnesses)} rows and {len(terms)} terms')


if __name__ == '__main__':
    main()
