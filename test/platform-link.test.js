/**
 * The platform link's credential.
 *
 * The console used to sign in with an account's email and password. The platform
 * now refuses a password outright (Cerulean proves the person at the edge), so
 * the link is an API key instead: every call carries `x-api-key`, and nothing is
 * sent to `/api/auth/login` at all. These cases pin that, because a link that
 * quietly fell back to the old body would answer 403 against the live platform
 * and look like the platform being down.
 *
 *   npm test
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';

const { applyOnPlatform, platformManaged, PlatformError } = await import('../server/platform-link.js');

/** A stand-in platform that records what the console sent. */
async function stub(handler) {
  const seen = [];
  const server = createServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => (body += chunk));
    req.on('end', () => {
      seen.push({ method: req.method, url: req.url, headers: req.headers, body });
      handler(req, res);
    });
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  return {
    seen,
    url: `http://127.0.0.1:${server.address().port}`,
    close: () => new Promise((resolve) => server.close(resolve)),
  };
}

const reply = (res, status, payload) => {
  res.writeHead(status, { 'content-type': 'application/json' });
  res.end(JSON.stringify(payload));
};

test('the link sends the key and never asks the platform for a password', async (t) => {
  const platform = await stub((req, res) => reply(res, 200, { applied: { written: true } }));
  t.after(() => platform.close());
  process.env.PLATFORM_URL = platform.url;
  process.env.PLATFORM_KEY = 'tl_test_console_key';

  const result = await applyOnPlatform();
  assert.deepEqual(result, { applied: { written: true } });

  assert.equal(platform.seen.length, 1, 'one call, no sign-in first');
  const [call] = platform.seen;
  assert.equal(call.method, 'POST');
  assert.equal(call.url, '/api/apply');
  assert.equal(call.headers['x-api-key'], 'tl_test_console_key');
  assert.equal(call.headers.authorization, undefined, 'no bearer session');
  assert.equal(call.body, '', 'nothing that looks like a login body');
});

test('a refused key is reported as a key problem, not an empty platform', async (t) => {
  const platform = await stub((req, res) => reply(res, 401, { error: { code: 'unauthorized' } }));
  t.after(() => platform.close());
  process.env.PLATFORM_URL = platform.url;
  process.env.PLATFORM_KEY = 'tl_revoked';

  await assert.rejects(applyOnPlatform(), (error) => {
    assert.ok(error instanceof PlatformError);
    assert.equal(error.code, 'auth');
    assert.match(error.message, /PLATFORM_KEY/);
    return true;
  });
});

test('a missing key leaves the console self-contained, exactly as before', async () => {
  process.env.PLATFORM_URL = 'http://127.0.0.1:9';
  process.env.PLATFORM_KEY = '';
  assert.equal(platformManaged(), false, 'no key, no link');
});
