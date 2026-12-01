/**
 * Whether a start or stop should touch Docker at all.
 *
 * The three answers that matter are all refusals, and all three used to be
 * buried in the route: no Docker endpoint, no container yet, and a container
 * already in the requested state. Keeping them here means the wizard, the API
 * and the tests agree on what "start" means when there is nothing to start.
 *
 * A refusal carries the sentence to show the operator, so a button never fails
 * silently and never reports success it cannot see.
 */
export function powerDecision(action, { docker = true, dockerLabel = '', container = null } = {}) {
  if (!docker) {
    return {
      ok: false,
      needsDocker: true,
      error: `No Docker endpoint at ${dockerLabel || 'the configured socket'}, so the console cannot ${action} the engine.`
    };
  }
  if (!container) {
    return {
      ok: false,
      error: action === 'stop'
        ? 'No Asterisk container exists, so there is nothing to stop.'
        : action === 'restart'
          ? 'No Asterisk container exists, so there is nothing to restart. Build it first.'
          : 'No Asterisk container exists yet. Install a version first; this button starts the one the console made.'
    };
  }
  if (action === 'start' && container.State === 'running') {
    return { ok: true, alreadyRunning: true };
  }
  if (action === 'restart' && container.State !== 'running') {
    return { ok: false, error: 'The Asterisk container is not running, so there is nothing to restart. Start it instead.' };
  }
  if (action === 'stop' && container.State !== 'running') {
    return { ok: true, alreadyStopped: true };
  }
  return { ok: true };
}
