"""Build a deterministic real-word sample; never invent or duplicate entries."""
import argparse
import csv
import hashlib
import json
from pathlib import Path
import re


REPOSITORY = 'https://github.com/skywind3000/ECDICT'
WORD = re.compile(r"[A-Za-z]+(?:['-][A-Za-z]+)*")
FIELDS = {'word', 'translation', 'phonetic', 'definition', 'bnc', 'frq'}


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def frequency(row):
    ranks = [int(row[k]) for k in ('bnc', 'frq')
             if row.get(k, '').isascii() and row.get(k, '').isdecimal() and int(row[k]) > 0]
    return min(ranks) if ranks else 2**63 - 1


def select_rows(source, count):
    if count <= 0:
        raise ValueError('Sample count must be positive')
    candidates = {}
    stats = {'sourceRows': 0, 'ineligibleRows': 0, 'duplicateNormalizedRows': 0}
    with source.open(encoding='utf-8-sig', newline='') as stream:
        reader = csv.DictReader(stream, strict=True)
        if not reader.fieldnames or len(set(reader.fieldnames)) != len(reader.fieldnames) or not FIELDS.issubset(reader.fieldnames):
            raise ValueError('Unexpected CSV header')
        for index, row in enumerate(reader, 1):
            if None in row or any(v is None for v in row.values()):
                raise ValueError(f'Malformed CSV record {index}')
            stats['sourceRows'] += 1
            word = row['word']
            if not WORD.fullmatch(word) or not row['translation'].strip():
                stats['ineligibleRows'] += 1
                continue
            key = word.casefold()
            # Choose a real source row; prefer frequency then lowercase spelling.
            priority = (frequency(row), word != key, index)
            old = candidates.get(key)
            if old is not None:
                stats['duplicateNormalizedRows'] += 1
            if old is None or priority < old[0]:
                candidates[key] = (priority, index, row)
    stats['eligibleUniqueWords'] = len(candidates)
    if len(candidates) < count:
        raise ValueError(f'Only {len(candidates)} distinct real words; need {count}')
    ordered = sorted(candidates, key=lambda key: (
        candidates[key][0][0], hashlib.sha256(key.encode()).hexdigest(), key))[:count]
    return [(key, *candidates[key][1:]) for key in sorted(ordered)], stats


def build(source, source_metadata, license_path, output, count=50000):
    if output.exists():
        raise FileExistsError('Refusing to overwrite a wordbook')
    metadata = json.loads(source_metadata.read_text(encoding='utf-8-sig'))
    revision = metadata.get('commit', '')
    if metadata.get('repository') != REPOSITORY or not re.fullmatch(r'[0-9a-f]{40}', revision):
        raise ValueError('Expected pinned upstream provenance')
    selected, stats = select_rows(source, count)
    entries = []
    for normalized, index, row in selected:
        entries.append({
            'word': row['word'], 'normalized_word': normalized,
            'meaning': row['translation'].replace('\\n', '\n'),
            'definition': row['definition'].replace('\\n', '\n'),
            'pronunciations': [{'ipa': row['phonetic']}] if row['phonetic'] else [],
            'source': {'repository': REPOSITORY, 'commit': revision, 'csvRecord': index},
            'source_entry': row,
        })
    report = {
        **metadata, **stats, 'selectedCount': count, 'sourceBytes': source.stat().st_size,
        'sourceSha256': digest(source), 'licenseSha256': digest(license_path),
        'selection': 'ASCII English words with optional apostrophe/hyphen and nonempty translation; '
                     'casefold deduplication; ascending minimum positive BNC/FRQ rank, '
                     'then SHA256(normalized word); final alphabetical order',
        'syntheticEntries': 0, 'normalizedDuplicates': 0,
        'nonemptyFields': {field: sum(bool(row[field].strip()) for _, _, row in selected)
                           for field in selected[0][2]},
    }
    output.parent.mkdir(parents=True, exist_ok=True)
    # Exclusive creation avoids replacing an existing sample, including races.
    with output.open('x', encoding='utf-8', newline='\n') as stream:
        json.dump({'metadata': report, 'entries': entries}, stream, ensure_ascii=False, separators=(',', ':'))
        stream.write('\n')
    return {**report, 'output': str(output.resolve()), 'outputBytes': output.stat().st_size,
            'outputSha256': digest(output)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, required=True)
    parser.add_argument('--provenance', type=Path, required=True)
    parser.add_argument('--license', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    result = build(args.source, args.provenance, args.license, args.output)
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
