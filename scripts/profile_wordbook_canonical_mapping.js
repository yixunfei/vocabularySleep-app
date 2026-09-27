#!/usr/bin/env node

/**
 * Produce a read-only canonical mapping report for legacy flat wordbooks.
 * This is a migration planning tool: it never rewrites the source file.
 * Usage:
 *   node scripts/profile_wordbook_canonical_mapping.js input.json
 *   node scripts/profile_wordbook_canonical_mapping.js input.json --output report.json
 */
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');

const ARRAY_FIELDS = [
  'forms',
  'examples',
  'synonyms',
  'antonyms',
  'related',
  'derived',
  'phrases',
  'similar_words',
];

const RETAINED_ENTRY_FIELDS = [
  'pronunciations',
  'examples',
  'forms',
  'affix_hints',
  'synonyms',
  'antonyms',
  'related',
  'derived',
  'phrases',
  'similar_words',
  'frequency_rank',
];

function parseArgs(argv) {
  const files = [];
  let output;
  for (let index = 0; index < argv.length; index += 1) {
    const argument = argv[index];
    if (argument === '--output') {
      if (output !== undefined) throw new Error('--output may only be supplied once.');
      output = argv[index + 1];
      if (!output || output.startsWith('--')) {
        throw new Error('--output requires a new report file path.');
      }
      index += 1;
    } else if (argument.startsWith('--')) {
      throw new Error(`Unknown option: ${argument}`);
    } else {
      files.push(argument);
    }
  }
  if (files.length !== 1) {
    throw new Error('Exactly one legacy wordbook JSON path is required.');
  }
  return { input: files[0], output };
}

function readWordbook(filePath) {
  const raw = fs.readFileSync(filePath);
  const parsed = JSON.parse(raw.toString('utf8').replace(/^\uFEFF/, ''));
  const entries = Array.isArray(parsed) ? parsed : parsed.entries;
  if (!Array.isArray(entries)) {
    throw new Error(`${filePath}: expected a top-level entries array.`);
  }
  entries.forEach((entry, index) => {
    if (!entry || typeof entry !== 'object' || Array.isArray(entry)) {
      throw new Error(`${filePath}: entry ${index} must be a JSON object.`);
    }
  });
  return { raw, parsed, entries };
}

function text(value) {
  return typeof value === 'string' ? value.trim() : '';
}

function nonEmpty(value) {
  if (value === null || value === undefined) return false;
  if (typeof value === 'string') return text(value).length > 0;
  if (Array.isArray(value)) return value.some(nonEmpty);
  if (typeof value === 'object') return Object.values(value).some(nonEmpty);
  return true;
}

function uniqueStrings(values) {
  return [...new Set(values.map(text).filter(Boolean))];
}

