/**
 * The mirror, twice at once.
 *
 * The console mirrors the platform's lines on a timer, at boot and after every
 * write-through. Those passes used to be able to overlap: the boot pass and a
 * manual one both read a line as absent, both inserted it, and the loser died on
 * "SQLite constraint failed" — extensions are UNIQUE on `extension`, trunks on
 * `name`. The database is a temp file of this test's own; the console's /data
 * database must never be opened by a test run.
 *
 * The last case runs the passes in two processes, because that is what a manual
 * `docker exec` beside the boot pass is: two writers on one database file.
 *
 *   npm test
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const dir = mkdtempSync(join(tmpdir(), 'mirror-race-'));
process.env.DATA_DIR = dir;
process.env.DB_PATH = join(dir, 'console.db');
process.env.PLATFORM_URL = 'http://127.0.0.1:9';
process.env.PLATFORM_KEY = 'tl_test_mirror_key';

// Imported after the path is set, because db.js reads it once, at load.
const { ensureSchema, getDb } = await import('../server/db.js');
const { mirror } = await import('../server/platform-link.js');

ensureSchema();
const db = getDb();

const LINES = {
  live: true,
  at: '2026-12-06T00:00:00Z',
  extensions: [
    { id: 'ext_a', extension: '101', displayName: 'Reception', email: 'desk@example.test', voicemail: true, enabled: true, registered: true },
    { id: 'ext_b', extension: '102', displayName: 'Shop', voicemail: false, enabled: true, registered: false },
  ],
  trunks: [
    { id: 'trk_a', name: 'voip_ms', host: 'atlanta.voip.ms', port: 5060, username: '123456_sub', register: false, context: 'from-trunk', codecs: 'ulaw,alaw', enabled: true },
  ],
};

/**
 * A stand-in platform that answers `/api/lines`. `barrier` holds every reply
 * until that many requests are in flight, so several callers reach the database
 * at the same instant instead of one after the other.
 */
async function stub({ delayMs = 0, barrier = 0 } = {}) {
  let inFlight = 0;
  let peak = 0;
  const held = [];

  const server = createServer((req, res) => {
    if (req.url !== '/api/lines') {
      res.writeHead(404, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: { message: 'not found' } }));
      return;
    }
    inFlight += 1;
    peak = Math.max(peak, inFlight);
    const answer = () => {
      inFlight -= 1;
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify(LINES));
    };
    if (barrier) {
      held.push(answer);
      if (held.length === barrier) setTimeout(() => held.splice(0).forEach((send) => send()), delayMs);
    } else {
      setTimeout(answer, delayMs);
    }
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  return {
    url: `http://127.0.0.1:${server.address().port}`,
    peak: () => peak,
    close: () => new Promise((resolve) => server.close(resolve)),
  };
}

const count = (table) => Number(db.prepare(`SELECT COUNT(*) AS c FROM ${table}`).get().c);

test.after(() => {
  db.close();
  rmSync(dir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec('DELETE FROM extensions; DELETE FROM trunks;');
});

test('two passes at once are queued, not overlapped', async (t) => {
  const platform = await stub({ delayMs: 40 });
  t.after(() => platform.close());
  process.env.PLATFORM_URL = platform.url;

  const [first, second, third] = await Promise.all([mirror(), mirror(), mirror()]);

  assert.equal(platform.peak(), 1, 'only one pass may be talking to the platform');
  for (const result of [first, second, third]) assert.equal(result.extensions, 2);
  assert.equal(count('extensions'), 2, 'one row per line, not one per pass');
  assert.equal(count('trunks'), 1);
});

test('a second pass updates the same rows and keeps the local secret', async (t) => {
  const platform = await stub();
  t.after(() => platform.close());
  process.env.PLATFORM_URL = platform.url;

  await mirror();
  db.prepare("UPDATE extensions SET secret = 'handset-secret' WHERE extension = 101").run();
  await mirror();

  assert.equal(count('extensions'), 2, 'the second pass rewrote the rows it found');
  assert.equal(
    db.prepare('SELECT secret FROM extensions WHERE extension = 101').get().secret,
    'handset-secret',
    'the platform never sends a secret, so a pass must not blank it'
  );
  assert.equal(count('trunks'), 1);
});

test('a line removed on the platform leaves this database', async (t) => {
  const platform = await stub();
  t.after(() => platform.close());
  process.env.PLATFORM_URL = platform.url;

  await mirror();
  db.prepare("INSERT INTO extensions (extension, name, platform_id) VALUES (199, 'Seeded', 'ext_gone')").run();

  await mirror();

  assert.equal(count('extensions'), 2);
  assert.equal(db.prepare('SELECT COUNT(*) AS c FROM extensions WHERE extension = 199').get().c, 0);
});

/** One mirror pass in its own process, as a manual run beside the boot pass is. */
function mirrorInChild(url) {
  return new Promise((resolve, reject) => {
    const child = spawn(process.execPath, ['test/fixtures/mirror-once.js'], {
      cwd: process.cwd(),
      env: { ...process.env, DATA_DIR: dir, DB_PATH: join(dir, 'console.db'), PLATFORM_URL: url, PLATFORM_KEY: 'tl_test_child_key' },
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    let output = '';
    child.stdout.on('data', (chunk) => (output += chunk));
    child.stderr.on('data', (chunk) => (output += chunk));
    child.on('error', reject);
    child.on('exit', (code) => (code === 0 ? resolve(output) : reject(new Error(`child exited ${code}: ${output}`))));
  });
}

test('two processes mirroring the same database both finish', async (t) => {
  const platform = await stub({ barrier: 2 });
  t.after(() => platform.close());

  // Both children are held at the same barrier, so both run their inserts at
  // the same moment — the boot pass and the manual pass that collided.
  const outputs = await Promise.all([mirrorInChild(platform.url), mirrorInChild(platform.url)]);

  for (const output of outputs) assert.match(output, /"extensions":2/);
  // Whoever went second adopted the rows the first had committed.
  assert.equal(db.prepare('SELECT COUNT(*) AS c FROM extensions').get().c, 2);
  assert.equal(db.prepare('SELECT COUNT(*) AS c FROM trunks').get().c, 1);
});
