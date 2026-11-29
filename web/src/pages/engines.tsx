import { useCallback, useEffect, useState } from 'react';
import { api, type EngineState, type Meta } from '../lib/api';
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

  const load = useCallback(async () => {
    try {
      setState(await api.engineState());
      setError(null);
    } catch (err) {
      setError((err as Error).message);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    load();
    const id = setInterval(load, 15000);
    return () => clearInterval(id);
  }, [load]);

  const run = state?.state;
  const up = (engine: 'asterisk' | 'cantus') => run === engine || run === 'both';
  const { engine } = meta.app;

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
          {engine.detail && <p className="tiny muted">{engine.detail}</p>}
          {rows.map(([label, value]) => (
            <div key={String(label)} className="row" style={{ justifyContent: 'space-between', gap: 16, padding: '6px 0', borderBottom: '1px solid var(--border)' }}>
              <span className="muted tiny">{label}</span>
              <span style={{ textAlign: 'right' }}>{value}</span>
            </div>
          ))}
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
    </>
  );
}
