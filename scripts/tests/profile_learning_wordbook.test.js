'use strict';

const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const test = require('node:test');

const {
  buildReport,
  parseArgs,
  profileEntries,
  writeNewReport,
} = require('../profile_learning_wordbook');

function withTempDirectory(run) {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'wordbook-profile-'));
  try {
    run(directory);
  } finally {
    fs.rmSync(directory, { recursive: true, force: true });
  }
}

test('profile counts field presence, non-empty values, empty arrays, and normalized duplicates', () => {
  withTempDirectory((directory) => {
    const input = path.join(directory, 'sample.json');
    fs.writeFileSync(input, JSON.stringify({ entries: [
      { word: 'one', normalized_word: 'one', meaning: 'First', examples: [] },
      { word: 'two', normalized_word: 'one', meaning: ' ', examples: [{ text: 'two' }] },
      { word: 'three', normalized_word: '', meaning: null },
    ] }));

    const file = buildReport([input]).files[0];
    assert.equal(file.entryCount, 3);
    assert.deepEqual(file.fields.meaning, { present: 3, nonEmpty: 1 });
    assert.equal(file.arrayFields.examples.empty, 1);
    assert.deepEqual(file.normalizedWords, {
      entriesWithNormalizedWord: 2,
      uniqueNormalizedWords: 1,
      duplicateGroups: 1,
      duplicateEntriesBeyondFirst: 1,
      missingOrBlank: 1,
    });
    assert.equal(file.sha256, crypto.createHash('sha256').update(fs.readFileSync(input)).digest('hex'));
  });
});

test('CLI arguments reject missing output paths and duplicate inputs', () => {
  assert.throws(() => parseArgs(['--output']), /requires a new report file path/);
  assert.throws(() => parseArgs(['sample.json', path.resolve('sample.json')]), /must be unique/);
  assert.throws(() => parseArgs([]), /At least one/);
  assert.throws(() => parseArgs(['sample.json', '--unknown']), /Unknown option/);
  assert.throws(() => parseArgs(['sample.json', '--output', 'a', '--output', 'b']), /only be supplied once/);
});

test('report writer refuses to replace the source wordbook or any existing path', () => {
  withTempDirectory((directory) => {
    const input = path.join(directory, 'source.json');
    const existing = path.join(directory, 'existing.json');
    const originalInput = '{"entries":[]}';
    const originalOutput = 'preserve this report';
    fs.writeFileSync(input, originalInput);
    fs.writeFileSync(existing, originalOutput);

    assert.throws(() => writeNewReport(input, 'new report', [input]), /must not replace/);
    assert.throws(() => writeNewReport(existing, 'new report', [input]), /refusing to overwrite/);
    assert.equal(fs.readFileSync(input, 'utf8'), originalInput);
    assert.equal(fs.readFileSync(existing, 'utf8'), originalOutput);
  });
});

test('profile rejects entries that are not objects', () => {
  withTempDirectory((directory) => {
    const input = path.join(directory, 'invalid.json');
    fs.writeFileSync(input, '{"entries":[null]}');
    assert.throws(() => buildReport([input]), /entry 0 must be a JSON object/);
  });
});

test('field names cannot mutate object prototypes and zero/false are non-empty', () => {
  const entry = JSON.parse('{"__proto__":{},"constructor":0,"toString":false}');
  const fields = profileEntries([entry]).fields;
  assert.deepEqual(fields.__proto__, { present: 1, nonEmpty: 0 });
  assert.deepEqual(fields.constructor, { present: 1, nonEmpty: 1 });
  assert.deepEqual(fields.toString, { present: 1, nonEmpty: 1 });
  assert.equal(Object.prototype.present, undefined);
});

test('nested objects with only empty children are treated as empty', () => {
  const report = profileEntries([{ affix_hints: { prefixes: [], suffixes: [] } }, {
    affix_hints: { prefixes: ['un'], suffixes: [] },
  }]);
  assert.deepEqual(report.fields.affix_hints, { present: 2, nonEmpty: 1 });
});

test('wrong array types are distinct from missing fields and empty arrays', () => {
  const report = profileEntries([{}, { examples: null }, { examples: [] }, { examples: ['a'] }]);
  assert.deepEqual(report.arrayFields.examples, { present: 3, empty: 1, invalidType: 1, itemCount: 1 });
});

test('UTF-8 BOM and multibyte text keep the original byte count and hash', () => {
  withTempDirectory((directory) => {
    const input = path.join(directory, 'utf8.json');
    const bytes = Buffer.from('\uFEFF' + JSON.stringify([{ word: '词', meaning: '你好' }]));
    fs.writeFileSync(input, bytes);
    const file = buildReport([input]).files[0];
    assert.equal(file.bytes, bytes.length);
    assert.equal(file.sha256, crypto.createHash('sha256').update(bytes).digest('hex'));
    assert.equal(file.entryCount, 1);
    assert.equal(file.normalizedWords.missingOrBlank, 1);
  });
});

test('empty arrays are accepted while malformed roots and entries fail', () => {
  withTempDirectory((directory) => {
    const input = path.join(directory, 'shape.json');
    fs.writeFileSync(input, '[]');
    const file = buildReport([input]).files[0];
    assert.equal(file.entryCount, 0);
    assert.equal(file.averageEntryBytes, 0);
    for (const raw of ['null', '42', '{}', '{"entries":{}}', '{"entries":[[]]}', '{broken']) {
      fs.writeFileSync(input, raw);
      assert.throws(() => buildReport([input]));
    }
  });
});

test('CLI produces parseable multi-file output and preserves both source files', () => {
  withTempDirectory((directory) => {
    const inputs = ['one.json', 'two.json'].map((name) => path.join(directory, name));
    for (const input of inputs) fs.writeFileSync(input, '{"entries":[]}');
    const output = path.join(directory, 'reports', 'out.json');
    const cli = path.resolve(__dirname, '../profile_learning_wordbook.js');
    const result = spawnSync(process.execPath, [cli, ...inputs, '--output', output], { encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(JSON.parse(result.stdout).files.length, 2);
    assert.equal(fs.readFileSync(output, 'utf8'), result.stdout);
    const rejected = spawnSync(process.execPath, [cli, ...inputs, '--output', inputs[1]], { encoding: 'utf8' });
    assert.equal(rejected.status, 1);
    assert.match(rejected.stderr, /must not replace/);
    for (const input of inputs) assert.equal(fs.readFileSync(input, 'utf8'), '{"entries":[]}');
  });
});

test('exclusive report creation also rejects hard-link aliases to an input', () => {
  withTempDirectory((directory) => {
    const input = path.join(directory, 'source.json');
    const alias = path.join(directory, 'alias.json');
    fs.writeFileSync(input, '[]');
    fs.linkSync(input, alias);
    assert.throws(() => writeNewReport(alias, 'report', [input]), /refusing to overwrite/);
    assert.equal(fs.readFileSync(input, 'utf8'), '[]');
  });
});
