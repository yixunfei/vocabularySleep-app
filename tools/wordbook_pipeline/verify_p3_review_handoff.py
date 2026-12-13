"""Bind a reviewed P3 checkpoint to the preceding main-workspace preflight."""

import argparse
import json
import subprocess
from collections import defaultdict
from hashlib import sha256
from pathlib import Path

from compare_pdf_sources import ledger_rows, verified_records
from inventory import digest
from prepare_accented_placeholders import normalize, read, write


ROOT = Path(__file__).resolve().parents[2]
LAST_REVIEW = 'docs/wordbooks/p3/gre_side_20261123_reviewed.json'
PLACEHOLDER = [{'language': 'zh', 'text': '无'}]


def queued(path):
    result = {}
    with path.open(encoding='utf-8') as source:
        for line in source:
            row = json.loads(line)['candidate']
            key = row['path'], row['entry_id'], row['location'], row['item_id']
            assert key not in result
            result[key] = row
    return result


def counts(rows):
    return dict(rows=len(rows), entries=len({key[:2] for key in rows}),
                sources=len({key[0] for key in rows}))


def compare_witnesses(handoff, index, summary, removed, initial_queue):
    assert summary['review_sha256'] == [row['sha256'] for row in index]
    assert [row['order'] for row in index] == list(range(1, len(index) + 1))
    covered = set()
    for row in index:
        witness = handoff/'轻量模型接续'/row['target']
        assert digest(witness) == row['sha256'] and witness.stat().st_size == row['bytes']
        review = read(witness)
        if isinstance(review, dict):
            assert review['queue_sha256'] == initial_queue
            changes = review['rows']
        else:
            changes = [change for change in review if change.get('before') == '无']
        for change in changes:
            key = (change.get('path', change.get('source_path')), change['entry_id'],
                   change['location'], change.get('item_id'))
            if key in removed:
                assert key not in covered
                original = removed[key]
                assert change['source_sha256'] == original['source_sha256']
                assert change['before_revision'] == original['revision']
                assert normalize(change['lemma']) == original['word']
                covered.add(key)
    assert covered == removed.keys()


def glosses(entry):
    return [gloss for sense in entry['senses'] for gloss in sense['glosses']]


def verify_stages(handoff, export, before, after, removed):
    exported = {row['source_path']: row for row in export['books']}
    assert before.keys() == after.keys() == exported.keys() and len(exported) == len(export['books'])
    changed = defaultdict(set)
    for (path, entry, _, _), row in removed.items():
        assert row['source_sha256'] == after[path]['sha256']
        assert row['git_blob_sha1'] == after[path]['git_blob_sha1']
        changed[path].add(entry)
    assert changed.keys() == {path for path in before if before[path]['output'] != after[path]['output']}
    items_hash = sha256()
    fields = ('sha256', 'git_blob_sha1', 'entries', 'items', 'status', 'release_allowed', 'semantic_review')
    for path in sorted(before):
        old, new, row = before[path], after[path], exported[path]
        assert all(old[key] == new[key] for key in fields)
        assert (new['status'], new['release_allowed'], new['semantic_review']) == ('structure_complete', False, 'pending')
        assert (row['source_sha256'], row['source_git_blob'], row['entries'], row['items']) == (
            new['sha256'], new['git_blob_sha1'], new['entries'], new['items'])
        previous, current = Path(old['output']), handoff/row['book_dir']
        prior_manifest, current_manifest = (read(root/'manifest.json') for root in (previous, current))
        for manifest in (prior_manifest, current_manifest):
            assert manifest['source']['source_id'] == 'lilinji/English:' + path
            assert (manifest['source']['sha256'], manifest['entries'], manifest['items']) == (
                row['source_sha256'], row['entries'], row['items'])
            assert manifest['release_allowed'] is False
        old_items, new_items = (digest(root/'items.jsonl') for root in (previous, current))
        assert old_items == new_items, path
        items_hash.update((json.dumps([path, new_items], ensure_ascii=False)+'\n').encode())
        if path in changed:
            left, right = ({entry['entry_id']: entry for entry in verified_records(root, manifest, 'entries.jsonl')}
                           for root, manifest in ((previous, prior_manifest), (current, current_manifest)))
            assert left.keys() == right.keys() and len(left) == row['entries']
            assert changed[path] == {key for key in left if left[key] != right[key]}, path
            for key in changed[path]:
                assert glosses(left[key]) == PLACEHOLDER and glosses(right[key]) not in ([], PLACEHOLDER)
                for field in ('entry_id', 'lemma', 'language'):
                    assert left[key][field] == right[key][field]
        else:
            assert digest(previous/'entries.jsonl') == digest(current/'entries.jsonl'), path
    return items_hash.hexdigest()


