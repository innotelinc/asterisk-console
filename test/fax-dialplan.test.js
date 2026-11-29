/**
 * The fax feed: a DID that takes fax must produce a dialplan context that
 * receives with res_fax and posts the result to the console. Without this the
 * inbox has nothing to receive, which is exactly how it looked before.
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

process.env.DATA_DIR = mkdtempSync(join(tmpdir(), 'ac-faxdial-'));
const { ensureSchema, getDb, setSetting } = await import('../server/db.js');
const { generateConfigs } = await import('../server/asterisk.js');

ensureSchema();
const db = getDb();

function addDid(number, fax) {
  db.prepare(
    'INSERT INTO dids (number, description, carrier, country, enabled, fax_enabled, fax_destination) VALUES (?, ?, ?, ?, 1, ?, ?)'
  ).run(number, 'test', 'test', 'US', fax, 'https://example.test/fax');
}

test('a fax DID gets its own context, and from-trunk sends the number to it', () => {
  addDid('+1 (415) 555-0140', 1);
  addDid('+1 (415) 555-0141', 0);

  const config = generateConfigs();
  const ext = config.files.find((f) => f.name === 'extensions.conf').content;

  assert.match(ext, /\[fax-14155550140\]/);
  assert.match(ext, /ReceiveFAX\(\/var\/spool\/asterisk\/fax\/\$\{UNIQUEID\}\.tif\)/);
  // `c` is res_fax's caller-mode polling flag, not a gateway flag: ReceiveFAX
  // rejects it with "does not support polling" and aborts the fax.
  assert.doesNotMatch(ext, /ReceiveFAX\([^)]*,c\)/);
  assert.match(ext, /fax-post\.sh 14155550140/);
  // The number that does not take fax must not get a context.
  assert.doesNotMatch(ext, /\[fax-14155550141\]/);
  // Exact match, ahead of the route patterns.
  assert.match(ext, /exten => 14155550140,1,NoOp\(Fax DID 14155550140\)/);
  assert.match(ext, /same => n,Goto\(fax-14155550140,s,1\)/);
});

test('the post script targets the console and reads the token from a file', () => {
  setSetting('fax_inbound_token', 'tok_123');
  const config = generateConfigs();
  const script = config.files.find((f) => f.name === 'fax-post.sh');
  assert.ok(script, 'fax-post.sh should be generated when a fax DID exists');
  assert.match(script.content, /\/api\/fax\/inbound\?number=\$DID/);
  assert.match(script.content, /--data-binary "@\$FILE"/);
  assert.match(script.content, /cat \/etc\/asterisk\/fax-token/);
  const token = config.files.find((f) => f.name === 'fax-token');
  assert.equal(token?.content.trim(), 'tok_123');
});

test('no token is a warning, not a silently broken feed', () => {
  setSetting('fax_inbound_token', '');
  const config = generateConfigs();
  assert.ok(config.warnings.some((w) => /no fax inbound token/i.test(w)), config.warnings.join(' | '));
});
