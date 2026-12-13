"""Prepare the same-source native capacity fixture from the 32-book ledger."""

import argparse
import json
import shutil
from pathlib import Path

from inventory import digest
from package import build
from pipeline import new_dir, write_json


def prepare(ledger_path, expected_digest, output, *, compact_sqlite=False):
    if digest(ledger_path) != expected_digest:
        raise ValueError('governance ledger digest mismatch')
    governance = json.loads(ledger_path.read_bytes())
    books = governance['books']
    if not len(books) == governance['expected'] == governance['processed'] == 32:
        raise ValueError('expected the complete 32-book governance ledger')
    if len({book['book'] for book in books}) != len(books):
        raise ValueError('duplicate names in governance ledger')

    target = new_dir(output)
    sources = target / 's'
    packages = target / 'p'
    sources.mkdir()
    packages.mkdir()
    rows = []
    book_ids = set()
    for slot, book in enumerate(books, 1):
        original = Path(book['source'])
        source, source_hash = original, book['sha256']
        reviewed = book.get('reviewed_source')
        stage = Path(book['output'])
        stage_manifest = json.loads((stage / 'manifest.json').read_bytes())
        identity = stage_manifest['book']['book_id']
        if reviewed is not None:
            source, source_hash = Path(reviewed['path']), reviewed['sha256']
            review = stage_manifest['source']['metadata']['metadata']['local_source_review']
            if (reviewed['original_sha256'] != book['sha256'] or
                    review != {k: v for k, v in reviewed.items() if k not in ('path', 'sha256', 'row_review_path')} or
                    digest(Path(reviewed['row_review_path'])) != review['row_review_sha256']):
                raise ValueError(f'unexpected reviewed provenance for {original.name}')
        if (source.name != book['book'] or original.name != book['book'] or
                digest(original) != book['sha256'] or digest(source) != source_hash or
                stage_manifest['source']['sha256'] != source_hash or
                stage_manifest['entries'] != book['entries'] or
                stage_manifest['complete'] is not book['complete_structure'] or
                not book['source_unchanged'] or book['release_allowed'] or
                stage_manifest['release_allowed'] or identity in book_ids):
            raise ValueError(f'unexpected governance record for {source.name}')
        book_ids.add(identity)
        row = dict(name=source.stem, bookId=identity, sourceSha256=source_hash,
                   items=stage_manifest['items'], entries=book['entries'],
                   glossLanguage=stage_manifest['book']['gloss_language'])
        if book['complete_structure']:
            raw = sources / f'{slot:02}.json'
            shutil.copyfile(source, raw)
            if digest(raw) != source_hash:
                raise ValueError(f'source changed during copy of {source.name}')
            package = packages / f'{slot:02}'
            result = build(stage, package, compact_sqlite=compact_sqlite)
            if result != dict(verified=True, entries=row['entries'], items=row['items'],
                              release_allowed=False):
                raise ValueError(f'unexpected build result for {source.name}')
            manifest = package / 'manifest.json'
            row.update(source=raw.relative_to(target).as_posix(),
                       package=package.relative_to(target).as_posix(),
                       packageSha256=digest(manifest),
                       packageBytes=sum(path.stat().st_size for path in package.iterdir()))
        else:
            row['holdReasons'] = book['reasons']
        rows.append(row)
        print(json.dumps({'slot': slot, **row}, ensure_ascii=False), flush=True)

    if digest(ledger_path) != expected_digest:
        raise ValueError('governance ledger changed during preparation')
    write_json(target / 'fixture.json', dict(format='wordbook.local-capacity.v1',
               releaseAllowed=False, governanceSha256=expected_digest, books=rows))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--governance', required=True, type=Path)
    parser.add_argument('--sha256', required=True)
    parser.add_argument('--out', required=True, type=Path)
    parser.add_argument('--compact-sqlite', action='store_true', help='Use 32 KiB SQLite pages')
    args = parser.parse_args()
    prepare(args.governance, args.sha256, args.out, compact_sqlite=args.compact_sqlite)


if __name__ == '__main__':
    main()