function glossesFor(entry) {
  const glosses = [];
  const add = (value) => {
    if (Array.isArray(value)) value.forEach(add);
    else if (text(value)) glosses.push({ lang: 'zh', text: text(value) });
  };
  add(entry.meanings_zh);
  if (glosses.length === 0) add(entry.meaning);
  const seen = new Set();
  return glosses.filter((gloss) => {
    const key = `${gloss.lang}|${gloss.text}`;
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

function deriveEntryUid(entry, index) {
  const normalized = text(entry.normalized_word).toLowerCase();
  const word = text(entry.word);
  const source = `${normalized}|${word}|${index}`;
  return `legacy:${crypto.createHash('sha256').update(source).digest('hex').slice(0, 24)}`;
}

function canonicalizeEntry(entry, index) {
  const canonical = {
    entry_uid: deriveEntryUid(entry, index),
    lemma: {
      text: text(entry.word),
      normalized: text(entry.normalized_word).toLowerCase(),
      language: 'en',
    },
    glosses: glossesFor(entry),
    parts_of_speech: uniqueStrings((Array.isArray(entry.parts_of_speech)
      ? entry.parts_of_speech
      : []).map((item) =>
      typeof item === 'object' ? item.pos : item)),
  };
  const retained = {};
  for (const field of RETAINED_ENTRY_FIELDS) {
    if (!nonEmpty(entry[field])) continue;
    if (Array.isArray(entry[field])) {
      const values = entry[field].filter(nonEmpty);
      if (values.length > 0) retained[field] = values;
    } else {
      retained[field] = entry[field];
    }
  }
  if (Object.keys(retained).length > 0) canonical.extra = retained;
  return canonical;
}

function countDroppedFields(entries, canonicalEntries) {
  const dropped = Object.create(null);
  for (let index = 0; index < entries.length; index += 1) {
    const source = entries[index];
    const canonical = canonicalEntries[index];
    for (const key of Object.keys(source)) {
      const retained = key === 'word' || key === 'normalized_word' ||
        key === 'meaning' || key === 'meanings_zh' || key === 'parts_of_speech' ||
        RETAINED_ENTRY_FIELDS.includes(key);
      if (!retained) dropped[key] = (dropped[key] || 0) + 1;
    }
    if (canonical.glosses.length === 0) {
      dropped['<missing-gloss>'] = (dropped['<missing-gloss>'] || 0) + 1;
    }
  }
  return Object.fromEntries(Object.entries(dropped).sort((left, right) => right[1] - left[1]));
}

function duplicateUidGroups(entries) {
  const counts = new Map();
  entries.forEach((entry) => counts.set(entry.entry_uid, (counts.get(entry.entry_uid) || 0) + 1));
  return [...counts.values()].filter((count) => count > 1).length;
}

function arrayState(entries) {
  const result = {};
  for (const field of ARRAY_FIELDS) {
    result[field] = {
      sourcePresent: entries.filter((entry) => Object.hasOwn(entry, field)).length,
      sourceEmpty: entries.filter((entry) => Array.isArray(entry[field]) && entry[field].length === 0).length,
      mappedNonEmpty: entries.filter((entry) => nonEmpty(entry[field])).length,
    };
  }
  return result;
}

function buildReport(inputPath) {
  const absolutePath = path.resolve(inputPath);
  const { raw, parsed, entries } = readWordbook(absolutePath);
  const canonicalEntries = entries.map(canonicalizeEntry);
  const sourceText = raw.toString('utf8');
  const canonicalText = JSON.stringify({ schema_version: 'wordbook.v2-draft', entries: canonicalEntries });
  return {
    reportVersion: 1,
    scope: 'read-only canonical mapping estimate; no data migration performed',
    source: {
      path: inputPath,
      bytes: raw.length,
      sha256: crypto.createHash('sha256').update(raw).digest('hex'),
      entryCount: entries.length,
      metadataKeys: parsed.metadata && typeof parsed.metadata === 'object'
        ? Object.keys(parsed.metadata).sort()
        : [],
    },
    candidate: {
      schemaVersion: 'wordbook.v2-draft',
      bytes: Buffer.byteLength(canonicalText),
      reductionBytes: raw.length - Buffer.byteLength(canonicalText),
      reductionRatio: raw.length === 0 ? 0 : Number((1 - Buffer.byteLength(canonicalText) / raw.length).toFixed(4)),
      entryCount: canonicalEntries.length,
      missingLemmaText: canonicalEntries.filter((entry) => !entry.lemma.text).length,
      missingNormalizedWord: canonicalEntries.filter((entry) => !entry.lemma.normalized).length,
      missingGlosses: canonicalEntries.filter((entry) => entry.glosses.length === 0).length,
      duplicateCandidateUidGroups: duplicateUidGroups(canonicalEntries),
    },
    arrays: arrayState(entries),
    droppedFieldCounts: countDroppedFields(entries, canonicalEntries),
    retainedFields: ['entry_uid', 'lemma', 'glosses', 'parts_of_speech', 'extra'],
    risks: [
      'entry_uid is a deterministic candidate only; it is not a proven user-progress mapping key.',
      'v2-draft bytes exclude book metadata and database columns; do not use as a migration size promise.',
      'No field is deleted by this report; all source and database data remain unchanged.',
    ],
  };
}

function writeNewReport(output, serialized, inputPath) {
  const target = path.resolve(output);
  if (target.toLowerCase() === path.resolve(inputPath).toLowerCase()) {
    throw new Error('Report output must not replace the source wordbook.');
  }
  fs.mkdirSync(path.dirname(target), { recursive: true });
  try {
    fs.writeFileSync(target, serialized, { encoding: 'utf8', flag: 'wx' });
  } catch (error) {
    if (error && error.code === 'EEXIST') {
      throw new Error(`Report output already exists; refusing to overwrite: ${output}`);
    }
    throw error;
  }
}

function main(argv = process.argv.slice(2)) {
  const { input, output } = parseArgs(argv);
  const serialized = `${JSON.stringify(buildReport(input), null, 2)}\n`;
  if (output) writeNewReport(output, serialized, input);
  process.stdout.write(serialized);
}

if (require.main === module) {
  try {
    main();
  } catch (error) {
    console.error(error instanceof Error ? error.message : error);
    process.exitCode = 1;
  }
}

module.exports = { buildReport, canonicalizeEntry, parseArgs };
