/**
 * Fax receipt and delivery.
 *
 * A fax arrives here, not in a separate service: Asterisk terminates T.38 on the
 * SIP side, and this console already owns the DIDs, trunks and call records. The
 * inbox is the system of record — the row is written before any delivery is
 * attempted, so a webhook that is down or an SMTP relay that is misconfigured
 * costs a delivery, never the fax.
 *
 * Where a fax goes is a property of the number it arrived on: each DID can name
 * a webhook or an email address, and a number that names neither is recorded and
 * reported as undelivered rather than silently dropped.
 */
import net from 'node:net';
import tls from 'node:tls';
import { createHmac } from 'node:crypto';
import { getDb } from './db.js';
import { getSetting } from './db.js';

const digits = (value) => String(value || '').replace(/\D/g, '');

/** The DID row a fax number belongs to, compared on digits only. */
function didFor(number) {
  const target = digits(number);
  if (!target) return null;
  const rows = getDb().prepare('SELECT * FROM dids').all();
  return rows.find((row) => digits(row.number) === target) || null;
}

function settle(id, status, detail, destination = '') {
  getDb()
    .prepare('UPDATE faxes SET status = ?, delivery = ?, destination = ?, updated_at = datetime(\'now\') WHERE id = ?')
    .run(status, String(detail || '').slice(0, 500), destination, id);
  return { status, detail, destination };
}

/**
 * Record an inbound fax. Returns the row as stored, before delivery.
 */
export function recordInboundFax({ number, from, pages, subject, document, contentType, destination }) {
  const db = getDb();
  const info = db
    .prepare(
      `INSERT INTO faxes (direction, did, from_number, pages, subject, status, destination, document, delivery)
       VALUES ('inbound', ?, ?, ?, ?, 'pending', ?, ?, '')`
    )
    .run(
      String(number || ''),
      String(from || ''),
      Number(pages) || 1,
      String(subject || ''),
      String(destination || ''),
      String(document || '')
    );
  return db.prepare('SELECT * FROM faxes WHERE id = ?').get(Number(info.lastInsertRowid));
}

/** A POST to a webhook, with the fax in the body and a signature in the header. */
async function sendWebhook(url, fax, secret) {
  const body = JSON.stringify({
    event: 'fax.received',
    at: new Date().toISOString(),
    fax: {
      id: fax.id,
      did: fax.did,
      from: fax.from_number,
      pages: fax.pages,
      subject: fax.subject,
      document: fax.document || null,
      receivedAt: fax.created_at
    }
  });
  const headers = { 'content-type': 'application/json', 'x-fax-event': 'fax.received' };
  if (secret) headers['x-fax-signature'] = `sha256=${createHmac('sha256', secret).update(body).digest('hex')}`;
  const response = await fetch(url, { method: 'POST', headers, body, signal: AbortSignal.timeout(15000) });
  if (!response.ok) throw new Error(`The webhook answered HTTP ${response.status}`);
  return `POST ${url}`;
}

/**
 * Minimal SMTP: connect, EHLO, AUTH when credentials exist, one message, QUIT.
 *
 * Written against node:net rather than adding a mail library, since the whole
 * requirement is one message with one attachment. Two transports are supported:
 * implicit TLS (`fax_smtp_secure`, which is what port 465 speaks) and plain SMTP
 * to a relay that accepts it (a local postfix, typically on 25). STARTTLS on 587
 * is deliberately not attempted rather than half-negotiated — point this at 465
 * or at a local relay instead.
 */
