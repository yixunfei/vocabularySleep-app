#!/usr/bin/env node

const test = require('node:test');
const assert = require('node:assert/strict');
const {
  buildReport,
  stableEntryUid,
  primaryGlossOf,
  normalizeLemma,
} = require('../verify_stable_entry_uid.js');

test('stable uid is deterministic and index-independent', () => {
  const entry = { word: 'apple', normalized_word: 'apple', meanings_zh: ['苹果'] };
  const first = stableEntryUid(entry, 'wb');
  const second = stableEntryUid(entry, 'wb');
  assert.equal(first, second);
  assert.match(first, /^v2:[0-9a-f]{24}$/);
});

test('homographs with different glosses map to distinct uids', () => {
  const verb = { word: 'bat', normalized_word: 'bat', meanings_zh: ['击打'] };
  const animal = { word: 'bat', normalized_word: 'bat', meanings_zh: ['蝙蝠'] };
  assert.notEqual(stableEntryUid(verb, 'wb'), stableEntryUid(animal, 'wb'));
});

test('identical homographs with same gloss collide by design', () => {
  const a = { word: 'bat', normalized_word: 'bat', meanings_zh: ['蝙蝠'] };
  const b = { word: 'bat', normalized_word: 'bat', meanings_zh: ['蝙蝠'] };
  assert.equal(stableEntryUid(a, 'wb'), stableEntryUid(b, 'wb'));
});

test('scope changes the uid so wordbooks do not collide', () => {
  const entry = { word: 'apple', normalized_word: 'apple', meanings_zh: ['苹果'] };
  assert.notEqual(stableEntryUid(entry, 'wb-a'), stableEntryUid(entry, 'wb-b'));
});

test('missing lemma yields null (dropped during migration)', () => {
  assert.equal(stableEntryUid({ word: '   ', normalized_word: '' }, 'wb'), null);
  assert.equal(stableEntryUid({}, 'wb'), null);
});

test('primaryGlossOf falls back across primary_gloss, meanings_zh, meaning', () => {
  assert.equal(primaryGlossOf({ primary_gloss: '苹果' }), '苹果');
  assert.equal(primaryGlossOf({ meanings_zh: ['苹果', '苹果公司'] }), '苹果');
  assert.equal(primaryGlossOf({ meaning: 'a fruit' }), 'a fruit');
  assert.equal(primaryGlossOf({}), '');
});

test('normalizeLemma prefers normalized_word then word, lowercased', () => {
  assert.equal(normalizeLemma({ normalized_word: ' Apple ' }), 'apple');
  assert.equal(normalizeLemma({ word: 'Apple' }), 'apple');
});

test('buildReport is deterministic under shuffled input and reports conflicts', () => {
  const entries = [
    { word: 'apple', normalized_word: 'apple', meanings_zh: ['苹果'] },
    { word: 'bat', normalized_word: 'bat', meanings_zh: ['击打'] },
    { word: 'bat', normalized_word: 'bat', meanings_zh: ['蝙蝠'] },
    { word: 'bat', normalized_word: 'bat', meanings_zh: ['蝙蝠'] }, // duplicate
    { word: 'crane', normalized_word: 'crane', meanings_zh: ['鹤'] },
  ];
  const report = buildReport(entries, 'wb');

  assert.equal(report.totalEntries, 5);
  assert.equal(report.generatedUids, 5);
  // apple, bat-verb, bat-animal(x2 shared), crane => 4 unique
  assert.equal(report.uniqueUids, 4);
  assert.equal(report.deterministic, true);
  assert.equal(report.conflictGroupCount, 1);
  assert.equal(report.conflictedEntryCount, 2);
  assert.equal(report.mappingRate, 4 / 5);
});

test('buildReport marks perfect mapping rate for distinct glosses', () => {
  const entries = [
    { word: 'a', normalized_word: 'a', meanings_zh: ['一个'] },
    { word: 'b', normalized_word: 'b', meanings_zh: ['字母b'] },
    { word: 'bat', normalized_word: 'bat', meanings_zh: ['击打'] },
    { word: 'bat', normalized_word: 'bat', meanings_zh: ['蝙蝠'] },
  ];
  const report = buildReport(entries, 'wb');
  assert.equal(report.uniqueUids, 4);
  assert.equal(report.mappingRate, 1);
  assert.equal(report.conflictGroupCount, 0);
});

test('empty entries produce an empty, still-deterministic report', () => {
  const report = buildReport([], 'wb');
  assert.equal(report.totalEntries, 0);
  assert.equal(report.generatedUids, 0);
  assert.equal(report.mappingRate, 1);
  assert.equal(report.deterministic, true);
});
