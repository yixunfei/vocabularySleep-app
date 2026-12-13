"""Verify targeted gloss repairs and recount the remaining upstream placeholders."""

import argparse
import collections
import hashlib
import json
from concurrent.futures import ProcessPoolExecutor
from copy import deepcopy
from pathlib import Path

from inventory import digest
from model import sha
from package import build, verify
from pipeline import records, validate, write_json
from prepare_accented_placeholders import DEFINITIONS, editorial_terms, profile_name, read


def assert_entry(before, after, decision, witness):
    expected = deepcopy(before)
    assert expected['revision'] == witness['before_revision'] and expected['lemma'] == witness['lemma']
    glosses = [g for sense in expected['senses'] for g in sense['glosses']]
    assert glosses == [{'language': 'zh', 'text': '无'}]
    glosses[0]['text'] = decision['meaning']
    expected['revision'] = sha({k: v for k, v in expected.items() if k not in ('entry_id', 'revision')})
    assert before['revision'] != expected['revision'] and expected == after


def verify_reviewed_book(task):
    old, new, retry, decisions, witnesses, package_root, duplicate_packages = task
    assert all(old[key] == new[key] == retry[key] for key in
               ('status', 'counts', 'entries', 'items', 'reasons', 'git_blob_sha1', 'sha256', 'source_unchanged'))
    previous, stage, duplicate = (Path(row['output']) for row in (old, new, retry))
    before = validate(previous)
    manifest = validate(stage)
    assert manifest == validate(duplicate)
    assert before['book'] == manifest['book'] and before['source'] == manifest['source']
    for name in ('manifest.json', 'items.jsonl', 'identity_registry.json', 'entries.jsonl', 'report.jsonl'):
        assert digest(stage / name) == digest(duplicate / name), (new['path'], name)
    for name in ('items.jsonl', 'identity_registry.json'):
        assert digest(previous / name) == digest(stage / name), (new['path'], name)
    before_adapter = before['adapter_config']
    after_adapter = manifest['adapter_config']
    assert {k: v for k, v in before_adapter.items() if k != 'table_profile'} == {
        k: v for k, v in after_adapter.items() if k != 'table_profile'}
    earlier = before_adapter.get('table_profile', {}).get('rows', {})
    assert not (decisions.keys() & earlier.keys())
    assert after_adapter['table_profile']['rows'] == dict(earlier, **decisions)

    by_entry = {}
    for loc, witness in witnesses.items():
        decision = decisions[loc]
        assert witness['raw_sha256'] == decision['before_sha256']
        prior = by_entry.setdefault(witness['entry_id'], (witness, decision))
        assert prior[1]['meaning'] == decision['meaning']
    seen = set()
    for entry, next_entry in zip(records(previous / 'entries.jsonl'), records(stage / 'entries.jsonl'), strict=True):
        if entry['entry_id'] in by_entry:
            witness, decision = by_entry[entry['entry_id']]
            assert_entry(entry, next_entry, decision, witness)
            seen.add(entry['entry_id'])
        else:
            assert entry == next_entry
    assert seen == by_entry.keys()
    seen.clear()
    for row, next_row in zip(records(previous / 'report.jsonl'), records(stage / 'report.jsonl'), strict=True):
        loc = row['location']
        if loc in witnesses:
            assert {k: v for k, v in next_row.items() if k not in ('raw', 'table_review')} == row
            assert next_row['table_review'] == decisions[loc]
            assert next_row['raw']['meaning'] == '无' and sha(next_row['raw']) == witnesses[loc]['raw_sha256']
            seen.add(loc)
        else:
            assert row == next_row
    assert seen == witnesses.keys()

    package = package_root / new['git_blob_sha1']
    expected = dict(entries=new['entries'], items=new['items'], release_allowed=False, verified=True)
    assert build(stage, package) == verify(package) == expected
    package_hash = digest(package / 'manifest.json')
    if duplicate_packages is not None:
        other_package = duplicate_packages / new['git_blob_sha1']
        assert build(duplicate, other_package) == verify(other_package) == expected
        assert package_hash == digest(other_package / 'manifest.json')
    return dict(source_path=new['path'], source_sha256=new['sha256'], git_blob_sha1=new['git_blob_sha1'],
                stage_manifest_sha256=digest(stage / 'manifest.json'),
                package_manifest_sha256=package_hash,
                reviewed_rows=len(witnesses), revised_entries=len(by_entry), preserved_table_decisions=len(earlier))


def checked_rows(file, expected):
    hasher = hashlib.sha256()
    with file.open('rb') as stream:
        for raw in stream:
            hasher.update(raw)
            yield json.loads(raw)
    assert hasher.hexdigest() == expected['sha256'] and file.stat().st_size == expected['bytes'], file


