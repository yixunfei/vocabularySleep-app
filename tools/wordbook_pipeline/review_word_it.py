"""Prepare and verify independently authored glosses for the locked Word It! workbook."""

import argparse
import csv
import hashlib
import json
from pathlib import Path
from xml.etree import ElementTree
from zipfile import ZipFile

from inventory import digest
from model import dumps, sha, uid
from package import build, verify
from pipeline import records, validate, write_json


ROOT = Path(__file__).resolve().parents[2]
SOURCE = '2.高考/Word It! 优先顺序高考单词.xlsx'
GLOSSES = Path(__file__).with_name('word_it_supplement_glosses.json')
EDITION = ROOT / 'docs/wordbooks/p3/word-it-second-edition-witness.json'
DICTIONARY = ROOT / 'docs/learning/real_50k_524/upstream-blob.json'
PROFILE = 'word_it_supplement_profile.json'
FIELDS = ('word', 'ipa_uk', 'ipa_us', 'meaning')


def read(path):
    return json.loads(path.read_bytes())


def source_record(ledger):
    return next(row for row in ledger['files'] if row['path'] == SOURCE)


def workbook_preimages(path):
    """Read cell kinds and original text from the OOXML, including explicit empty cells."""
    namespace = {'x': 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'}
    with ZipFile(path) as workbook:
        sheet = ElementTree.fromstring(workbook.read('xl/worksheets/sheet1.xml'))
    rows = sheet.findall('x:sheetData/x:row', namespace)
    assert len(rows) == 221
    originals = {}
    for number, row in enumerate(rows, 1):
        assert row.attrib['r'] == str(number)
        cells = list(row)
        assert [cell.attrib['r'] for cell in cells] == [f'{column}{number}' for column in 'ABCD']
        data = [cell.find('x:is/x:t', namespace) for cell in cells]
        if number == 1:
            assert [value.text for value in data] == ['单词', '英音', '美音', '释义']
            continue
        assert all(cell.attrib['t'] == 'inlineStr' for cell in cells[:3])
        if number == 2:
            assert cells[3].attrib['t'] == 'inlineStr' and data[3].text.strip()
        else:
            assert cells[3].attrib['t'] == 'n' and len(cells[3]) == 0
        originals[f'Sheet1!{number}'] = dict(zip(FIELDS, (v.text if v is not None else None for v in data), strict=True))
    assert len({raw['word'] for raw in originals.values()}) == len(originals)
    return originals


def dictionary_rows(path, terms):
    record = read(DICTIONARY)
    data = path.read_bytes()
    blob = hashlib.sha1(f'blob {len(data)}\0'.encode('ascii') + data).hexdigest()
    assert (len(data), blob) == (record['size'], record['gitBlobSha1'])
    with path.open(encoding='utf-8', newline='') as stream:
        rows = {row['word']: row for row in csv.DictReader(stream) if row['word'] in terms}
    assert set(terms) - rows.keys() == {'Internet'}
    assert all(row['definition'].strip() or row['translation'].strip() for row in rows.values())
    return rows, dict(commit=record['commit'], git_blob_sha1=blob, sha256=hashlib.sha256(data).hexdigest(),
                      url=record['url'], exact_heads=len(rows))


def prepare(previous, acquisition, dictionary, out):
    ledger, acquired = read(previous), read(acquisition)
    locked = source_record(ledger)
    input_row = source_record(acquired)
    source = Path(input_row['local'])
    source_sha = digest(source)
    assert acquired['commit'] == ledger['commit'] and input_row['status'] == 'verified'
    assert source_sha == locked['sha256'] == input_row['sha256']
    assert input_row['git_blob_sha1'] == locked['git_blob_sha1'] and locked['status'] == 'quarantined'
    edition = read(EDITION)
    assert edition['original_workbook_sha256'] == source_sha and edition['source_empty_gloss_cells'] == 219
    original = workbook_preimages(source)
    assert original['Sheet1!2']['word'] == 'moment'
    stage = Path(locked['output'])
    validate(stage, strict=False)
    prior = {row['location']: row for row in records(stage / 'report.jsonl')}
    assert prior['Sheet1!2']['status'] == 'accepted'
    missing = {location: raw for location, raw in original.items() if raw['meaning'] is None}
    editorial = read(GLOSSES)
    meanings, links = editorial['meanings'], editorial['additional_references']
    assert len(missing) == len(meanings) == 219 and set(meanings) == {row['word'] for row in missing.values()}
    assert links.keys() <= meanings.keys()
    lexicon_rows, dictionary_evidence = dictionary_rows(dictionary, meanings)
    decisions, witnesses = {}, {}
    for location, raw in missing.items():
        word = raw['word']
        prior_row = prior[location]
        assert raw == prior_row['raw']
        assert (prior_row['status'], prior_row['reason']) == ('quarantined', 'invalid_glosses')
        reference = links.get(word, dictionary_evidence['url'])
        assert word in lexicon_rows or word in links
        decisions[location] = dict(action='supplement_empty_gloss', before_sha256=sha(raw), column=4,
                                   meaning=meanings[word], reference=reference)
        witnesses[location] = dict(word=word, before_sha256=sha(raw),
                                   dictionary_row_sha256=sha(lexicon_rows[word]) if word in lexicon_rows else None,
                                   additional_reference=links.get(word))
    out.mkdir()
    profile = dict(path=SOURCE, sha256=source_sha, git_blob_sha1=locked['git_blob_sha1'],
                   review_status='table_rows_reviewed', table_profile=dict(sha256=source_sha, rows=decisions))
    write_json(out / PROFILE, dict(profiles=[profile]))
    write_json(out / 'row-witnesses.json', dict(source=SOURCE, source_sha256=source_sha, dictionary=dictionary_evidence,
                                            edition_witness_sha256=digest(EDITION), editorial_sha256=digest(GLOSSES),
                                            previous_ledger_sha256=digest(previous), rows=witnesses))
    print(f'{len(decisions)} source-empty rows prepared, {len(lexicon_rows)} exact ECDICT heads')


def verify_stages(prior_stage, stage, rerun_stage, decisions, witnesses):
    before = validate(prior_stage, strict=False)
    manifest = validate(stage)
    assert manifest == validate(rerun_stage)
    assert before['source'] == manifest['source'] and before['book'] == manifest['book']
    for name in ('manifest.json', 'entries.jsonl', 'items.jsonl', 'report.jsonl', 'identity_registry.json'):
        assert digest(stage / name) == digest(rerun_stage / name), name
    assert manifest['adapter_config']['table_profile']['rows'] == decisions
    assert manifest['counts'] == {'accepted': 220, 'excluded': 1}
    before_entries = list(records(prior_stage / 'entries.jsonl'))
    before_items = list(records(prior_stage / 'items.jsonl'))
    entries = list(records(stage / 'entries.jsonl'))
    items = list(records(stage / 'items.jsonl'))
    assert len(entries) == len(items) == 220 and len(before_entries) == len(before_items) == 1
    assert entries[0] == before_entries[0] and items[0] == before_items[0]
    before_registry = read(prior_stage / 'identity_registry.json')['identities']
    registry = read(stage / 'identity_registry.json')['identities']
    assert len(registry) == 220 and all(registry[key] == value for key, value in before_registry.items())
    before_report = list(records(prior_stage / 'report.jsonl'))
    report = list(records(stage / 'report.jsonl'))
    assert len(report) == len(before_report) == 221 and report[:2] == before_report[:2]
    row_records = []
    for old, new, entry, item in zip(before_report[2:], report[2:], entries[1:], items[1:], strict=True):
        location, raw = old['location'], old['raw']
        decision, witness = decisions[location], witnesses[location]
        assert raw['meaning'] is None and raw['word'] == witness['word']
        assert sha(raw) == decision['before_sha256'] == witness['before_sha256']
        assert new['location'] == location and new['raw'] == raw and new['table_review'] == decision
        assert (new['status'], new['reason']) == ('accepted', 'mapped')
        content = dict(language='en', lemma=raw['word'], extensions={'source': {key: raw[key] for key in FIELDS[1:3]}},
                       senses=[{'glosses': [{'language': 'zh', 'text': decision['meaning']}]}])
        assert entry == dict(content, entry_id=new['entry_id'], revision=sha(content))
        key = dumps(['lemma', 'en', raw['word']])
        assert entry['entry_id'] == registry[key] == uid('entry', manifest['source']['source_id'], key)
        assert new['item_id'] == item['item_id'] and new['entry_id'] == item['entry_id']
        assert item['item_id'] == uid('item', manifest['book']['book_id'], entry['entry_id'])
        assert old['ordinal'] == new['ordinal'] == item['ordinal']
        assert item['source_ref']['location'] == location
        row_records.append(dict(location=location, entry_id=entry['entry_id'], item_id=item['item_id'],
                                revision=entry['revision'], **witness))
    return manifest, row_records


def review(previous, current, rerun, prepared, out):
    prior, actual, retry = map(read, (previous, current, rerun))
    assert prior['commit'] == actual['commit'] == retry['commit']
    assert all(ledger['processed'] == ledger['expected'] == 967 for ledger in (prior, actual, retry))
    assert prior['status_counts'] == {'structure_complete': 966, 'quarantined': 1}
    assert actual['status_counts'] == retry['status_counts'] == {'structure_complete': 967}
    previous_row, result, repeated = map(source_record, (prior, actual, retry))
    for a, b, c in zip(prior['files'], actual['files'], retry['files'], strict=True):
        assert a['path'] == b['path'] == c['path']
        if a['path'] == SOURCE:
            continue
        assert b == c and {k: v for k, v in a.items() if k != 'inherited_from'} == {
            k: v for k, v in b.items() if k != 'inherited_from'}
    assert result['sha256'] == repeated['sha256'] == previous_row['sha256'] and result['source_unchanged'] is True
    assert result['previous_status'] == 'quarantined' and result['release_allowed'] is False
    profile_path, witness_path = prepared / PROFILE, prepared / 'row-witnesses.json'
    profile, = read(profile_path)['profiles']
    proof = read(witness_path)
    assert profile['path'] == proof['source'] == SOURCE
    assert proof['previous_ledger_sha256'] == digest(previous)
    assert proof['edition_witness_sha256'] == digest(EDITION) and proof['editorial_sha256'] == digest(GLOSSES)
    assert profile['sha256'] == proof['source_sha256'] == result['sha256']
    old_stage, stage, rerun_stage = (Path(row['output']) for row in (previous_row, result, repeated))
    manifest, rows = verify_stages(old_stage, stage, rerun_stage, profile['table_profile']['rows'], proof['rows'])
    out.mkdir()
    package = out / 'package'
    expected = dict(entries=220, items=220, release_allowed=False, verified=True)
    assert build(stage, package) == verify(package) == expected
    duplicate = out / 'package-rerun'
    assert build(rerun_stage, duplicate) == verify(duplicate) == expected
    assert {p.name: digest(p) for p in package.iterdir()} == {p.name: digest(p) for p in duplicate.iterdir()}
    write_json(out / 'proof.json', dict(format='wordbook.p3.word-it-supplement.v1', upstream_commit=actual['commit'],
        ledger_before=dict(sha256=digest(previous), status_counts=prior['status_counts']),
        ledger_after=dict(sha256=digest(current), status_counts=actual['status_counts'],
                          entries=sum(row['entries'] for row in actual['files']),
                          items=sum(row['items'] for row in actual['files'])),
        source=dict(path=SOURCE, sha256=result['sha256'], original_status=previous_row['status'],
                    original_empty_glosses=219, supplemental_entries=len(rows), original_edition_glosses_restored=0,
                    source_unchanged=True, book_id=manifest['book']['book_id'],
                    stage_manifest_sha256=digest(stage / 'manifest.json'),
                    package_manifest_sha256=digest(package / 'manifest.json')),
        dictionary=proof['dictionary'], edition_witness_sha256=proof['edition_witness_sha256'],
        editorial_sha256=proof['editorial_sha256'], row_witnesses_sha256=digest(witness_path),
        profile_sha256=digest(profile_path), rows=rows, reproducible_stages=True, reproducible_package=True,
        semantic_review='pending', release_allowed=False))
    print(f'{len(rows)} supplements verified, 220 entries and 220 items, 967 structured candidates')


def main():
    if not __debug__:
        raise RuntimeError('run review with Python assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    for name, options in [('prepare', ('acquisition', 'dictionary')), ('verify', ('current', 'rerun', 'prepared'))]:
        command = commands.add_parser(name)
        for option in ('previous', *options, 'out'):
            command.add_argument(f'--{option}', required=True, type=Path)
    args = parser.parse_args()
    if args.command == 'prepare':
        prepare(args.previous, args.acquisition, args.dictionary, args.out)
    else:
        review(args.previous, args.current, args.rerun, args.prepared, args.out)


if __name__ == '__main__':
    main()
