/**
 * The platform link: the Telno control plane is the master, this console is a
 * panel onto it.
 *
 * The split matters because both screens write the same switch. This console
 * used to generate its own Asterisk configuration from its own tables — a
 * second, unrelated set of extensions and trunks beside the platform's — and the
 * platform regenerates the switch from its database on every boot, so anything
 * typed here was gone after a restart and the two screens disagreed about every
 * line in between.
 *
 * So extensions and trunks are read from `GET /api/lines` and written through
 * `POST|PATCH|DELETE /api/extensions|/api/trunks`. The platform commits the row
 * and regenerates the configuration from it, which is why a change made here
 * survives a reboot: it is the platform's row that survives, not a file this
 * console happened to write.
 *
 * Nothing here runs without `PLATFORM_URL`, `PLATFORM_EMAIL` and
 * `PLATFORM_PASSWORD`: an unconfigured console keeps working against its own
 * database exactly as before.
 */

const MIRROR_INTERVAL_MS = 30_000;
const MIRRORED = new Set(['extensions', 'trunks']);

export class PlatformError extends Error {
  constructor(message, { code = 'platform', status = 502 } = {}) {
    super(message);
    this.name = 'PlatformError';
    this.code = code;
    this.status = status;
  }
}

const config = () => ({
  url: String(process.env.PLATFORM_URL || '').replace(/\/+$/, ''),
  email: String(process.env.PLATFORM_EMAIL || ''),
  password: String(process.env.PLATFORM_PASSWORD || ''),
});

export function platformManaged() {
  const cfg = config();
  return Boolean(cfg.url && cfg.email && cfg.password);
}

let session = { token: '', at: 0 };

async function login() {
  const cfg = config();
  let response;
  try {
    response = await fetch(`${cfg.url}/api/auth/login`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', accept: 'application/json' },
      body: JSON.stringify({ email: cfg.email, password: cfg.password }),
      signal: AbortSignal.timeout(12_000),
    });
  } catch (error) {
    throw new PlatformError(
      error.name === 'TimeoutError'
        ? 'The platform did not answer in time.'
        : `Cannot reach the platform at ${cfg.url}.`,
      { code: 'unreachable' }
    );
  }
  const text = await response.text();
  if (!response.ok) {
    throw new PlatformError(
      `The platform refused the console sign-in (${response.status}).`,
      { code: response.status === 401 ? 'auth' : 'platform', status: response.status }
    );
  }
  const payload = JSON.parse(text || '{}');
  if (!payload.token) throw new PlatformError('The platform returned no session token.', { code: 'auth' });
  session = { token: payload.token, at: Date.now() };
  return session.token;
}

