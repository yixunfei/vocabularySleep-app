const assert = require('node:assert/strict');
const { existsSync, readFileSync, realpathSync, writeFileSync } = require('node:fs');
const { isAbsolute, join, relative, sep } = require('node:path');
const { DatabaseSync } = require('node:sqlite');
const { pathToFileURL } = require('node:url');

function ownedPath(root, name) {
  assert.equal(isAbsolute(name), false);
  const file = realpathSync(join(root, name));
  const fromRoot = relative(root, file);
  assert(fromRoot && fromRoot !== '..' && !fromRoot.startsWith(`..${sep}`));
  assert.equal(isAbsolute(fromRoot), false);
  return file;
}

function assertClosed(file) {
  for (const suffix of ['-wal', '-shm', '-journal']) {
    assert(!existsSync(file + suffix), `Unexpected SQLite sidecar ${file}${suffix}`);
  }
}

function indexPages(file) {
  assertClosed(file);
  const uri = pathToFileURL(file);
  uri.searchParams.set('immutable', '1');
  const database = new DatabaseSync(uri.href, { readOnly: true });
  try {
    const index = database.prepare(`
      SELECT count(distinct pages.name) AS indexes, sum(pages.pgsize) AS bytes
      FROM dbstat AS pages
      JOIN sqlite_schema AS schema ON schema.name = pages.name
      WHERE schema.type = 'index'
    `).get();
    assert(index.indexes > 0 && index.bytes > 0);
    return index;
  } finally {
    database.close();
    assertClosed(file);
  }
}

const [, , input, output, ...rest] = process.argv;
assert(input && output && !rest.length, 'Pass the verified run folder and a new report path');
const run = realpathSync(input);
const result = {};
for (const model of ['legacy', 'canonical']) {
  const root = ownedPath(run, model);
  const report = JSON.parse(readFileSync(ownedPath(root, 'local-capacity-reopen.json'), 'utf8'));
  assert.equal(report.mode, model);
  assert.equal(report.phase, 'reopen');
  assert(!report.failure);
  result[model] = {
    live: indexPages(ownedPath(root, join('support', 'vocabulary.db'))),
    backup: indexPages(ownedPath(root, report.backup.database)),
  };
}
writeFileSync(output, JSON.stringify(result, null, 2) + '\n', { flag: 'wx' });
console.log(JSON.stringify(result));
