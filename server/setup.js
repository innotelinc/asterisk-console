/**
 * The settings the first-run wizard writes.
 *
 * The engine installer switches the AMI account on before the wizard finishes,
 * generating its secret and storing it. The wizard's form was loaded before
 * that, so its AMI secret field is empty: posting that empty string would leave
 * the account with no password and AMI disconnected. An empty secret therefore
 * means "this form never saw the value", not "clear it".
 */

export const SETUP_KEYS = [
  'pbx_name', 'pbx_timezone', 'pbx_language',
  'ami_host', 'ami_port', 'ami_user', 'ami_secret', 'ast_config_dir'
];

/** The settings to store from a completed-wizard body, in the order they are offered. */
export function setupSettingUpdates(body = {}) {
  const updates = {};
  for (const key of SETUP_KEYS) {
    if (body[key] === undefined) continue;
    if (key === 'ami_secret' && body[key] === '') continue;
    updates[key] = body[key];
  }
  return updates;
}