/** One authenticated call, re-signing in once when the token has expired. */
async function api(path, { method = 'GET', body } = {}, retry = true) {
  if (!platformManaged()) throw new PlatformError('The platform link is not configured.');
  const token = session.token || (await login());
  const cfg = config();
  let response;
  try {
    response = await fetch(`${cfg.url}${path}`, {
      method,
      headers: {
        authorization: `Bearer ${token}`,
        accept: 'application/json',
        ...(body === undefined ? {} : { 'content-type': 'application/json' }),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: AbortSignal.timeout(20_000),
    });
  } catch (error) {
    throw new PlatformError(
      error.name === 'TimeoutError'
        ? 'The platform did not answer in time.'
        : `Cannot reach the platform at ${cfg.url}.`,
      { code: 'unreachable' }
    );
  }
  const text = await response.text();
  if (response.status === 401 && retry) {
    session = { token: '', at: 0 };
    return api(path, { method, body }, false);
  }
  const payload = (() => {
    try {
      return JSON.parse(text || 'null');
    } catch {
      return null;
    }
  })();
  if (!response.ok) {
    const message = payload?.error?.message || payload?.message || text.slice(0, 300) || `HTTP ${response.status}`;
    throw new PlatformError(message, { status: response.status >= 400 ? response.status : 502 });
  }
  return payload;
}

/* ------------------------------------------------------------------ mirror -- */

/** A column the bridge adds itself, so this file needs no schema migration. */
function ensureColumn(db, table, column, type) {
  const present = db.prepare(`PRAGMA table_info(${table})`).all().some((row) => row.name === column);
  if (!present) db.exec(`ALTER TABLE ${table} ADD COLUMN ${column} ${type}`);
}

function ensureBridge(db) {
  ensureColumn(db, 'extensions', 'platform_id', 'TEXT');
  ensureColumn(db, 'extensions', 'registered', 'TEXT');
  ensureColumn(db, 'trunks', 'platform_id', 'TEXT');
}

const text = (value, fallback = '') => (value === null || value === undefined ? fallback : String(value));

/**
 * Replace this console's extensions and trunks with the platform's.
 *
 * Replace, not merge: a line deleted on the platform must leave this screen too,
 * and the demo rows this console seeded on first boot are not lines at all. The
 * secret is the one field the platform does not hand out over HTTP, so an
 * existing local secret is kept rather than blanked on every pass.
 */
/** Registered, not registered, or the switch did not say. */
const registration = (ext, live) => {
  if (!live) return 'Not reported';
  if (ext.registered === true) return 'Registered';
  if (ext.registered === false) return 'Not registered';
  return 'Not reported';
};

export async function mirror() {
  if (!platformManaged()) return { skipped: 'not configured' };
  const lines = await api('/api/lines');
  // When the platform cannot reach the switch it says so rather than guessing
  // "down", and the column has to say the same thing.
  const live = lines.live !== false;
  const { getDb } = await import('./db.js');
  const db = getDb();
  ensureBridge(db);

  const keep = new Set();
  for (const ext of lines.extensions || []) {
    const extension = Number(ext.extension);
    if (!Number.isFinite(extension)) continue;
    keep.add(ext.id);
    const existing = db.prepare('SELECT id, secret FROM extensions WHERE extension = ?').get(extension);
    const secret = existing?.secret || '';
    if (existing) {
      db.prepare(
        `UPDATE extensions SET name = ?, email = ?, tech = 'pjsip', voicemail = ?,
           context = coalesce(context, 'from-internal'), enabled = ?, registered = ?,
           platform_id = ?, updated_at = datetime('now') WHERE id = ?`
      ).run(
        text(ext.displayName, String(extension)),
        text(ext.email) || null,
        ext.voicemail ? 1 : 0,
        ext.enabled ? 1 : 0,
        registration(ext, live),
        ext.id,
        existing.id
      );
    } else {
      db.prepare(
        `INSERT INTO extensions (extension, name, email, tech, secret, voicemail, context,
           codecs, max_contacts, recording, ring_time, enabled, registered, platform_id)
         VALUES (?, ?, ?, 'pjsip', ?, ?, 'from-internal', 'ulaw,alaw', 3, 'never', 20, ?, ?, ?)`
      ).run(
        extension,
        text(ext.displayName, String(extension)),
        text(ext.email) || null,
        secret,
        ext.voicemail ? 1 : 0,
        ext.enabled ? 1 : 0,
        registration(ext, live),
        ext.id
      );
    }
  }
  const localExtensions = db.prepare('SELECT id, platform_id FROM extensions').all();
  for (const row of localExtensions) {
    if (!keep.has(row.platform_id)) db.prepare('DELETE FROM extensions WHERE id = ?').run(row.id);
  }

  const keepTrunks = new Set();
  for (const trunk of lines.trunks || []) {
    keepTrunks.add(trunk.id);
    const existing = db.prepare('SELECT id FROM trunks WHERE name = ?').get(text(trunk.name));
    const values = [
      text(trunk.name),
      'pjsip',
      text(trunk.host),
      Number(trunk.port) || 5060,
      text(trunk.username) || null,
      trunk.register ? 1 : 0,
      text(trunk.fromUser) || null,
      text(trunk.context, 'from-trunk'),
      text(trunk.codecs, 'ulaw,alaw'),
      trunk.enabled ? 1 : 0,
      trunk.id,
    ];
    if (existing) {
      db.prepare(
        `UPDATE trunks SET tech = ?, host = ?, port = ?, username = ?, registration = ?,
           from_user = ?, context = ?, codecs = ?, enabled = ?, platform_id = ?,
           updated_at = datetime('now') WHERE id = ?`
      ).run(...values.slice(1), existing.id);
    } else {
      db.prepare(
        `INSERT INTO trunks (name, tech, host, port, username, registration, from_user,
           context, codecs, enabled, platform_id)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
      ).run(...values);
    }
  }
  const localTrunks = db.prepare('SELECT id, platform_id FROM trunks').all();
  for (const row of localTrunks) {
    if (!keepTrunks.has(row.platform_id)) db.prepare('DELETE FROM trunks WHERE id = ?').run(row.id);
  }

  return {
    extensions: (lines.extensions || []).length,
    trunks: (lines.trunks || []).length,
    live: Boolean(lines.live),
    at: lines.at,
  };
}

/** Mirror on a timer, and once at boot. A failure is logged, never thrown. */
export function startPlatformMirror() {
  if (!platformManaged()) {
    console.log('[platform] link not configured; extensions and trunks stay local');
    return;
  }
  const run = () =>
    mirror()
      .then((result) => console.log(`[platform] mirrored ${result.extensions} extensions, ${result.trunks} trunks`))
      .catch((err) => console.warn(`[platform] mirror failed: ${err.message}`));
  setTimeout(run, 1500).unref?.();
  setInterval(run, MIRROR_INTERVAL_MS).unref?.();
}

/* --------------------------------------------------------------- write-through -- */

const localRow = (db, name, platformId) => {
  const table = name === 'extensions' ? 'extensions' : 'trunks';
  return db.prepare(`SELECT * FROM ${table} WHERE platform_id = ?`).get(platformId);
};

const extensionPayload = (body = {}, { creating = false } = {}) => {
  const payload = {};
  if (body.extension !== undefined) payload.extension = String(body.extension);
  if (body.name !== undefined) payload.displayName = text(body.name);
  if (body.email !== undefined) payload.email = text(body.email);
  if (body.voicemail !== undefined) payload.voicemail = Boolean(Number(body.voicemail ?? 0)) || body.voicemail === true;
  if (body.enabled !== undefined) payload.enabled = Boolean(Number(body.enabled ?? 0)) || body.enabled === true;
  if (body.secret !== undefined && String(body.secret).length >= 8) payload.secret = String(body.secret);
  if (creating && payload.voicemail === undefined) payload.voicemail = true;
  return payload;
};

const trunkPayload = (body = {}) => {
  const payload = {};
  if (body.name !== undefined) payload.name = text(body.name);
  if (body.host !== undefined) payload.host = text(body.host);
  if (body.username !== undefined) payload.username = text(body.username);
  if (body.secret !== undefined && String(body.secret)) payload.secret = String(body.secret);
  if (body.from_user !== undefined) payload.fromUser = text(body.from_user);
  if (body.codecs !== undefined) payload.codecs = text(body.codecs);
  if (body.context !== undefined) payload.context = text(body.context);
  if (body.enabled !== undefined) payload.enabled = Boolean(Number(body.enabled ?? 0)) || body.enabled === true;
  if (body.registration !== undefined) payload.register = Boolean(Number(body.registration ?? 0));
  return payload;
};

/**
 * Send one console edit to the platform, then re-read what the platform now
 * holds. The reply carries the mirrored local row so the screen answers with the
 * same record the platform committed, never with what the console hoped for.
 */
export async function handleEntityWrite({ name, action, id = 0, body = {} }) {
  if (!MIRRORED.has(name)) throw new PlatformError(`The platform does not own ${name}.`, { status: 400 });
  const { getDb } = await import('./db.js');
  const db = getDb();
  ensureBridge(db);

  let platformId = '';
  if (action !== 'create') {
    const row = db.prepare(`SELECT * FROM ${name} WHERE id = ?`).get(Number(id));
    if (!row) throw new PlatformError('Record not found.', { status: 404 });
    platformId = row.platform_id || '';
    if (!platformId) {
      throw new PlatformError(
        'This row is not on the platform, so it cannot be edited here. Reload: the platform is the master list.',
        { status: 409 }
      );
    }
  }

  if (action === 'delete') {
    await api(`/api/${name}/${platformId}`, { method: 'DELETE' });
    await mirror();
    return { ok: true };
  }

  if (action === 'create') {
    const payload = name === 'extensions' ? extensionPayload(body, { creating: true }) : trunkPayload(body);
    const result = await api(`/api/${name}`, { method: 'POST', body: payload });
    const created = result?.extension?.id || result?.trunk?.id || '';
    await mirror();
    return { row: created ? localRow(db, name, created) : null };
  }

  const payload = name === 'extensions' ? extensionPayload(body) : trunkPayload(body);
  if (!Object.keys(payload).length) throw new PlatformError('Nothing to update.', { status: 400 });
  await api(`/api/${name}/${platformId}`, { method: 'PATCH', body: payload });
  await mirror();
  return { row: localRow(db, name, platformId) };
}

/** Make the platform rewrite and reload the switch from its own database. */
export async function applyOnPlatform() {
  return api('/api/apply', { method: 'POST' });
}
