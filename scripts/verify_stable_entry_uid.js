#!/usr/bin/env node

/**
 * Verify the stable entry_uid generation algorithm (PLAN_472/ADR_473):
 *   normalized_lemma + wordbook_scope + primary_gloss -> content hash
 *
 * Unlike PLAN_455's candidate UID (normalized|word|index), this algorithm is
 * index-independent: the same entry produces the same uid regardless of its
 * position, which is required for user-progress remapping across migrations.
 *
 * Read-only: never rewrites the source wordbook. Report goes to a NEW file.
 * Usage:
 *   node scripts/verify_stable_entry_uid.js input.json [--scope WORDBOOK]
 *   node scripts/verify_stable_entry_uid.js input.json --output report.json
 */
const crypto = require('crypto');
const fs = require('fs');

function text(value) {
  return typeof value === 'string' ? value.trim() : '';
}

function readWordbook(filePath) {
  const raw = fs.readFileSync(filePath);
  const parsed = JSON.parse(raw.toString('utf8').replace(/^﻿/, ''));
  const entries = Array.isArray(parsed) ? parsed : parsed.entries;
  if (!Array.isArray(entries)) {
    throw new Error(`${filePath}: expected a top-level entries array.`);
  }
  entries.forEach((entry, index) => {
    if (!entry || typeof entry !== 'object' || Array.isArray(entry)) {
      throw new Error(`${filePath}: entry ${index} must be a JSON object.`);
    }
  });
  return { raw, entries };
}

function primaryGlossOf(entry) {
  const direct = text(entry.primary_gloss) || text(entry.primaryGloss);
  if (direct) return direct;
  const fromMeanings = Array.isArray(entry.meanings_zh)
    ? entry.meanings_zh.map(text).find(Boolean)
    : '';
  if (fromMeanings) return fromMeanings;
  return text(entry.meaning);
}

function normalizeLemma(entry) {
  const normalized = text(entry.normalized_word) || text(entry.word);
  return normalized.toLowerCase();
}

/**
 * Stable, index-independent uid. Returns null when the entry has no usable
 * lemma (such entries are dropped during migration and reported separately).
 */
function stableEntryUid(entry, scope) {
  const lemma = normalizeLemma(entry);
  if (!lemma) return null;
  const gloss = primaryGlossOf(entry);
  // primary_gloss disambiguates homographs (same lemma, different meaning)
  // without resorting to a positional index.
  const source = `${lemma}|${scope}|${gloss}`;
  return `v2:${crypto.createHash('sha256').update(source).digest('hex').slice(0, 24)}`;
}

/** PLAN_455 candidate uid (index-dependent) for divergence comparison. */
function candidateEntryUid(entry, index) {
  const normalized = normalizeLemma(entry);
  const word = text(entry.word);
  const source = `${normalized}|${word}|${index}`;
  return `legacy:${crypto.createHash('sha256').update(source).digest('hex').slice(0, 24)}`;
}

function buildReport(entries, scope) {
  const uidByIndex = entries.map((entry) => stableEntryUid(entry, scope));
  const candidateByIndex = entries.map((entry, index) =>
    candidateEntryUid(entry, index));

  // Determinism: shuffling the input must not change the multiset of uids.
  const shuffled = entries
    .map((entry, index) => ({ entry, index }))
    .sort((a, b) => b.index - a.index)
    .map(({ entry }) => stableEntryUid(entry, scope));
  const sortedOriginal = [...uidByIndex].sort();
  const sortedShuffled = [...shuffled].sort();
  const deterministic =
    JSON.stringify(sortedOriginal) === JSON.stringify(sortedShuffled);

  const validUids = uidByIndex.filter(Boolean);
  const uidCounts = new Map();
  for (const uid of validUids) {
    uidCounts.set(uid, (uidCounts.get(uid) || 0) + 1);
  }
  const conflictGroups = [...uidCounts.entries()]
    .filter(([, count]) => count > 1)
    .map(([uid, count]) => {
      const members = [];
      uidByIndex.forEach((candidate, index) => {
        if (candidate === uid) {
          members.push({
            index,
            word: text(entries[index].word),
            primary_gloss: primaryGlossOf(entries[index]),
          });
        }
      });
      return { uid, count, members };
    })
    .sort((a, b) => b.count - a.count);

  const noGloss = entries.filter((entry) => !primaryGlossOf(entry)).length;
  const noLemma = uidByIndex.filter((uid) => uid === null).length;
  const divergence = uidByIndex.filter(
    (uid, index) => uid !== null && candidateByIndex[index] !== uid,
  ).length;

  const uniqueCount = new Set(validUids).size;
  const mappingRate = validUids.length === 0
    ? 1
    : uniqueCount / validUids.length;

  return {
    scope,
    totalEntries: entries.length,
    generatedUids: validUids.length,
    uniqueUids: uniqueCount,
    mappingRate: Number(mappingRate.toFixed(6)),
    deterministic,
    conflictGroupCount: conflictGroups.length,
    conflictedEntryCount: conflictGroups.reduce(
      (sum, group) => sum + group.count, 0),
    missingPrimaryGloss: noGloss,
    missingLemmaDropped: noLemma,
    divergentFromCandidateUid: divergence,
    conflictGroups: conflictGroups.slice(0, 25),
    notes: [
      'stable uid = sha256(normalized_lemma|scope|primary_gloss) truncated to 24 hex chars.',
      'index-independent: identical entries map identically regardless of position.',
      'mappingRate = uniqueUids / generatedUids; 1.0 means every entry maps to a distinct uid.',
      'this is an offline algorithm check, not a migration; no user data was rewritten.',
    ],
  };
}

function parseArgs(argv) {
  let input;
  let output;
  let scope = 'wordbook';
  for (let index = 0; index < argv.length; index += 1) {
    const argument = argv[index];
    if (argument === '--output') {
      output = argv[index + 1];
      index += 1;
    } else if (argument === '--scope') {
      scope = argv[index + 1];
      index += 1;
    } else if (argument.startsWith('--')) {
      throw new Error(`Unknown option: ${argument}`);
    } else if (input === undefined) {
      input = argument;
    } else {
      throw new Error('Exactly one wordbook JSON path is required.');
    }
  }
  if (!input) throw new Error('A wordbook JSON path is required.');
  if (output && fs.existsSync(output)) {
    throw new Error(`Refusing to overwrite existing report: ${output}`);
  }
  return { input, output, scope };
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  const { raw, entries } = readWordbook(args.input);
  const report = buildReport(entries, args.scope || 'wordbook');
  report.sourceSha256 = crypto.createHash('sha256').update(raw).digest('hex');
  const serialized = `${JSON.stringify(report, null, 2)}\n`;
  if (args.output) {
    fs.writeFileSync(args.output, serialized);
    console.log(`wrote ${args.output}`);
  } else {
    process.stdout.write(serialized);
  }
}

if (require.main === module) {
  main();
}

module.exports = { buildReport, stableEntryUid, primaryGlossOf, normalizeLemma };
