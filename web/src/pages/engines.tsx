import { useCallback, useEffect, useState } from 'react';
import { api, type EngineState, type FaxPreflight, type Meta } from '../lib/api';
import { Badge, Icon } from '../lib/ui';

/**
 * Engine status screens.
 *
 * The console manages two switch engines and can only claim what it can see:
 * the state here comes from container state, not the stored setting, and "both"
 * is its own answer. Each screen shows one engine and says plainly whether it is
 * the thing serving calls right now.
 */
export default function EnginesPage({ meta, focus }: { meta: Meta; focus: 'asterisk' | 'cantus' }) {
  const [state, setState] = useState<EngineState | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [preflight, setPreflight] = useState<FaxPreflight | null>(null);
  const [preflightError, setPreflightError] = useState<string | null>(null);
  const [checking, setChecking] = useState(false);
  const [powerBusy, setPowerBusy] = useState<'start' | 'build' | 'restart' | 'stop' | null>(null);
  // The Asterisk line Build will install; Cantus has no versions to pick.
  const [buildVersion, setBuildVersion] = useState('');

  const runPreflight = useCallback(async () => {
    setChecking(true);
    try {
      setPreflight(await api.faxPreflight());
      setPreflightError(null);
    } catch (err) {
      setPreflightError((err as Error).message);
    } finally {
      setChecking(false);
    }
  }, []);

  const load = useCallback(async () => {
    try {
      const next = await api.engineState();
      setState(next);
      setError(null);
      // Build defaults to the line already installed, then to the recommended
      // one; a page that has never installed anything still has a valid pick.
      const installedLine = String(next.installed?.version || next.settings.engine_version || '').split('.')[0];
      const preferred = next.versions.some((v) => v.id === installedLine)
        ? installedLine
        : next.versions.find((v) => v.recommended)?.id || next.versions[0]?.id || '22';
      setBuildVersion((current) => current || preferred);
    } catch (err) {
      setError((err as Error).message);
    } finally {
      setLoading(false);
    }
  }, []);

  // An install runs in the background on the server; poll it like the wizard
  // does so the page follows pulling → starting → done without a refresh.
  const installing = Boolean(state && ['pulling', 'configuring', 'starting', 'waiting'].includes(state.install.phase));

  useEffect(() => {
    load();
    const id = setInterval(load, installing ? 2000 : 15000);
    return () => clearInterval(id);
  }, [load, installing]);

  const power = async (action: 'start' | 'build' | 'restart' | 'stop') => {
    setError(null);
    setPowerBusy(action);
    try {
      if (action === 'build') await api.installEngine(focus === 'asterisk' ? buildVersion : '', focus);
      else if (action === 'start') await api.startEngine(focus);
      else if (action === 'stop') await api.stopEngine(focus);
      else await api.restartEngine(focus);
      await load();
    } catch (err) {
      setError((err as Error).message);
    } finally {
      setPowerBusy(null);
    }
  };

  const run = state?.state;
  const up = (engine: 'asterisk' | 'cantus') => run === engine || run === 'both';
  // Build recreates what this console installed; with nothing of its own there
  // is nothing to rebuild, and a stray install would collide with the switch
  // that is already serving calls. The wizard is the first-install path.
  const hasEngine = focus === 'asterisk'
    ? Boolean(state?.installed)
    : Boolean(state?.cantus.containers?.some((c) => c.status !== 'missing'));
  // An adopted engine is the host's own container: Start, Stop and Restart can
  // reach it, but Build would replace something this console did not install.
  const adopted = focus === 'asterisk' ? Boolean(state?.adopted) : Boolean(state?.cantus.adopted);
  const { engine } = meta.app;
  // meta is read once when the app loads; the detail line moves with the
  // container, so prefer the state this page polls and fall back to meta's copy.
  const detail = state?.detail || engine.detail;

  if (loading) {
    return <div className="muted" style={{ padding: 24 }}><span className="spinner" /> Reading engine state…</div>;
  }

  const rows = focus === 'asterisk'
    ? [
        ['Serving calls now', up('asterisk') ? <Badge tone="ok">Yes</Badge> : <Badge tone="warn">No</Badge>],
        ['Container', state?.installed ? `${state.installed.image} · ${state.installed.status}` : 'None started from this console'],
        ['Version', state?.installed?.version || '—'],
        ['AMI', meta.app.amiConfigured && up('asterisk') ? <Badge tone="ok">Configured</Badge> : <Badge tone="warn">Not available</Badge>],
        ['Config directory', <span className="mono tiny">{meta.app.asteriskConfigDir}</span>],
        ['Requested by the switch setting', engine.requested === 'asterisk' ? 'Asterisk' : 'Cantus']
      ]
    : [
        ['Serving calls now', up('cantus') ? <Badge tone="ok">Yes</Badge> : <Badge tone="warn">No</Badge>],
        ['Image', <span className="mono tiny">{state?.cantus.image || '—'}</span>],
        ['Port', String(state?.cantus.port ?? '—')],
        ['Config', <span className="mono tiny">{state?.cantus.config || '—'}</span>],
        ['Edge secret', state?.cantus.secretSet ? <Badge tone="ok">Set</Badge> : <Badge tone="warn">Not set</Badge>],
        ['Containers', state?.cantus.containers?.length
          ? state.cantus.containers.map((c) => (
              <div key={c.name} className="tiny">
                <Badge tone={c.running ? 'ok' : 'warn'}>{c.role}</Badge> <span className="mono">{c.name}</span>{' '}
                <span className="muted">{c.status}</span>
              </div>
            ))
          : <span className="muted tiny">None started from this console</span>],
        ['Requested by the switch setting', engine.requested === 'cantus' ? 'Cantus' : 'Asterisk']
      ];

  const other = focus === 'asterisk' ? 'cantus' : 'asterisk';

  return (
    <>
      <div className="card">
        <div className="card-head">
          <div className="grow">
            <h3>{focus === 'asterisk' ? 'Asterisk' : 'Cantus'}</h3>
            <p>{focus === 'asterisk' ? 'The PBX itself, with AMI telemetry' : 'The Cantus edge this console can run beside Asterisk'}</p>
          </div>
          <button className="btn" onClick={load}><Icon name="RefreshCw" size={14} /> Refresh</button>
        </div>
        <div className="card-body col">
          <div className="row" style={{ gap: 8, alignItems: 'center' }}>
            <span className={`dot ${up(focus) ? 'ok pulse' : 'bad'}`} />
            <strong>{up(focus) ? `${focus === 'asterisk' ? 'Asterisk' : 'Cantus'} is running` : `${focus === 'asterisk' ? 'Asterisk' : 'Cantus'} is not running`}</strong>
          </div>
          {detail && <p className="tiny muted">{detail}</p>}
          {rows.map(([label, value]) => (
            <div key={String(label)} className="row" style={{ justifyContent: 'space-between', gap: 16, padding: '6px 0', borderBottom: '1px solid var(--border)' }}>
              <span className="muted tiny">{label}</span>
              <span style={{ textAlign: 'right' }}>{value}</span>
            </div>
          ))}
          <div className="row" style={{ gap: 8, flexWrap: 'wrap', marginTop: 12 }}>
            {focus === 'asterisk' && (
              <select
                className="select"
                style={{ width: 150 }}
                value={buildVersion}
                onChange={(e) => setBuildVersion(e.target.value)}
                aria-label="Asterisk version to build"
                disabled={Boolean(powerBusy)}
              >
                {state?.versions.map((v) => (
                  <option key={v.id} value={v.id}>{v.label}</option>
                ))}
              </select>
            )}
            <button className="btn primary" onClick={() => power('start')} disabled={Boolean(powerBusy) || up(focus)}>
              {powerBusy === 'start' ? <span className="spinner" style={{ width: 14, height: 14, borderWidth: 2 }} /> : <Icon name="Play" size={14} />}
              {powerBusy === 'start' ? 'Starting…' : 'Start'}
            </button>
            <button
              className="btn"
              onClick={() => power('build')}
              disabled={Boolean(powerBusy) || !hasEngine || adopted}
              title={adopted
                ? 'This is the host\'s own engine, so Build is off: rebuilding it would replace an engine this console did not install. Start, Stop and Restart work on it.'
                : hasEngine
                  ? 'Pull the image and recreate this engine, keeping its data'
                  : 'No engine was built by this console. Install one from the setup wizard first.'}
            >
              {powerBusy === 'build' ? <span className="spinner" style={{ width: 14, height: 14, borderWidth: 2 }} /> : <Icon name="Download" size={14} />}
              {powerBusy === 'build' ? 'Building…' : 'Build'}
            </button>
            <button className="btn" onClick={() => power('restart')} disabled={Boolean(powerBusy) || !up(focus)}>
              {powerBusy === 'restart' ? <span className="spinner" style={{ width: 14, height: 14, borderWidth: 2 }} /> : <Icon name="RefreshCw" size={14} />}
              {powerBusy === 'restart' ? 'Restarting…' : 'Restart'}
            </button>
            <button className="btn danger" onClick={() => power('stop')} disabled={Boolean(powerBusy) || !up(focus)}>
              {powerBusy === 'stop' ? <span className="spinner" style={{ width: 14, height: 14, borderWidth: 2 }} /> : <Icon name="Square" size={14} />}
              {powerBusy === 'stop' ? 'Stopping…' : 'Stop'}
            </button>
          </div>
          {state && state.install.phase !== 'idle' && (
            <p className="tiny muted" style={{ marginTop: 8 }}>
              {state.install.message}
              {state.install.error ? ` — ${state.install.error}` : ''}
            </p>
          )}
          {other === 'cantus' && up('cantus') && (
            <div className="alert" style={{ marginTop: 8 }}>
              <Icon name="AlertTriangle" size={15} />
              <div>Both engines are up. Calls are being served by both, so the label cannot pick one — stop one before changing carriers or numbers.</div>
            </div>
          )}
          {other === 'asterisk' && up('asterisk') && (
            <div className="alert" style={{ marginTop: 8 }}>
              <Icon name="AlertTriangle" size={15} />
              <div>Both engines are up. Asterisk is still taking calls while Cantus is running beside it.</div>
            </div>
          )}
          {error && <div className="alert bad" style={{ marginTop: 8 }}><Icon name="AlertTriangle" size={15} /><div>{error}</div></div>}
          {state && !state.docker.available && (
            <p className="tiny muted" style={{ marginTop: 8 }}>
              No Docker endpoint from this console ({state.docker.error || state.docker.socket}), so container state is unknown rather than absent.
            </p>
          )}
        </div>
      </div>

      {focus === 'asterisk' && (
        <div className="card" style={{ marginTop: 14 }}>
          <div className="card-head">
            <div className="grow">
              <h3>Fax preflight</h3>
              <p>What the switch is missing before a real fax is sent — asked of the switch, not assumed from here</p>
            </div>
            <button className="btn" onClick={runPreflight} disabled={checking}>
              {checking ? <span className="spinner" style={{ width: 14, height: 14, borderWidth: 2 }} /> : <Icon name="ShieldCheck" size={14} />}
              {checking ? 'Checking…' : 'Run preflight'}
            </button>
          </div>
          <div className="card-body col">
            {!preflight && !preflightError && (
              <p className="tiny muted">
                Checks res_fax and a technology module, the post script's mode, the token file, the dialplan context for
                each fax DID, and whether the switch can reach this console. Needs AMI.
              </p>
            )}
            {preflightError && <div className="alert bad"><Icon name="AlertTriangle" size={15} /><div>{preflightError}</div></div>}
            {preflight && (
              <>
                <div className="row" style={{ gap: 8, alignItems: 'center', marginBottom: 6 }}>
                  <span className={`dot ${preflight.ok ? 'ok' : 'bad'}`} />
                  <strong>{preflight.ok ? 'Ready to receive a fax' : 'Not ready — see the failures below'}</strong>
                </div>
                {preflight.checks.map((check) => (
                  <div key={check.id} className="row" style={{ gap: 10, padding: '7px 0', borderBottom: '1px solid var(--border)', alignItems: 'flex-start' }}>
                    <Icon
                      name={check.status === 'ok' ? 'Check' : check.status === 'unknown' ? 'Info' : 'X'}
                      size={15}
                      style={{ color: check.status === 'ok' ? 'var(--ok)' : check.status === 'unknown' ? 'var(--warn)' : 'var(--danger)', flex: '0 0 auto', marginTop: 2 }}
                    />
                    <div style={{ minWidth: 0 }}>
                      <div className="tiny">{check.label}</div>
                      <div className="tiny muted">{check.detail}</div>
                    </div>
                  </div>
                ))}
                <p className="tiny muted" style={{ marginTop: 8 }}>
                  Console URL the switch is told to use: <span className="mono">{preflight.consoleUrl}</span>
                </p>
              </>
            )}
          </div>
        </div>
      )}
    </>
  );
}
