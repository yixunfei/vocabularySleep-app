"""Apply an audited gloss-only revision to a pinned offline directory."""

import argparse
import collections
import json
from contextlib import closing
from pathlib import Path
from shutil import copytree
import sqlite3

from inventory import digest
from pipeline import new_dir, write_json
from verify_local_directory import inventory, owned, read


def content_rows(database):
    return database.execute('''
        SELECT b.item_id,b.entry_id,b.ordinal,e.lemma,e.revision,e.detail
        FROM book_items b JOIN entries e USING(entry_id) ORDER BY b.ordinal,b.item_id
    ''')


def glosses(detail):
    return [gloss for sense in json.loads(detail)['senses'] for gloss in sense['glosses']]


def verify_book(old_package, new_package, book, witnesses, terms):
    pending = {row['item_id']: row for row in witnesses}
    assert len(pending) == len(witnesses)
    cases = []
    with closing(sqlite3.connect((old_package/'content.sqlite').as_uri()+'?mode=ro&immutable=1', uri=True)) as old:
        with closing(sqlite3.connect((new_package/'content.sqlite').as_uri()+'?mode=ro&immutable=1', uri=True)) as new:
            for position, (before, after) in enumerate(zip(content_rows(old), content_rows(new), strict=True)):
                if before[0] not in pending:
                    assert before == after, (book['path'], position)
                    continue
                witness = pending.pop(before[0])
                item, entry, ordinal, lemma, previous_revision, old_detail = before
                assert (item, entry, lemma, previous_revision) == (
                    witness['item_id'], witness['entry_id'], witness['lemma'], witness['before_revision'])
                assert before[:4] == after[:4] and previous_revision != after[4]
                assert glosses(old_detail) == [{'language': 'zh', 'text': '无'}]
                meaning = terms[lemma][0]
                assert glosses(after[5]) == [{'language': 'zh', 'text': meaning}]
                cases.append(dict(bookId=book['bookId'], position=position, ordinal=ordinal, itemId=item,
                                  entryId=entry, lemma=lemma, previousRevision=previous_revision,
                                  revision=after[4], meaning=meaning))
    assert not pending and len(cases) == len(witnesses)
    return cases


def refresh(args):
    baseline, packages, original_scope = inventory(args.catalog, args.sha256)
    review, witnesses, governance = map(read, (args.review, args.witnesses, args.governance))
    assert review['format'] == 'wordbook.p3.collocation-placeholder-review.v1'
    assert review['release_allowed'] is False and review['reproducible_packages'] is True
    assert digest(args.witnesses) == review['row_witnesses_sha256']
    assert baseline['governanceSha256'] == witnesses['prior_ledger_sha256'] == review['ledger_before']['sha256']
    assert digest(args.governance) == review['ledger_after']['sha256']
    assert governance['commit'] == review['upstream_commit'] and original_scope['packages'] == 967
    sources = {source['path']: source for source in governance['files']}
    inspected = {source['source_path']: source for source in review['sources']}
    assert len(inspected) == len(review['sources']) and len(sources) == len(packages)
    bound = collections.defaultdict(list)
    for witness in witnesses['rows']:
        bound[witness['path']].append(witness)
    assert inspected.keys() == bound.keys() <= sources.keys()
    chosen = set(args.probe_book)
    assert len(chosen) == len(args.probe_book)
    target = new_dir(args.out)
    changes = []
    for book in baseline['books']:
        name, book_id = book['path'], book['bookId']
        source = sources[name]
        stage = Path(source['output'])/'manifest.json'
        assert source['status'] == 'structure_complete' and source['source_unchanged'] is True
        assert source['release_allowed'] is False and source['sha256'] == book['sourceSha256']
        stage_hash = digest(stage)
        _, folder = packages[book_id]
        expected = inspected.get(name)
        base_hash = book['packageSha256']
        if expected is None:
            assert book['stageManifestSha256'] == stage_hash
            copytree(folder, target/book['package'])
            continue
        assert expected['source_sha256'] == source['sha256'] and expected['stage_manifest_sha256'] == stage_hash
        replacement = owned(args.packages, source['git_blob_sha1'])
        manifest_hash = digest(owned(replacement, 'manifest.json'))
        assert manifest_hash == expected['package_manifest_sha256'] != base_hash
        cases = verify_book(folder, replacement, book, bound[name], review['terms'])
        book.update(stageManifestSha256=stage_hash, packageSha256=manifest_hash,
                    packageBytes=sum(path.stat().st_size for path in replacement.iterdir()))
        copytree(replacement, target/book['package'])
        changes.extend(cases)
    assert len(changes) == review['reviewed_row_count']
    assert len({(row['bookId'],row['entryId']) for row in changes}) == review['revised_entry_count']
    probes = [case for case in changes if case['bookId'] in chosen]
    assert {row['bookId'] for row in probes} == chosen
    baseline.update(governanceSha256=review['ledger_after']['sha256'], reviewedGlosses=probes)
    catalog = target/'catalog.json'
    write_json(catalog, baseline)
    sha256 = digest(catalog)
    _, _, scope = inventory(catalog, sha256)
    assert scope['packagedItems'] == original_scope['packagedItems'] == review['ledger_after']['items']
    proof = dict(format='wordbook.p6.directory-collocation-refresh.v1', fixtureSha256=sha256,
                 previousFixtureSha256=args.sha256, previousGovernanceSha256=review['ledger_before']['sha256'],
                 governanceSha256=baseline['governanceSha256'], p3EvidenceSha256=digest(args.review),
                 changedPackages=len(inspected), unchangedPackages=len(packages)-len(inspected),
                 reviewedEntries=review['revised_entry_count'], reviewedItems=len(changes), reviewedGlosses=probes,
                 scope=scope, realUserMigrationAllowed=False, releaseAllowed=False)
    write_json(target/'refresh.json', proof)
    print(json.dumps(scope))


def main():
    if not __debug__:
        raise RuntimeError('run verification with Python assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    for parameter in ('catalog', 'review', 'witnesses', 'governance', 'packages', 'out'):
        parser.add_argument('--'+parameter, type=Path, required=True)
    parser.add_argument('--sha256', required=True)
    parser.add_argument('--probe-book', action='append', required=True)
    args = parser.parse_args()
    args.catalog = args.catalog.resolve(strict=True)
    args.packages = args.packages.resolve(strict=True)
    refresh(args)


if __name__ == '__main__':
    main()