def verify(handoff, baseline, state=None):
    files = handoff/'证据与计划'
    continuation = handoff/'轻量模型接续'
    status = read(state or continuation/'当前状态.json')
    latest = status['baseline']
    assert status['new_work_completed'] == []
    assert status['pending_draft']['source_status'].startswith('prepared_for_independent_audit')
    assert latest['release_allowed'] is False
    ledger, queue, summary, export = (handoff/latest[key]['path'] for key in (
        'governance', 'queue', 'latest_remaining_summary', 'export_manifest'))
    for key, path in zip(('governance', 'queue', 'latest_remaining_summary', 'export_manifest'),
                         (ledger, queue, summary, export), strict=True):
        assert digest(path) == latest[key]['sha256']
    assert ledger.parent == queue.parent == files
    old_ledger, old_queue = baseline/'first/governance.json', baseline/'remaining-first/queue.jsonl'
    previous_p7 = read(ROOT/'docs/wordbooks/release_review/preflight-p5-selection-process.json')
    assert digest(old_ledger) == previous_p7['structured_evidence_sha256']
    assert digest(old_queue) == read(old_queue.with_name('summary.json'))['witness_queue_sha256']
    lock = read(ROOT/'docs/wordbooks/p0_p2/upstream.lock.json')
    before, after = ({row['path']: row for row in ledger_rows(read(path), lock, 'structured')}
                     for path in (old_ledger, ledger))
    first, last = map(queued, (old_queue, queue))
    assert last.keys() < first.keys() and all(first[key] == value for key, value in last.items())
    removed = {key: first[key] for key in first.keys()-last.keys()}
    summary = read(summary)
    assert latest['upstream_commit'] == lock['commit'] == summary['upstream_commit']
    assert (summary['current_ledger_sha256'], summary['witness_queue_sha256']) == (digest(ledger), digest(queue))
    remaining = counts(last)
    assert remaining == {key: summary[f'pending_{key}'] for key in remaining}
    index_path = handoff/latest['witness_index']
    witness_index = read(index_path)
    assert witness_index['governance_sha256'] == digest(ledger)
    assert witness_index['latest_queue_sha256'] == digest(queue)
    compare_witnesses(handoff, witness_index['witnesses'], summary, removed, summary['prior_queue_sha256'])
    edit_commit = subprocess.check_output(['git', 'rev-parse', latest['worktree_last_verified_head']], cwd=ROOT).decode().strip()
    raw_review = subprocess.check_output(['git', 'show', f'{edit_commit}:{LAST_REVIEW}'], cwd=ROOT)
    review = json.loads(raw_review)
    assert review['ledger_after']['sha256'] == digest(ledger) and review['remaining_single_wu'] == remaining
    assert review['semantic_review'] == 'pending' and review['release_allowed'] is False
    assert review['reproducible_packages'] is review['reproducible_stages'] is True
    exported = read(export)
    assert (exported['ledger_sha256'], exported['queue_sha256'], exported['release_allowed']) == (
        digest(ledger), digest(queue), False)
    ordered_hash = verify_stages(handoff, exported, before, after, removed)
    return dict(format='wordbook.p3.review-handoff.v1', upstream_commit=lock['commit'],
                independent_commit=edit_commit, independent_report_sha256=sha256(raw_review).hexdigest(),
                ledger_before={'sha256': digest(old_ledger)}, ledger_after=review['ledger_after'],
                previous_queue_sha256=digest(old_queue), current_queue_sha256=digest(queue),
                witness_index_sha256=digest(index_path), witnesses=len(witness_index['witnesses']),
                previous_pending=counts(first), remaining_single_wu=remaining, removed=counts(removed),
                ordered_items_inventory_sha256=ordered_hash, draft_applied=False,
                semantic_review='pending', release_allowed=False)


def main():
    if not __debug__:
        raise RuntimeError('Run handoff verification with assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('handoff', 'baseline', 'out'):
        parser.add_argument(f'--{key}', required=True, type=Path)
    parser.add_argument('--state', type=Path, help='frozen historical copy of 当前状态.json')
    args = parser.parse_args()
    result = verify(args.handoff, args.baseline, args.state)
    write(args.out, result)
    print(result['removed'], result['remaining_single_wu'])


if __name__ == '__main__':
    main()
