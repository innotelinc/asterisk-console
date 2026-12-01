/**
 * Outbound fax, ported in from Telno Faxline.
 *
 * The document engine (`fax-doc.js`) turns the cover fields into pages and a
 * PDF; this module stores that PDF with the fax row and hands it to a provider.
 * One row per transmission lives in the same `faxes` table the receiver writes
 * its inbound rows to, so the inbox and the outbox are one list with a
 * `direction` column rather than two stores.
 *
 * A gateway is optional. With `fax_send_url` set the PDF is POSTed there (with
 * `fax_send_token` as a bearer token); with it empty the fax is recorded and
 * reported as simulated, never silently "sent".
 */
import { buildFaxRender, renderFaxPdf } from './fax-doc.js';
import { getDb, getSetting } from './db.js';

const digits = (value) => String(value ?? '').replace(/\D/g, '');

function badRequest(message) {
  const error = new Error(message);
  error.status = 400;
  return error;
}

/** Which transport a send would use right now. */
export function faxProvider() {
  const url = String(getSetting('fax_send_url', '') || '').trim();
  if (url) return { id: 'webhook', label: 'Webhook gateway', live: true, url };
  return { id: 'simulator', label: 'Simulator', live: false, url: '' };
}

/**
 * The sender a fax goes out as: an explicit one, the configured default, or the
 * first DID this switch takes fax on.
 */
export function defaultFromNumber(explicit = '') {
  const given = digits(explicit);
  if (given) return given;
  const configured = digits(getSetting('fax_from_number', ''));
  if (configured) return configured;
  const row = getDb().prepare('SELECT number FROM dids WHERE fax_enabled = 1 ORDER BY number LIMIT 1').get();
  return digits(row?.number || '');
}

/** Build the cover sheet and its PDF without touching the database. */
export function composeFaxPdf({ from = '', to, recipientName = '', subject = '', note = '' }) {
  const toNumber = digits(to);
  if (toNumber.length < 7) throw badRequest('Enter a fax number with at least 7 digits');
  if (toNumber.length > 15) throw badRequest('A fax number cannot be longer than 15 digits');
  const name = String(getSetting('pbx_name', 'System Console') || 'System Console');
  const render = buildFaxRender({
    settings: {
      workspaceName: name,
      senderName: name,
      coverHeader: name,
      coverTemplate: 'branded',
      accent: '#14b8a6'
    },
    from: digits(from),
    to: toNumber,
    recipientName,
    subject,
    note,
    documents: [],
    direction: 'out'
  });
  const pdf = renderFaxPdf(render.pages, { title: subject || `Fax to ${toNumber}` });
  return { pdf, pages: render.pageCount, to: toNumber, from: digits(from) };
}

function settle(id, status, detail, destination) {
  getDb()
    .prepare("UPDATE faxes SET status = ?, delivery = ?, destination = ?, updated_at = datetime('now') WHERE id = ?")
    .run(status, String(detail || '').slice(0, 500), destination, id);
  return { status, detail, destination };
}

/** Hand a stored transmission to the provider and record what came back. */
async function dispatch(row, pdf) {
  const provider = faxProvider();
  if (!provider.live) {
    return settle(
      row.id,
      'delivered',
      'Simulated end to end — no gateway is configured, so nothing left this host',
      'simulator'
    );
  }
  const token = String(getSetting('fax_send_token', '') || '');
  const body = JSON.stringify({
    event: 'fax.send',
    at: new Date().toISOString(),
    fax: {
      id: row.id,
      from: row.from_number,
      to: row.to_number,
      subject: row.subject,
      note: row.note,
      pages: row.pages,
      document: pdf.toString('base64'),
      contentType: 'application/pdf'
    }
  });
  const headers = { 'content-type': 'application/json', 'x-fax-event': 'fax.send' };
  if (token) headers.authorization = `Bearer ${token}`;
  try {
    const response = await fetch(provider.url, {
      method: 'POST',
      headers,
      body,
      signal: AbortSignal.timeout(20000)
    });
    if (!response.ok) throw new Error(`The gateway answered HTTP ${response.status}`);
    return settle(row.id, 'delivered', `Accepted by the gateway (HTTP ${response.status})`, provider.url);
  } catch (err) {
    return settle(row.id, 'failed', err.message, provider.url);
  }
}

/**
 * Compose, store and transmit one outbound fax. The row is written before the
 * gateway is called, so a gateway that is down costs a delivery, not the fax.
 */
export async function sendOutboundFax({ to, from = '', recipientName = '', subject = '', note = '' }) {
  const composed = composeFaxPdf({ from: defaultFromNumber(from), to, recipientName, subject, note });
  const db = getDb();
  const info = db
    .prepare(
      `INSERT INTO faxes (direction, did, from_number, to_number, subject, note, pages, status, destination, document, delivery)
       VALUES ('outbound', ?, ?, ?, ?, ?, ?, 'pending', '', ?, '')`
    )
    .run(
      composed.from,
      composed.from,
      composed.to,
      String(subject || ''),
      String(note || ''),
      composed.pages,
      composed.pdf.toString('base64')
    );
  const id = Number(info.lastInsertRowid);
  const row = db.prepare('SELECT * FROM faxes WHERE id = ?').get(id);
  const outcome = await dispatch(row, composed.pdf);
  return {
    fax: db.prepare(
      'SELECT id, direction, did, from_number, to_number, subject, note, pages, status, destination, delivery, created_at FROM faxes WHERE id = ?'
    ).get(id),
    provider: faxProvider().id,
    outcome
  };
}

/** Send a stored transmission again, after a gateway failure was fixed. */
export async function resendOutboundFax(id) {
  const db = getDb();
  const row = db.prepare('SELECT * FROM faxes WHERE id = ?').get(Number(id));
  if (!row) {
    const error = new Error(`No fax with id ${id}`);
    error.status = 404;
    throw error;
  }
  if (row.direction !== 'outbound') throw badRequest('Only an outbound fax can be sent again');
  const pdf = Buffer.from(String(row.document || ''), 'base64');
  if (!pdf.length) throw badRequest('That fax has no stored document to send');
  const outcome = await dispatch(row, pdf);
  return {
    fax: db.prepare(
      'SELECT id, direction, did, from_number, to_number, subject, note, pages, status, destination, delivery, created_at FROM faxes WHERE id = ?'
    ).get(row.id),
    provider: faxProvider().id,
    outcome
  };
}
