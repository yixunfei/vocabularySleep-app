#!/usr/bin/env node

/**
 * Build a read-only structural profile for one or more wordbook JSON files.
 * Usage:
 *   node scripts/profile_learning_wordbook.js assets/en_zh_15000_wordbook.json
 *   node scripts/profile_learning_wordbook.js --output build/wordbook-profile.json <file>...
 */
const fs = require('fs');
const crypto = require('crypto');
const path = require('path');

const ARRAY_FIELDS = [
  'meanings_zh',
  'parts_of_speech',
  'pronunciations',
  'forms',
  'examples',
  'synonyms',
  'antonyms',
  'related',
  'derived',
  'phrases',
  'similar_words',
];

function parseArgs(argv) {
  const files = [];
  let output;
  for (let index = 0; index < argv.length; index += 1) {
    if (argv[index] === '--output') {
      if (output !== undefined) throw new Error('--output may only be supplied once.');
      output = argv[index + 1];
      if (!output || output.startsWith('--')) {
        throw new Error('--output requires a new report file path.');
      }
      index += 1;
    } else if (argv[index].startsWith('--')) {
      throw new Error(`Unknown option: ${argv[index]}`);
    } else {
      files.push(argv[index]);
    }
  }
  if (files.length === 0) {
    throw new Error('At least one wordbook JSON path is required.');
  }
  if (new Set(files.map((file) => path.resolve(file))).size !== files.length) {
    throw new Error('Input wordbook paths must be unique.');
  }
  return { files, output };
}

function validateEntry(entry, index, filePath) {
  if (!entry || typeof entry !== 'object' || Array.isArray(entry)) {
    throw new Error(`${filePath}: entry ${index} must be a JSON object.`);
  }
}

function readEntries(filePath) {
  const raw = fs.readFileSync(filePath);
  const parsed = JSON.parse(raw.toString('utf8').replace(/^\uFEFF/, ''));
  if (!parsed || typeof parsed !== 'object') {
    throw new Error(`${filePath}: expected a JSON object or entries array.`);
  }
  const entries = Array.isArray(parsed) ? parsed : parsed.entries;
  if (!Array.isArray(entries)) {
    throw new Error(`${filePath}: expected a top-level entries array.`);
  }
  entries.forEach((entry, index) => validateEntry(entry, index, filePath));
  return { raw, parsed, entries };
}

function isNonEmpty(value) {
  if (value === null || value === undefined) return false;
  if (typeof value === 'string') return value.trim().length > 0;
  if (Array.isArray(value)) return value.length > 0;
  if (typeof value === 'object') return Object.values(value).some(isNonEmpty);
  return true;
}

function profileEntries(entries) {
  const fields = Object.create(null);
  for (const entry of entries) {
    for (const key of Object.keys(entry)) {
      const field = fields[key] || (fields[key] = { present: 0, nonEmpty: 0 });
      field.present += 1;
      if (isNonEmpty(entry[key])) field.nonEmpty += 1;
    }
  }
  const sortedFields = Object.fromEntries(Object.entries(fields).sort((left, right) =>
    right[1].present - left[1].present));
  return {
    fields: sortedFields,
    arrayFields: countArrayStates(entries),
    normalizedWords: countNormalizedDuplicates(entries),
  };
}

function countArrayStates(entries) {
  const result = {};
  for (const field of ARRAY_FIELDS) {
    let present = 0;
    let empty = 0;
    let itemCount = 0;
    let invalidType = 0;
    for (const entry of entries) {
      if (!Object.prototype.hasOwnProperty.call(entry, field)) continue;
      present += 1;
      if (Array.isArray(entry[field])) {
        itemCount += entry[field].length;
        if (entry[field].length === 0) empty += 1;
      } else {
        invalidType += 1;
      }
    }
    result[field] = { present, empty, invalidType, itemCount };
  }
  return result;
}

function countNormalizedDuplicates(entries) {
  const groups = new Map();
  for (const entry of entries) {
    const value = typeof entry.normalized_word === 'string'
      ? entry.normalized_word.trim()
      : '';
    if (!value) continue;
    groups.set(value, (groups.get(value) || 0) + 1);
  }
  const duplicateGroups = [...groups.values()].filter((count) => count > 1);
  return {
    entriesWithNormalizedWord: [...groups.values()].reduce((sum, count) => sum + count, 0),
    uniqueNormalizedWords: groups.size,
    duplicateGroups: duplicateGroups.length,
    duplicateEntriesBeyondFirst: duplicateGroups.reduce((sum, count) => sum + count - 1, 0),
  };
}

function profileFile(filePath) {
  const absolutePath = path.resolve(filePath);
  const { raw, parsed, entries } = readEntries(absolutePath);
  const entryProfile = profileEntries(entries);
  const normalizedValueCount = entryProfile.normalizedWords.entriesWithNormalizedWord;
  return {
    path: filePath,
    bytes: raw.length,
    sha256: crypto.createHash('sha256').update(raw).digest('hex'),
    metadataKeys: parsed.metadata && typeof parsed.metadata === 'object'
      ? Object.keys(parsed.metadata).sort()
      : [],
    entryCount: entries.length,
    averageEntryBytes: entries.length === 0 ? 0 : Math.round(entries.reduce(
      (sum, entry) => sum + Buffer.byteLength(JSON.stringify(entry)), 0) / entries.length),
    fields: entryProfile.fields,
    arrayFields: entryProfile.arrayFields,
    normalizedWords: {
      ...entryProfile.normalizedWords,
      missingOrBlank: entries.length - normalizedValueCount,
    },
  };
}

function buildReport(files) {
  return {
    reportVersion: 1,
    nodeVersion: process.version,
    generatedAt: new Date().toISOString(),
    scope: 'read-only structural wordbook profile',
    files: files.map(profileFile),
  };
}

function writeNewReport(output, serialized, inputFiles) {
  const targetPath = path.resolve(output);
  const normalizedInputs = inputFiles.map((file) => path.resolve(file).toLowerCase());
  if (normalizedInputs.includes(targetPath.toLowerCase())) {
    throw new Error('Report output must not replace an input wordbook.');
  }
  fs.mkdirSync(path.dirname(targetPath), { recursive: true });
  try {
    fs.writeFileSync(targetPath, serialized, { encoding: 'utf8', flag: 'wx' });
  } catch (error) {
    if (error && error.code === 'EEXIST') {
      throw new Error(`Report output already exists; refusing to overwrite: ${output}`);
    }
    throw error;
  }
}

function main(argv = process.argv.slice(2)) {
  const { files, output } = parseArgs(argv);
  const serialized = `${JSON.stringify(buildReport(files), null, 2)}\n`;
  if (output) writeNewReport(output, serialized, files);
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

module.exports = { buildReport, parseArgs, profileEntries, profileFile, writeNewReport };