def recount(row):
    stage = Path(row['output'])
    manifest = read(stage / 'manifest.json')
    specified = {f['path']: f for f in manifest['files']}
    count = 0
    single_wu = set()
    for entry in checked_rows(stage / 'entries.jsonl', specified['entries.jsonl']):
        count += 1
        glosses = [g for sense in entry['senses'] for g in sense['glosses']]
        if glosses == [{'language': 'zh', 'text': '无'}]:
            single_wu.add(entry['entry_id'])
    assert count == manifest['entries'] == row['entries']
    if not single_wu:
        return 0, 0, 0
    members = 0
    positions = 0
    for item in checked_rows(stage / 'items.jsonl', specified['items.jsonl']):
        positions += 1
        members += item['entry_id'] in single_wu
    assert positions == manifest['items'] == row['items']
    return len(single_wu), members, 1


def main():
    if not __debug__:
        raise RuntimeError('run verification with Python assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--previous', required=True, type=Path)
    parser.add_argument('--current', required=True, type=Path)
    parser.add_argument('--rerun', required=True, type=Path)
    parser.add_argument('--prepared', required=True, type=Path)
    parser.add_argument('--packages', required=True, type=Path)
    parser.add_argument('--rerun-packages', type=Path)
    parser.add_argument('--editorial', default=DEFINITIONS, type=Path)
    parser.add_argument('--out', required=True, type=Path)
    args = parser.parse_args()
    old_doc, new_doc, rerun_doc = map(read, (args.previous, args.current, args.rerun))
    ledgers = old_doc, new_doc, rerun_doc
    assert len({doc['commit'] for doc in ledgers}) == 1
    assert all(doc['processed'] == doc['expected'] == 967 for doc in ledgers)
    assert all(doc['status_counts'] == old_doc['status_counts'] for doc in ledgers)
    old, new, rerun = ({row['path']: row for row in doc['files']} for doc in ledgers)
    assert old.keys() == new.keys() == rerun.keys()
    profile = args.prepared / profile_name(args.editorial)
    witness_file = args.prepared / 'row-witnesses.json'
    staged = {row['path']: row['table_profile']['rows'] for row in read(profile)['profiles']}
    witness_doc = read(witness_file)
    assert witness_doc['prior_ledger_sha256'] == digest(args.previous)
    witnessed = collections.defaultdict(dict)
    for row in witness_doc['rows']:
        assert row['location'] not in witnessed[row['path']]
        witnessed[row['path']][row['location']] = row
    assert staged.keys() == witnessed.keys()
    assert all(staged[path].keys() == witnessed[path].keys() for path in staged)
    terms = editorial_terms(args.editorial)
    for path, rows in witnessed.items():
        for location, witness in rows.items():
            decision = staged[path][location]
            assert (decision['meaning'], decision['reference']) == terms[witness['lemma']]
    tasks = []
    for path, original in old.items():
        assert all(row['release_allowed'] is False and row['semantic_review'] == 'pending'
                   for row in (original, new[path], rerun[path]))
        if path in staged:
            tasks.append((original, new[path], rerun[path], staged[path], witnessed[path],
                          args.packages, args.rerun_packages))
        else:
            assert {k: v for k, v in new[path].items() if k != 'inherited_from'} == {
                k: v for k, v in original.items() if k != 'inherited_from'}
            assert new[path] == rerun[path]
    args.packages.mkdir()
    if args.rerun_packages is not None:
        args.rerun_packages.mkdir()
    with ProcessPoolExecutor(max_workers=4) as pool:
        sources = []
        for result in pool.map(verify_reviewed_book, tasks):
            sources.append(result)
            if len(sources) % 25 == 0:
                print(f'{len(sources)} reviewed packages verified', flush=True)
        print('Recounting remaining placeholders across 967 sources', flush=True)
        counts = tuple(map(sum, zip(*pool.map(recount, new.values(), chunksize=12))))
    revised = sum(row['revised_entries'] for row in sources)
    reviewed = sum(row['reviewed_rows'] for row in sources)
    assert counts[0] + revised == witness_doc['previous_entries']
    assert counts[1] + reviewed == witness_doc['previous_rows']
    editorial = read(args.editorial)
    result = dict(
        format=editorial.get('review_format', 'wordbook.p3.accented-placeholder-review.v1'),
        upstream_commit=new_doc['commit'],
        ledger_before=dict(sha256=digest(args.previous), status_counts=old_doc['status_counts']),
        ledger_after=dict(sha256=digest(args.current), status_counts=new_doc['status_counts'],
                          entries=sum(row['entries'] for row in new.values()),
                          items=sum(row['items'] for row in new.values())),
        terms=editorial['terms'], editorial_sha256=digest(args.editorial),
        profile_sha256=digest(profile), row_witnesses_sha256=digest(witness_file),
        revised_entry_count=revised, reviewed_row_count=reviewed, preserved_other_sources=len(old) - len(sources),
        remaining_single_wu=dict(zip(('entries', 'rows', 'sources'), counts, strict=True)),
        sources=sources, reproducible_stages=True, semantic_review='pending', release_allowed=False)
    if args.rerun_packages is not None:
        result['reproducible_packages'] = True
    write_json(args.out, result)
    print(f'{len(sources)} packages, {revised} revised entries, {reviewed} original rows, {counts[0]} pending')


if __name__ == '__main__':
    main()
