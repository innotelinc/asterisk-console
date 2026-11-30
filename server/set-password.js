/**
 * Set a user's password from the command line.
 *
 *   node server/set-password.js admin 'the new password'
 *   docker exec <container> node server/set-password.js admin 'the new password'
 *
 * There is no HTTP route for changing a password without the current one, on
 * purpose: an unauthenticated reset endpoint is an account takeover. This runs on
 * the host that holds the database instead, hashes with the same scrypt routine
 * the login uses, and refuses to print the password anywhere.
 *
 * It also proves the hash it just wrote: the row is read back and checked with
 * verifyPassword() against the password as typed. A password that changed on the
 * way here — a shell that ate a quote, a copy that carried a newline — hashes to
 * a string nobody knows, and without that check the command printed "Password
 * set" while every sign-in returned 401. The previous hash is put back on a
 * mismatch, because an account nobody can enter is worse than a failed command.
 */
import { getDb, ensureSchema } from './db.js';
import { hashPassword, verifyPassword } from './auth.js';

const [username, password] = process.argv.slice(2);

if (!username || !password) {
  console.error("Usage: node server/set-password.js <username> '<new password>'");
  process.exit(2);
}
if (password.length < 12) {
  console.error('Refusing: use at least 12 characters.');
  process.exit(2);
}

ensureSchema();
const db = getDb();
const user = db.prepare('SELECT id, username FROM users WHERE username = ?').get(username);
if (!user) {
  const admins = db.prepare('SELECT username FROM users').all().map((row) => row.username);
  console.error(`No user '${username}'. Existing: ${admins.join(', ') || '(none)'}`);
  process.exit(1);
}

const previous = db.prepare('SELECT password_hash FROM users WHERE id = ?').get(user.id)?.password_hash ?? null;
db.prepare("UPDATE users SET password_hash = ?, updated_at = datetime('now') WHERE id = ?").run(hashPassword(password), user.id);

// Read the row back and prove the password that was typed is the one that now
// signs in. The hash is not trusted because it was just written: the point is
// that the database agrees with the caller, and a wrong hash is exactly the
// silent failure this command used to have.
const stored = db.prepare('SELECT password_hash FROM users WHERE id = ?').get(user.id);
if (!stored || !verifyPassword(password, stored.password_hash)) {
  if (previous) {
    db.prepare('UPDATE users SET password_hash = ? WHERE id = ?').run(previous, user.id);
    console.error(`Refusing: the hash written for '${user.username}' does not verify against the password given. The previous password is back in place.`);
  } else {
    console.error(`Refusing: the hash written for '${user.username}' does not verify against the password given, and there was no previous password to restore.`);
  }
  console.error('Nothing was changed. Check the quoting of the argument — a space or a newline inside the password is the usual cause — and run it again.');
  process.exit(1);
}

// Sessions are signed with the server secret, not the password, so existing
// sessions stay valid; say so rather than implying they were revoked.
console.log(`Password set and verified for '${user.username}'. Existing sessions stay signed in until they expire.`);
