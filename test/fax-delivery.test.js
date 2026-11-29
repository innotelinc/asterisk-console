/**
 * Fax delivery: the inbox row is written first, then the DID's destination
 * decides what happens. Exercised against a real HTTP listener and a real SMTP
 * listener on loopback, so the transports are tested rather than reviewed.
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import net from 'node:net';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

process.env.DATA_DIR = mkdtempSync(join(tmpdir(), 'ac-fax-'));
const { ensureSchema, getDb, setSetting } = await import('../server/db.js');
const { recordInboundFax, deliverFax } = await import('../server/fax.js');

ensureSchema();
const db = getDb();

function addDid(number, { fax = 1, kind = 'webhook', destination = '' } = {}) {
  db.prepare('DELETE FROM dids WHERE number = ?').run(number);
  db.prepare(
    'INSERT INTO dids (number, description, carrier, country, enabled, fax_enabled, fax_destination_kind, fax_destination) VALUES (?, ?, ?, ?, 1, ?, ?, ?)'
  ).run(number, 'test', 'test', 'US', fax, kind, destination);
}

test('a fax is delivered to the DID webhook, signed when a secret is set', async () => {
  const received = [];
  const server = http.createServer((req, res) => {
    let body = '';
    req.on('data', (c) => { body += c; });
    req.on('end', () => {
      received.push({ signature: req.headers['x-fax-signature'], body: JSON.parse(body) });
      res.writeHead(200).end('ok');
    });
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();

  setSetting('fax_webhook_secret', 'shh');
  addDid('+14155550100', { destination: `http://127.0.0.1:${port}/fax` });
  const fax = recordInboundFax({ number: '+1 (415) 555-0100', from: '+14155550199', pages: 2, subject: 'PO' });
  const result = await deliverFax(fax.id);
  server.close();

  assert.equal(result.status, 'delivered');
  assert.equal(received.length, 1);
  assert.equal(received[0].body.fax.pages, 2);
  assert.equal(received[0].body.fax.did, '+1 (415) 555-0100');
  assert.match(String(received[0].signature), /^sha256=[0-9a-f]{64}$/);
});

test('a fax is emailed to the DID address over SMTP', async () => {
  const dialog = [];
  let data = '';
  const server = net.createServer((socket) => {
    let buffer = '';
    let inData = false;
    // The client closes as soon as the message is accepted, so its 221 reply and
    // the close can race; a sink that threw on that would fail the run.
    socket.on('error', () => {});
    socket.write('220 test.local ESMTP\r\n');
    socket.on('data', (chunk) => {
      buffer += chunk.toString('utf8');
      const lines = buffer.split('\r\n');
      buffer = lines.pop() || '';
      for (const line of lines) {
        if (inData) {
          if (line === '.') {
            inData = false;
            dialog.push('DATA-END');
            socket.write('250 2.0.0 queued\r\n');
          } else {
            data += `${line}\n`;
          }
          continue;
        }
        dialog.push(line);
        if (line.startsWith('EHLO')) socket.write('250 test.local\r\n');
        else if (line.startsWith('MAIL FROM')) socket.write('250 2.1.0 ok\r\n');
        else if (line.startsWith('RCPT TO')) socket.write('250 2.1.5 ok\r\n');
        else if (line === 'DATA') { inData = true; socket.write('354 go ahead\r\n'); }
        else if (line === 'QUIT') { try { socket.end('221 bye\r\n'); } catch {} }
        else socket.write('250 ok\r\n');
      }
    });
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();

  setSetting('fax_smtp_host', '127.0.0.1');
  setSetting('fax_smtp_port', String(port));
  setSetting('fax_smtp_from', 'fax@switch.local');
  addDid('+14155550101', { kind: 'email', destination: 'desk@example.com' });
  const fax = recordInboundFax({ number: '+14155550101', from: '+14155550198', pages: 1, document: 'R0lGODlhAQABAAAAACw=' });
  const result = await deliverFax(fax.id);
  server.close();

  assert.equal(result.status, 'delivered');
  assert.ok(dialog.some((line) => line === 'MAIL FROM:<fax@switch.local>'), dialog.join(' | '));
  assert.ok(dialog.some((line) => line === 'RCPT TO:<desk@example.com>'), dialog.join(' | '));
  assert.match(data, /Content-Type: multipart\/mixed/);
  assert.match(data, /fax-1\.tif|fax-\d+\.tif/);
});

test('a DID without a destination keeps the fax and says why', async () => {
  addDid('+14155550102');
  const fax = recordInboundFax({ number: '+14155550102', from: '+14155550197', pages: 1 });
  const result = await deliverFax(fax.id);
  assert.equal(result.status, 'failed');
  assert.match(result.detail, /no fax destination/);
  const stored = db.prepare('SELECT status FROM faxes WHERE id = ?').get(fax.id);
  assert.equal(stored.status, 'failed');
});

test('a number that is not a DID is kept, and reported undelivered', async () => {
  const fax = recordInboundFax({ number: '+14155550999', from: '+14155550196', pages: 1 });
  const result = await deliverFax(fax.id);
  assert.equal(result.status, 'failed');
  assert.match(result.detail, /No DID matches/);
});
