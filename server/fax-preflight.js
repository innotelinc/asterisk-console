/**
 * Fax preflight: what has to be true before a real fax will land.
 *
 * The checks are split by what can honestly be known. Module state and the
 * dialplan are asked of the switch over AMI. File mode and the token file are
 * read from the config directory when this process can see it, which it can when
 * the console shares the volume; otherwise the check reports "unknown" and says
 * so rather than claiming success. The console URL check proves the address
 * answers, not that the switch can route to it.
 */
import { statSync } from 'node:fs';
import { join } from 'node:path';
import { getSetting } from './db.js';
import { amiCommand, amiConfigured } from './asterisk.js';

const DEFAULT_CONSOLE = 'http://127.0.0.1:8080';

/** The text of a Command action, which AMI wraps in Output/--END COMMAND--. */
function commandOutput(raw) {
  if (!raw) return '';
  const match = /(?:Output|Response: Follows):\s*([\s\S]*?)(?:--END COMMAND--|$)/.exec(raw);
  return (match ? match[1] : String(raw)).trim();
}

const status = (ok, detail) => ({ status: ok === null ? 'unknown' : ok ? 'ok' : 'fail', detail });

/** The URL the generated script will post to, as the switch will read it. */
export function faxConsoleUrl() {
  return String(getSetting('fax_console_url', '') || DEFAULT_CONSOLE).replace(/\/+$/, '');
}

/** What this process can see of a file, or null when it cannot see it at all. */
function localFile(path) {
  try {
    return statSync(path);
  } catch {
    return null;
  }
}

export async function faxPreflight({ dids = [] } = {}) {
  const checks = [];
  const token = String(getSetting('fax_inbound_token', '') || '').trim();
  const consoleUrl = faxConsoleUrl();
  const configDir = getSetting('ast_config_dir', '/etc/asterisk');

  checks.push({
    id: 'token-set',
    label: 'Inbound token set in the console',
    ...status(Boolean(token), token ? 'A token is stored; the generated fax-token file comes from it.' : 'Set one in Settings → Fax, then write the config again.')
  });

  const scriptPath = join(configDir, 'fax-post.sh');
  const script = localFile(scriptPath);
  const executable = Boolean(script && script.mode & 0o111);
  checks.push({
    id: 'script',
    label: 'Post script executable',
    ...status(script === null ? null : executable,
      script === null
        ? `${scriptPath} is not visible from the console, so its mode cannot be checked here. Check on the switch: ls -l ${scriptPath}`
        : executable ? `${scriptPath} is executable.` : `${scriptPath} exists but is not executable; writing the config again sets it 755.`)
  });

  const tokenFile = localFile(join(configDir, 'fax-token'));
  const tokenFileOk = Boolean(tokenFile && tokenFile.size > 0);
  checks.push({
    id: 'token-file',
    label: 'Token file on the switch',
    ...status(tokenFile === null ? null : tokenFileOk && Boolean(token),
      tokenFile === null
        ? `fax-token is not visible from the console. Check on the switch: cat ${join(configDir, 'fax-token')}`
        : !token ? 'The console has no token, so no file can match one.'
        : tokenFileOk ? 'fax-token exists and is not empty.' : 'fax-token is missing or empty: write the config again after setting the token.')
  });

  let reachable = null;
  let reachDetail;
  try {
    const response = await fetch(`${consoleUrl}/api/health`, { signal: AbortSignal.timeout(5000) });
    reachable = response.ok;
    reachDetail = response.ok
      ? `${consoleUrl}/api/health answered ${response.status} from this console. The switch must be able to reach the same address.`
      : `${consoleUrl}/api/health answered HTTP ${response.status}.`;
  } catch (err) {
    reachable = false;
    reachDetail = `${consoleUrl}/api/health did not answer (${err.message}). Set Settings → Fax → Console URL to the address the switch should use.`;
  }
  checks.push({ id: 'console', label: `Console answers at ${consoleUrl}`, ...status(reachable, reachDetail) });

  if (!amiConfigured()) {
    checks.push({
      id: 'switch',
      label: 'Switch reachable over AMI',
      ...status(null, 'AMI is not configured in Settings → Asterisk, so the modules and dialplan cannot be checked.')
    });
    return { ok: false, consoleUrl, checks };
  }

  const uptime = await amiCommand('core show uptime');
  const switchUp = !uptime.error && /System uptime/i.test(commandOutput(uptime.raw));
  checks.push({
    id: 'switch',
    label: 'Switch reachable over AMI',
    ...status(uptime.error ? null : switchUp, switchUp ? 'Asterisk answered.' : uptime.error || commandOutput(uptime.raw) || 'No answer')
  });
  if (!switchUp) return { ok: false, consoleUrl, checks };

  // Both are required: res_fax alone has nothing to receive with.
  const modules = commandOutput((await amiCommand('module show like fax')).raw);
  const hasResFax = /res_fax\.so/.test(modules);
  const hasTech = /res_fax_(spandsp|t38|gateway)\.so/.test(modules);
  checks.push({
    id: 'res_fax',
    label: 'res_fax loaded, with a technology module',
    ...status(hasResFax && hasTech,
      hasResFax && hasTech ? 'res_fax and its technology module are running.'
        : hasResFax ? 'res_fax is loaded but no res_fax_spandsp/res_fax_t38 module is, so it cannot receive.'
        : 'res_fax is not loaded: add it (and res_fax_spandsp) to modules.conf and reload.')
  });

  for (const did of dids.slice(0, 10)) {
    const digits = String(did).replace(/\D/g, '');
    if (!digits) continue;
    const show = commandOutput((await amiCommand(`dialplan show fax-${digits}`)).raw);
    const found = new RegExp(`Context 'fax-${digits}'`).test(show);
    checks.push({
      id: `dialplan-${digits}`,
      label: `Dialplan context fax-${digits}`,
      ...status(found, found ? 'The generated fax context is loaded.' : 'Not in the dialplan: write the config and reload Asterisk.')
    });
  }

  return { ok: checks.every((c) => c.status === 'ok'), consoleUrl, checks };
}