function smtpSend({ host, port, secure, user, pass, from, to, subject, body, attachmentName, attachment }) {
  return new Promise((resolve, reject) => {
    const socket = secure
      ? tls.connect({ host, port, servername: host })
      : net.connect({ host, port });
    let buffer = '';
    const waiters = [];

    const receive = () => new Promise((res, rej) => waiters.push({ res, rej, lines: [] }));
    const finish = (err) => {
      try { socket.write('QUIT\r\n'); } catch {}
      socket.destroy();
      if (err) reject(err); else resolve();
    };

    socket.setTimeout(20000, () => finish(new Error('The mail server did not answer in time')));
    socket.on('error', finish);
    socket.on('data', (chunk) => {
      buffer += chunk.toString('utf8');
      let index;
      while ((index = buffer.indexOf('\r\n')) >= 0) {
        const line = buffer.slice(0, index);
        buffer = buffer.slice(index + 2);
        const waiter = waiters[0];
        if (!waiter) continue;
        waiter.lines.push(line);
        // "250-" continues, "250 " ends the reply.
        if (line.length > 3 && line[3] === '-') continue;
        waiters.shift();
        waiter.res({ code: Number(line.slice(0, 3)), lines: waiter.lines });
      }
    });

    const message = [
      `From: ${from}`,
      `To: ${to}`,
      `Subject: ${subject}`,
      'MIME-Version: 1.0',
      `Content-Type: multipart/mixed; boundary="fax-boundary"`,
      '',
      '--fax-boundary',
      'Content-Type: text/plain; charset=utf-8',
      '',
      'A fax arrived and is attached. The inbox copy is in the console.',
      ''
    ];
    if (attachment) {
      message.push(
        '--fax-boundary',
        `Content-Type: application/octet-stream; name="${attachmentName}"`,
        'Content-Transfer-Encoding: base64',
        `Content-Disposition: attachment; filename="${attachmentName}"`,
        '',
        attachment.replace(/(.{76})/g, '$1\r\n'),
        ''
      );
    }
    message.push('--fax-boundary--');

    const write = (line) => socket.write(`${line}\r\n`);
    const expect = async (codes, what) => {
      const reply = await receive();
      if (!codes.includes(reply.code)) {
        const last = reply.lines[reply.lines.length - 1] || '';
        throw new Error(`The mail server refused ${what} (${last.trim()})`);
      }
      return reply;
    };

    (async () => {
      await expect([220], 'the connection');
      write('EHLO asterisk-console');
      await expect([250], 'EHLO');
      if (user) {
        write('AUTH LOGIN');
        await expect([334], 'AUTH LOGIN');
        write(Buffer.from(user).toString('base64'));
        await expect([334], 'the username');
        write(Buffer.from(pass || '').toString('base64'));
        await expect([235], 'the password');
      }
      write(`MAIL FROM:<${from}>`);
      await expect([250], 'MAIL FROM');
      write(`RCPT TO:<${to}>`);
      await expect([250, 251], 'RCPT TO');
      write('DATA');
      await expect([354], 'DATA');
      // Dot-stuffing: a line beginning with '.' would end the message early.
      const payload = message.join('\r\n').replace(/^\./gm, '..');
      socket.write(`${payload}\r\n.\r\n`);
      await expect([250], 'the message');
      finish();
    })().catch(finish);
  });
}

/**
 * Deliver a stored fax to its DID's destination.
 *
 * The destination decides the transport; a DID with fax enabled but no
 * destination is a configuration mistake, reported as such.
 */
export async function deliverFax(faxId) {
  const db = getDb();
  const fax = db.prepare('SELECT * FROM faxes WHERE id = ?').get(Number(faxId));
  if (!fax) throw new Error(`No fax with id ${faxId}`);

  const did = didFor(fax.did);
  if (!did) return settle(fax.id, 'failed', 'No DID matches this number, so the fax has nowhere to go');
  if (!Number(did.fax_enabled)) return settle(fax.id, 'failed', 'That DID is not enabled for fax');
  const target = String(did.fax_destination || '').trim();
  if (!target) return settle(fax.id, 'failed', 'That DID has no fax destination');

  const kind = did.fax_destination_kind === 'email' ? 'email' : 'webhook';
  try {
    if (kind === 'webhook') {
      await sendWebhook(target, fax, getSetting('fax_webhook_secret', ''));
      return settle(fax.id, 'delivered', 'Posted to the webhook', target);
    }
    const host = getSetting('fax_smtp_host', '');
    if (!host) return settle(fax.id, 'failed', 'Email delivery needs fax_smtp_host to be set', target);
    await smtpSend({
      host,
      port: Number(getSetting('fax_smtp_port', '25')) || 25,
      secure: getSetting('fax_smtp_secure', '') === '1',
      user: getSetting('fax_smtp_user', ''),
      pass: getSetting('fax_smtp_pass', ''),
      from: getSetting('fax_smtp_from', '') || 'fax@localhost',
      to: target,
      subject: `Fax from ${fax.from_number || 'unknown'} (${fax.pages} page${Number(fax.pages) === 1 ? '' : 's'})`,
      attachmentName: `fax-${fax.id}.tif`,
      attachment: fax.document || ''
    });
    return settle(fax.id, 'delivered', 'Emailed to the destination', target);
  } catch (err) {
    return settle(fax.id, 'failed', err.message, target);
  }
}
