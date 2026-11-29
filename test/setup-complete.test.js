/**
 * Finishing the wizard posts the form back. The form was read before the engine
 * installer generated the AMI secret, so its secret field is empty: that empty
 * value must not overwrite the generated one and leave AMI with no password.
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import { setupSettingUpdates } from '../server/setup.js';

const apply = (store, body) => {
  for (const [key, value] of Object.entries(setupSettingUpdates(body))) store.set(key, value);
  return store;
};

test("finishing the wizard with an empty ami_secret keeps the installer's generated secret", () => {
  const store = new Map([
    ['ami_secret', 'installer-generated'],
    ['ami_host', 'asterisk'],
    ['ami_port', '5038'],
    ['ami_user', 'console']
  ]);

  apply(store, {
    pbx_name: 'Reception',
    pbx_timezone: 'America/New_York',
    pbx_language: 'en',
    ami_host: 'asterisk',
    ami_port: '5038',
    ami_user: 'console',
    ami_secret: '',
    ast_config_dir: '/data/pbx'
  });

  assert.equal(store.get('ami_secret'), 'installer-generated');
  // The rest of the form is still saved.
  assert.equal(store.get('pbx_name'), 'Reception');
  assert.equal(store.get('ast_config_dir'), '/data/pbx');
});

test('a secret typed into the wizard replaces the generated one', () => {
  const store = new Map([['ami_secret', 'installer-generated']]);

  apply(store, { ami_secret: 'typed-by-operator' });

  assert.equal(store.get('ami_secret'), 'typed-by-operator');
});

test('fields the wizard did not send are left alone', () => {
  const store = new Map([['ami_secret', 'installer-generated']]);

  apply(store, { pbx_name: 'Reception' });

  assert.deepEqual([...store.keys()], ['ami_secret', 'pbx_name']);
  assert.equal(store.get('ami_secret'), 'installer-generated');
});
