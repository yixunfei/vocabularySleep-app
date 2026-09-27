'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const test = require('node:test');

const { buildReport, canonicalizeEntry, parseArgs } = require('../profile_wordbook_canonical_mapping');

function withTempDirectory(run) {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'canonical-map-'));
  try {
    run(directory);
  } finally {
    fs.rmSync(directory, { recursive: true, force: true });
  }
}

test('canonical mapping deduplicates glosses and removes empty arrays', () => {
  const entry = canonicalizeEntry({
    word: 'learn',
    normalized_word: 'Learn',
    meaning: '学习',
    meanings_zh: ['学习', '掌握'],
    parts_of_speech: [{ pos: 'verb', zh: ['学习'] }, { pos: 'verb' }],
    examples: [],
    forms: ['learned'],
    synonyms: [],
  }, 0);
  assert.equal(entry.lemma.normalized, 'learn');
  assert.deepEqual(entry.glosses, [
    { lang: 'zh', text: '学习' },
    { lang: 'zh', text: '掌握' },
  ]);
  assert.deepEqual(entry.parts_of_speech, ['verb']);
  assert.deepEqual(entry.extra, { forms: ['learned'] });
  assert.equal(entry.extra.examples, undefined);
});

test('mapping report measures size, risks, missing values, and dropped fields', () => {
  withTempDirectory((directory) => {
    const input = path.join(directory, 'legacy.json');
    fs.writeFileSync(input, JSON.stringify({ metadata: { limit: 2 }, entries: [
      { word: 'one', normalized_word: 'one', meaning: '一', meanings_zh: ['一'], parts_of_speech: [], unused: 'x' },
      { word: '', normalized_word: '', meaning: '', examples: [], notes: { memory: 'm' } },
    ] }));
    const report = buildReport(input);
    assert.equal(report.source.entryCount, 2);
    assert.equal(report.candidate.entryCount, 2);
    assert.equal(report.candidate.missingLemmaText, 1);
    assert.equal(report.candidate.missingNormalizedWord, 1);
    assert.equal(report.candidate.missingGlosses, 1);
    assert.equal(report.droppedFieldCounts.unused, 1);
    assert.equal(report.droppedFieldCounts.notes, 1);
    assert.equal(report.droppedFieldCounts['<missing-gloss>'], 1);
    assert.equal(
      report.candidate.reductionBytes,
      report.source.bytes - report.candidate.bytes,
    );
    assert.equal(typeof report.candidate.reductionRatio, 'number');
  });
});

test('CLI parsing requires exactly one input and rejects unknown options', () => {
  assert.throws(() => parseArgs([]), /Exactly one/);
  assert.throws(() => parseArgs(['a.json', 'b.json']), /Exactly one/);
  assert.throws(() => parseArgs(['a.json', '--bad']), /Unknown option/);
});
