/**
 * The password reset command, as it actually behaves when it is run.
 *
 * `server/set-password.js` used to print "Password set" for a hash that did not
 * verify. What made that dangerous is that the operator only found out at the
 * next sign-in: the console answered 401 to the password that had just been
 * "set", and the audit log filled with login_failed rows for a credential that
 * was supposed to be fresh. So the command now reads the row back, verifies it
 * against the password it was given, and refuses — with exit code 1 — when they
 * disagree.
 *
 * These tests run the real command in a child process on a temp DATA_DIR, so
 * the exit status and the stream the operator reads are the assertions, not a
 * reimplementation of them. The failure is produced without editing the script:
 * a trigger corrupts the hash immediately after the command's own write, which
 * is what "the password changed on the way in" looks like from the database's
 * side. The command cannot tell the difference, and that is the point.
 */
import { after, test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { fileURLToPath } from 'node:url';
import { hashPassword, verifyPassword } from '../server/auth.js';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const script = join(root, 'server', 'set-password.js');
const OLD = 'the-old-password-123';
const NEW = 'the-new-password-456';
const dirs = [];

function tempDir() {
  const dir = mkdtempSync(join(tmpdir(), 'ac-setpw-'));
  dirs.push(dir);
  return dir;
}

after(() => {
  for (const dir of dirs) rmSync(dir, { recursive: true, force: true });
});

function run(dataDir, ...args) {
  const res = spawnSync(process.execPath, [script, ...args], {
    env: { ...process.env, DATA_DIR: dataDir },
    encoding: 'utf8'
  });
  return { status: res.status, stdout: res.stdout, stderr: res.stderr };
}

/** A database with the real schema and one account, created the way the server would. */
function seeded(dataDir, username = 'admin', password = OLD) {
  // The first run creates the schema and then refuses, because there is no user
  // yet. Letting the command do it keeps the table identical to production.
  const created = run(dataDir, username, password);
  assert.equal(created.status, 1, 'the first run must create the schema and fail on the missing user');
  assert.match(created.stderr, /No user 'admin'/);

  const db = new DatabaseSync(join(dataDir, 'console.db'));
  try {
    db.prepare('INSERT INTO users (username, password_hash) VALUES (?, ?)').run(username, hashPassword(password));
  } finally {
    db.close();
  }
  return dataDir;
}

function storedHash(dataDir, username = 'admin') {
  const db = new DatabaseSync(join(dataDir, 'console.db'));
  try {
    return db.prepare('SELECT password_hash FROM users WHERE username = ?').get(username).password_hash;
  } finally {
    db.close();
  }
}

test('a reset that verifies says so, stores the new password, and prints no password', () => {
  const dataDir = seeded(tempDir());

  const result = run(dataDir, 'admin', NEW);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /Password set and verified for 'admin'/);
  assert.ok(!result.stdout.includes(NEW) && !result.stderr.includes(NEW), 'the password must not be echoed');
  assert.ok(!result.stdout.includes(OLD) && !result.stderr.includes(OLD));

  const hash = storedHash(dataDir);
  assert.equal(verifyPassword(NEW, hash), true, 'the password typed is the one that now signs in');
  assert.equal(verifyPassword(OLD, hash), false);
});

test('a hash that does not verify exits 1, says why, and leaves the old password working', () => {
  const dataDir = seeded(tempDir());

  // Stands in for a shell that ate a quote: the write lands, then something else
  // is in the row by the time the command reads it back. One shot only, so the
  // restore that follows is itself a real write.
  const db = new DatabaseSync(join(dataDir, 'console.db'));
  try {
    db.exec(`
      CREATE TABLE redirect (used INTEGER NOT NULL);
      INSERT INTO redirect (used) VALUES (0);
      CREATE TRIGGER corrupt_the_first_write AFTER UPDATE ON users
      WHEN (SELECT used FROM redirect) = 0
      BEGIN
        UPDATE redirect SET used = 1;
        UPDATE users SET password_hash = 'scrypt$00$00' WHERE id = NEW.id;
      END;
    `);
  } finally {
    db.close();
  }

  const result = run(dataDir, 'admin', NEW);
  assert.equal(result.status, 1, 'a reset that cannot be proven must not report success');
  assert.match(result.stderr, /Refusing: the hash written for 'admin' does not verify against the password given/);
  assert.match(result.stderr, /previous password is back in place/);
  assert.doesNotMatch(result.stdout, /Password set and verified/, 'nothing may claim success');
  assert.ok(!result.stderr.includes(NEW), 'the password must not be echoed even when it fails');

  const hash = storedHash(dataDir);
  assert.equal(verifyPassword(OLD, hash), true, 'the operator is not locked out of the account');
  assert.equal(verifyPassword(NEW, hash), false, 'and the password that failed is not quietly stored');
});

test('an account with no previous hash refuses without pretending to restore one', () => {
  const dataDir = seeded(tempDir());

  const db = new DatabaseSync(join(dataDir, 'console.db'));
  try {
    // The NULL comes first: with the trigger already in place, clearing the hash
    // would fire it and spend its single shot before the command ever ran.
    db.exec("UPDATE users SET password_hash = NULL WHERE username = 'admin'");
    db.exec(`
      CREATE TABLE redirect (used INTEGER NOT NULL);
      INSERT INTO redirect (used) VALUES (0);
      CREATE TRIGGER corrupt_the_first_write AFTER UPDATE ON users
      WHEN (SELECT used FROM redirect) = 0
      BEGIN
        UPDATE redirect SET used = 1;
        UPDATE users SET password_hash = 'scrypt$00$00' WHERE id = NEW.id;
      END;
    `);
  } finally {
    db.close();
  }

  const result = run(dataDir, 'admin', NEW);
  assert.equal(result.status, 1);
  assert.match(result.stderr, /there was no previous password to restore/);
  assert.equal(storedHash(dataDir), 'scrypt$00$00', 'nothing is invented to restore');
});
