import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// The database lives under DATA_DIR, so this suite gets its own empty one.
process.env.DATA_DIR = mkdtempSync(join(tmpdir(), 'fax-send-'));

const { ensureSchema, getDb, setSetting } = await import('../server/db.js');
const { composeFaxPdf, sendOutboundFax, resendOutboundFax, defaultFromNumber } = await import(
  '../server/fax-send.js'
);

ensureSchema();

test('the ported engine renders a cover sheet as a PDF', () => {
  const { pdf, pages } = composeFaxPdf({
    from: '15550199',
    to: '+1 555 010 0100',
    recipientName: 'Ada',
    subject: 'Signed NDA',
    note: 'Attached please find the countersigned pages.'
  });
  assert.equal(pdf.slice(0, 4).toString('latin1'), '%PDF');
  assert.ok(pdf.length > 800, `unexpectedly small PDF: ${pdf.length} bytes`);
  assert.ok(pages >= 1);
});

test('a number too short to be a fax number is refused', () => {
  assert.throws(() => composeFaxPdf({ to: '12' }), /at least 7 digits/);
});

test('the sender falls back to a fax-enabled DID, then to the configured number', () => {
  const db = getDb();
  db.prepare(
    "INSERT INTO dids (number, description, enabled, fax_enabled) VALUES ('15550142', 'Fax line', 1, 1)"
  ).run();
  assert.equal(defaultFromNumber(''), '15550142');
  setSetting('fax_from_number', '15550143');
  assert.equal(defaultFromNumber(''), '15550143');
  assert.equal(defaultFromNumber('+1 555 0199'), '15550199');
});

test('a send stores an outbound row with its document and records the simulator', async () => {
  const result = await sendOutboundFax({
    to: '+1 555 010 0100',
    from: '15550199',
    subject: 'Hello',
    note: 'Body'
  });
  assert.equal(result.fax.direction, 'outbound');
  assert.equal(result.fax.status, 'delivered');
  assert.equal(result.provider, 'simulator');
  assert.match(result.outcome.detail, /Simulated/);
  const row = getDb().prepare('SELECT * FROM faxes WHERE id = ?').get(result.fax.id);
  assert.ok(String(row.document).length > 500, 'the PDF should be stored with the row');
  assert.equal(Buffer.from(row.document, 'base64').slice(0, 4).toString('latin1'), '%PDF');
});

test('a resend needs an outbound row', async () => {
  const db = getDb();
  const info = db
    .prepare(
      "INSERT INTO faxes (direction, did, from_number, pages, status, document) VALUES ('inbound', '15550142', '15550199', 1, 'delivered', '')"
    )
    .run();
  await assert.rejects(resendOutboundFax(Number(info.lastInsertRowid)), /Only an outbound fax/);
});
