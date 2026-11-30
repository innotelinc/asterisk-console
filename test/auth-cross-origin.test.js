import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createSession, csrfOk, readSession, setSessionCookies } from '../server/auth.js';

const fakeRes = () => {
  const headers = {};
  return { headers, setHeader: (key, value) => { headers[String(key).toLowerCase()] = value; } };
};

test('the CSRF token travels inside the signed session', () => {
  const session = createSession({ id: 1, username: 'admin', role: 'admin' }, 'tok-123');
  assert.equal(readSession(session).csrf, 'tok-123');
});

test('a mutation is accepted with the session token and no readable cookie', () => {
  const session = createSession({ id: 1, username: 'admin' }, 'tok-123');
  const cookie = `ac_session=${session}`;

  assert.equal(csrfOk({ method: 'POST', headers: { cookie, 'x-csrf': 'tok-123' } }), true);
  assert.equal(csrfOk({ method: 'POST', headers: { cookie, 'x-csrf': 'wrong' } }), false);
  assert.equal(csrfOk({ method: 'POST', headers: { cookie } }), false);
  // A token with no session is not a token: nothing to compare it against.
  assert.equal(csrfOk({ method: 'POST', headers: { 'x-csrf': 'tok-123' } }), false);
});

test('a cross-site login needs SameSite=None; same-origin keeps Lax', () => {
  const crossSite = fakeRes();
  setSessionCookies(
    { headers: {}, crossSite: 'capacitor://localhost' },
    crossSite,
    { id: 1, username: 'admin' }
  );
  assert.match(crossSite.headers['set-cookie'][0], /SameSite=None; Secure/);
  assert.match(crossSite.headers['set-cookie'][1], /SameSite=None; Secure/);

  const sameOrigin = fakeRes();
  setSessionCookies({ headers: { 'x-forwarded-proto': 'https' } }, sameOrigin, { id: 1, username: 'admin' });
  assert.match(sameOrigin.headers['set-cookie'][0], /SameSite=Lax; Secure/);
});

test('setSessionCookies hands the token back for the response body', () => {
  const res = fakeRes();
  const token = setSessionCookies({ headers: {}, crossSite: 'capacitor://localhost' }, res, { id: 1, username: 'admin' });
  assert.ok(token && token.length >= 20);
  assert.match(String(res.headers['set-cookie'][1]), new RegExp(`ac_csrf=${token}`));
});
