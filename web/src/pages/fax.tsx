import React, { useCallback, useEffect, useState } from 'react';
import { api, type FaxList, type FaxRow, type Session } from '../lib/api';
import { Icon } from '../lib/ui';

/**
 * Fax: compose a transmission and read the one history the console keeps. The
 * cover sheet is rendered by the ported document engine on the server, so the
 * page sends fields, not a document, and the stored PDF is what was sent.
 */
type Tab = 'compose' | 'outbox' | 'inbox';

const stamp = (value: string) => {
  if (!value) return '';
  const at = new Date(`${value.replace(' ', 'T')}Z`);
  return Number.isNaN(at.getTime()) ? value : at.toLocaleString();
};

function StatusBadge({ status }: { status: FaxRow['status'] }) {
  const tone = status === 'delivered' ? 'ok' : status === 'failed' ? 'bad' : 'warn';
  return <span className={`badge ${tone}`}>{status}</span>;
}

export default function FaxPage({ session }: { session: Session }) {
  const [tab, setTab] = useState<Tab>('compose');
  const [list, setList] = useState<FaxList | null>(null);
  const [loading, setLoading] = useState(false);
  const [sending, setSending] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [form, setForm] = useState({ to: '', from: '', recipient_name: '', subject: '', note: '' });

  const readOnly = session.role === 'readonly';

  const reload = useCallback(async (which: 'inbound' | 'outbound') => {
    setLoading(true);
    setError('');
    try {
      setList(await api.faxList(which));
    } catch (err: any) {
      setError(err.message);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    if (tab !== 'compose') reload(tab === 'outbox' ? 'outbound' : 'inbound');
  }, [tab, reload]);

  const send = async (event: React.FormEvent) => {
    event.preventDefault();
    setSending(true);
    setError('');
    setNotice('');
    try {
      const result = await api.faxSend(form);
      setNotice(`Fax #${result.fax.id} is ${result.outcome.status}: ${result.outcome.detail}`);
      setForm({ to: '', from: form.from, recipient_name: '', subject: '', note: '' });
      setTab('outbox');
    } catch (err: any) {
      setError(err.message);
    } finally {
      setSending(false);
    }
  };

  const resend = async (id: number) => {
    setError('');
    setNotice('');
    try {
      const result = await api.faxResend(id);
      setNotice(`Fax #${id} is ${result.outcome.status}: ${result.outcome.detail}`);
      await reload('outbound');
    } catch (err: any) {
      setError(err.message);
    }
  };

  const rows = list?.items || [];

  return (
    <div>
      <div className="page-head">
        <div className="grow">
          <h2>Fax</h2>
          <p>
            Compose a transmission and read the same history the switch delivers into. The cover
            sheet is rendered on the console; sending hands the PDF to the configured gateway.
          </p>
        </div>
      </div>

      <div className="tabs" style={{ marginBottom: 14 }}>
        <button className={`tab ${tab === 'compose' ? 'active' : ''}`} onClick={() => setTab('compose')}>
          Compose
        </button>
        <button className={`tab ${tab === 'outbox' ? 'active' : ''}`} onClick={() => setTab('outbox')}>
          Outbox
        </button>
        <button className={`tab ${tab === 'inbox' ? 'active' : ''}`} onClick={() => setTab('inbox')}>
          Inbox
        </button>
      </div>

      {error && (
        <div className="alert error" style={{ marginBottom: 14 }}>
          <Icon name="CircleX" size={15} />
          <div>{error}</div>
        </div>
      )}
      {notice && (
        <div className="alert" style={{ marginBottom: 14 }}>
          <Icon name="CheckCircle2" size={15} />
          <div>{notice}</div>
        </div>
      )}

      {tab === 'compose' && (
        <div className="card">
          <div className="card-head">
            <div className="grow">
              <h3>New transmission</h3>
              <p>One cover page with the message from the box below, sent as a PDF.</p>
            </div>
          </div>
          <div className="card-body">
            <form onSubmit={send}>
              <div className="form-grid">
                <div className="field">
                  <label htmlFor="fax-to">To</label>
                  <input
                    id="fax-to"
                    className="input"
                    value={form.to}
                    onChange={(e) => setForm({ ...form, to: e.target.value })}
                    placeholder="+1 555 010 0100"
                    required
                  />
                </div>
                <div className="field">
                  <label htmlFor="fax-from">From</label>
                  <input
                    id="fax-from"
                    className="input"
                    value={form.from}
                    onChange={(e) => setForm({ ...form, from: e.target.value })}
                    placeholder="First DID that takes fax"
                  />
                </div>
                <div className="field">
                  <label htmlFor="fax-recipient">Recipient name</label>
                  <input
                    id="fax-recipient"
                    className="input"
                    value={form.recipient_name}
                    onChange={(e) => setForm({ ...form, recipient_name: e.target.value })}
                    placeholder="Printed under TO on the cover"
                  />
                </div>
                <div className="field">
                  <label htmlFor="fax-subject">Subject</label>
                  <input
                    id="fax-subject"
                    className="input"
                    value={form.subject}
                    onChange={(e) => setForm({ ...form, subject: e.target.value })}
                    placeholder="What this transmission is"
                  />
                </div>
              </div>
              <div className="field" style={{ marginTop: 12 }}>
                <label htmlFor="fax-note">Cover message</label>
                <textarea
                  id="fax-note"
                  className="input"
                  rows={6}
                  value={form.note}
                  onChange={(e) => setForm({ ...form, note: e.target.value })}
                  placeholder="The text printed on the cover sheet."
                />
              </div>
              <div className="row" style={{ marginTop: 14, gap: 10, alignItems: 'center' }}>
                <button className="btn primary" type="submit" disabled={sending || readOnly}>
                  <Icon name="Send" size={15} /> {sending ? 'Sending…' : 'Send fax'}
                </button>
                <span className="tiny muted">
                  {readOnly
                    ? 'A read-only session can read the history but not send.'
                    : 'The row is stored before the gateway is called, so a failed send can be retried.'}
                </span>
              </div>
            </form>
          </div>
        </div>
      )}

      {tab !== 'compose' && (
        <div className="card">
          <div className="card-head">
            <div className="grow">
              <h3>{tab === 'outbox' ? 'Outbox' : 'Inbox'}</h3>
              <p>
                {list?.provider && !list.provider.live
                  ? 'No gateway is configured, so sends are simulated and nothing leaves this host.'
                  : list?.provider?.live
                    ? 'Sends go to the configured gateway; the stored PDF is what was transmitted.'
                    : 'Reading the history.'}
              </p>
            </div>
            <button className="btn" onClick={() => reload(tab === 'outbox' ? 'outbound' : 'inbound')}>
              <Icon name="RefreshCw" size={14} /> Refresh
            </button>
          </div>
          <div className="card-body">
            {loading ? (
              <div className="tiny muted">Loading…</div>
            ) : rows.length === 0 ? (
              <div className="tiny muted">
                Nothing here yet. {tab === 'outbox' ? 'A sent fax appears immediately.' : 'Inbound faxes arrive from the switch.'}
              </div>
            ) : (
              <div className="table-wrap">
                <table className="table">
                  <thead>
                    <tr>
                      <th>When</th>
                      <th>{tab === 'outbox' ? 'To' : 'From'}</th>
                      <th>Subject</th>
                      <th className="num">Pages</th>
                      <th>Status</th>
                      <th>Delivery</th>
                      <th />
                    </tr>
                  </thead>
                  <tbody>
                    {rows.map((row) => (
                      <tr key={row.id}>
                        <td className="tiny muted">{stamp(row.created_at)}</td>
                        <td className="mono">{tab === 'outbox' ? row.to_number || row.did : row.from_number || row.did}</td>
                        <td className="rowtitle">{row.subject || <span className="muted">(no subject)</span>}</td>
                        <td className="num">{row.pages}</td>
                        <td><StatusBadge status={row.status} /></td>
                        <td className="tiny muted">{row.delivery || '—'}</td>
                        <td>
                          <div className="actions">
                            <a className="btn ghost" href={`/api/fax/${row.id}/document`} title="Download the stored document">
                              <Icon name="Download" size={14} />
                            </a>
                            {tab === 'outbox' && row.status === 'failed' && (
                              <button className="btn ghost" onClick={() => resend(row.id)} title="Send it again">
                                <Icon name="RefreshCw" size={14} />
                              </button>
                            )}
                          </div>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </div>
        </div>
      )}
    </div>
  );
}
