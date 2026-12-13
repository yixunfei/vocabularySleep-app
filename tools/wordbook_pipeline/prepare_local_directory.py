"""Prepare the pinned local catalog with sampled or complete eligible packages."""

import argparse
import json
from collections import Counter
from pathlib import Path, PurePosixPath

from inventory import digest
from package import build
from pipeline import new_dir, write_json


def read(path):
    return json.loads(path.read_bytes())


def directory_row(row, source, manifest):
    book = manifest['book']
    complete = row['structureComplete']
    if (row['releaseAllowed'] is not False or source['release_allowed'] is not False or
            manifest['release_allowed'] is not False or not source['source_unchanged'] or
            source['sha256'] != row['sourceSha256'] or manifest['source']['sha256'] != row['sourceSha256'] or
            manifest['complete'] is not complete or (source['status'] == 'structure_complete') is not complete or
            (book['book_id'], manifest['entries'], manifest['items']) != (row['bookId'], row['entries'], row['items'])):
        raise ValueError(f"inconsistent catalog entry: {row['path']}")
    path = PurePosixPath(row['path'])
    return dict(row, name=path.stem, category=list(path.parts[:-1]),
                sourceLanguage=book['source_language'], glossLanguage=book['gloss_language'])


def prepare(governance, governance_sha, index, index_sha, output, *, all_packages=False):
    if digest(governance) != governance_sha or digest(index) != index_sha:
        raise ValueError('pinned governance or input index digest mismatch')
    ledger = read(governance)
    sources = {row['path']: row for row in ledger['files']}
    rows = [json.loads(line) for line in index.read_text(encoding='utf-8').splitlines()]
    if (not len(sources) == len(ledger['files']) == ledger['expected'] == ledger['processed'] == len(rows) == 967 or
            sources.keys() != {row['path'] for row in rows} or len({row['bookId'] for row in rows}) != len(rows)):
        raise ValueError('expected 967 distinct book identities and matching source paths')

    catalog = []
    for row in rows:
        source = sources[row['path']]
        manifest = Path(source['output']) / 'manifest.json'
        if digest(manifest) != row['stageManifestSha256']:
            raise ValueError(f"stage digest mismatch: {row['path']}")
        catalog.append(directory_row(row, source, read(manifest)))
    eligible = [row for row in catalog if row['structureComplete']]
    statuses = Counter(row['status'] for row in sources.values())
    if ('structure_complete' not in statuses or statuses != ledger['status_counts']
            or statuses.keys() - {'structure_complete', 'quarantined'}
            or len(eligible) != statuses['structure_complete']):
        raise ValueError('catalog structure counts do not match the governance ledger')

    target = new_dir(output)
    selected = sorted(eligible, key=lambda row: (-row['items'], row['path']))
    if not all_packages:
        selected = selected[:2]
    for number, row in enumerate(selected, 1):
        package = target / f'p{number}'
        stage = Path(sources[row['path']]['output'])
        expected = dict(verified=True, entries=row['entries'], items=row['items'], release_allowed=False)
        if build(stage, package) != expected:
            raise ValueError(f"unexpected build result: {row['path']}")
        row.update(package=package.name, packageSha256=digest(package/'manifest.json'),
                   packageBytes=sum(path.stat().st_size for path in package.iterdir()))

    catalog_path = target / 'catalog.json'
    write_json(catalog_path, dict(format='wordbook.local-directory-fixture.v1', releaseAllowed=False,
                                  governanceSha256=governance_sha, books=catalog))
    categories = Counter(row['category'][0] for row in catalog)
    proof = dict(sources=len(catalog), structureComplete=len(eligible), held=len(catalog)-len(eligible),
                 categoryCounts=dict(categories), catalogSha256=digest(catalog_path),
                 catalogBytes=catalog_path.stat().st_size, governanceSha256=governance_sha,
                 sourceIndexSha256=index_sha, selectedPackages=selected, releaseAllowed=False)
    write_json(target / 'proof.json', proof)
    print(json.dumps(proof, ensure_ascii=False))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--governance', type=Path, required=True)
    parser.add_argument('--governance-sha256', required=True)
    parser.add_argument('--index', type=Path, required=True)
    parser.add_argument('--index-sha256', required=True)
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--all-packages', action='store_true',
                        help='Build every structurally complete book for offline use')
    args = parser.parse_args()
    prepare(args.governance, args.governance_sha256, args.index, args.index_sha256,
            args.out, all_packages=args.all_packages)


if __name__ == '__main__':
    main()
