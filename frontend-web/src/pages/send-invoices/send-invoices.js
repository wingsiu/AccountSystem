import React, { useCallback, useEffect, useMemo, useState } from 'react';
import './send-invoices.css';
import InvoicePdfViewer from '../../components/InvoicePdfViewer';
import { invoiceSendService } from '../../services';
import {
  copyToClipboard,
  cycleWhatsAppSendMode,
  getWhatsAppSendMode,
  isMobileDevice,
  assertPdfBlob,
  openWhatsApp,
  parseApiError,
  savePdfBlob,
  sendModeLabel,
  buildWhatsAppLinks,
} from '../../utils/whatsapp';

const hkOffsetDateISO = (dayOffset) => {
  const d = new Date();
  d.setDate(d.getDate() + dayOffset);
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Hong_Kong',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).formatToParts(d);
  const y = parts.find((p) => p.type === 'year')?.value;
  const m = parts.find((p) => p.type === 'month')?.value;
  const day = parts.find((p) => p.type === 'day')?.value;
  return `${y}-${m}-${day}`;
};

const daysAgoISO = (n) => hkOffsetDateISO(-n);
const hkTomorrowISO = () => hkOffsetDateISO(1);

const pad2 = (n) => String(n).padStart(2, '0');

const hkDateParts = () => {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Hong_Kong',
    year: 'numeric',
    month: 'numeric',
    day: 'numeric',
  }).formatToParts(new Date());
  return {
    year: Number(parts.find((p) => p.type === 'year')?.value),
    month: Number(parts.find((p) => p.type === 'month')?.value),
    day: Number(parts.find((p) => p.type === 'day')?.value),
  };
};

/** On/after 20th HK → next month (e.g. 25 Mar → 4); before 20th → current month. */
const defaultBillingMonth = () => {
  const { month, day } = hkDateParts();
  if (day >= 20) return month === 12 ? 1 : month + 1;
  return month;
};

/** Latest calendar year for billing month M (active month may be next month on/after the 20th). */
const yearForBillingMonth = (month) => {
  const { year, month: current, day } = hkDateParts();
  const active = day >= 20 ? (current === 12 ? 1 : current + 1) : current;
  const activeYear = day >= 20 && current === 12 ? year + 1 : year;
  if (month === active) return activeYear;
  if (month <= current) return year;
  return year - 1;
};

/**
 * Created-date window that includes invoices for this lesson month.
 * Regular billing starts on the 20th of the previous month, but some invoices
 * (for example September lessons) are created two months earlier.
 */
const createdRangeForBillingMonth = (month) => {
  const year = yearForBillingMonth(month);
  let startMonth = month - 2;
  let startYear = year;
  while (startMonth < 1) {
    startMonth += 12;
    startYear -= 1;
  }
  return {
    from: `${startYear}-${pad2(startMonth)}-01`,
    to: hkTomorrowISO(),
    year,
  };
};

const monthHeading = (m) => `${m}月份學費`;

const SUMMER_HEADING = '暑期班學費';

const BILLING_MONTHS = Array.from({ length: 12 }, (_, i) => i + 1);

const fmtMoney = (n) => {
  const v = Number(n);
  if (!Number.isFinite(v)) return '—';
  return v.toLocaleString('en-US');
};

export default function SendInvoicesPage() {
  // Created-date window, plus lesson month (billing month). Picking a month widens this range.
  const [fromDate, setFromDate] = useState(() => daysAgoISO(14));
  const [toDate, setToDate] = useState(hkTomorrowISO);
  const [sentFilter, setSentFilter] = useState('unsent');
  const [waFilter, setWaFilter] = useState('all');
  const [billingMonth, setBillingMonth] = useState(() => defaultBillingMonth());
  const [messageHeading, setMessageHeading] = useState(() => monthHeading(defaultBillingMonth()));
  const [messageRemarks, setMessageRemarks] = useState('');
  const [earlyBird, setEarlyBird] = useState(false);
  const [debouncedHeading, setDebouncedHeading] = useState(() => monthHeading(defaultBillingMonth()));
  const [debouncedRemarks, setDebouncedRemarks] = useState('');
  const [debouncedEarlyBird, setDebouncedEarlyBird] = useState(false);
  const [invoices, setInvoices] = useState([]);
  const [summary, setSummary] = useState({ total: 0, with_whatsapp: 0, missing_whatsapp: 0, unsent: 0 });
  const [selected, setSelected] = useState({});
  const [expanded, setExpanded] = useState({});
  const [loading, setLoading] = useState(false);
  const [marking, setMarking] = useState(false);
  const [pdfBusyId, setPdfBusyId] = useState(null);
  const [pdfPreview, setPdfPreview] = useState(null);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [sendMode, setSendMode] = useState(() => getWhatsAppSendMode());
  /** Last invoice opened via Next: WA — advance through list in order. */
  const [lastNextWaId, setLastNextWaId] = useState(null);
  const onPhone = useMemo(() => isMobileDevice(), []);

  const load = useCallback(async () => {
    setLoading(true);
    setError('');
    setNotice('');
    try {
      const timeoutMs = 30000;
      const res = await Promise.race([
        invoiceSendService.getSendQueue({
          from: fromDate,
          to: toDate,
          sent: sentFilter,
          filter: waFilter,
          billing_month: billingMonth,
          billing_year: yearForBillingMonth(billingMonth),
          message_heading: debouncedEarlyBird ? undefined : (debouncedHeading.trim() || undefined),
          message_remarks: debouncedEarlyBird ? undefined : (debouncedRemarks.trim() || undefined),
          early_bird: debouncedEarlyBird ? '1' : undefined,
        }),
        new Promise((_, reject) =>
          setTimeout(() => reject(new Error(`Request timeout after ${Math.round(timeoutMs / 1000)}s`)), timeoutMs)
        ),
      ]);
      const rows = res.data?.invoices || [];
      setInvoices(rows);
      setSummary(res.data?.summary || { total: rows.length, with_whatsapp: 0, missing_whatsapp: 0, unsent: rows.length });
      const sel = {};
      rows.forEach((inv) => {
        if (!inv.invoice_sent_at && (inv.wa_app_link || inv.wa_link || inv.wa_web_link)) {
          sel[inv.transaction_id] = true;
        }
      });
      setSelected(sel);
      setLastNextWaId(null);
    } catch (err) {
      setInvoices([]);
      setError(err?.response?.data?.reason || err?.message || 'Failed to load invoices');
    } finally {
      setLoading(false);
    }
  }, [fromDate, toDate, sentFilter, waFilter, billingMonth, debouncedHeading, debouncedRemarks, debouncedEarlyBird]);

  useEffect(() => {
    const t = setTimeout(() => {
      setDebouncedHeading(messageHeading);
      setDebouncedRemarks(messageRemarks);
      setDebouncedEarlyBird(earlyBird);
    }, 400);
    return () => clearTimeout(t);
  }, [messageHeading, messageRemarks, earlyBird]);

  const handleEarlyBirdChange = (checked) => {
    setEarlyBird(checked);
    setDebouncedEarlyBird(checked);
    if (checked) {
      setMessageHeading(SUMMER_HEADING);
      setDebouncedHeading(SUMMER_HEADING);
      setMessageRemarks('');
      setDebouncedRemarks('');
    } else {
      const heading = monthHeading(billingMonth);
      setMessageHeading(heading);
      setDebouncedHeading(heading);
    }
  };

  const waWebLink = (inv) =>
    buildWhatsAppLinks(inv.whatsapp, inv.message)?.web || inv.wa_web_link;

  useEffect(() => {
    load();
  }, [load]);

  const selectedIds = useMemo(
    () => invoices.filter((inv) => selected[inv.transaction_id]).map((inv) => inv.transaction_id),
    [invoices, selected]
  );

  const toggleAll = (checked) => {
    const next = {};
    if (checked) {
      invoices.forEach((inv) => {
        if (inv.wa_app_link || inv.wa_link || inv.wa_web_link) next[inv.transaction_id] = true;
      });
    }
    setSelected(next);
  };

  const copyMessage = async (text) => {
    try {
      await navigator.clipboard.writeText(text);
      setNotice('Message copied.');
    } catch {
      setError('Could not copy — select and copy manually.');
    }
  };

  const markOneSent = async (inv) => {
    setMarking(true);
    setError('');
    try {
      await invoiceSendService.markSent(inv.transaction_id, true);
      setNotice(`Marked invoice #${inv.transaction_id} as sent.`);
      await load();
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Failed to mark sent');
    } finally {
      setMarking(false);
    }
  };

  const markSelectedSent = async () => {
    if (selectedIds.length === 0) return;
    const msg = `Mark ${selectedIds.length} invoice(s) as sent via WhatsApp?`;
    if (!window.confirm(msg)) return;
    setMarking(true);
    setError('');
    try {
      const res = await invoiceSendService.batchMarkSent(selectedIds, true);
      const n = res.data?.updated ?? selectedIds.length;
      setNotice(`Marked ${n} invoice(s) as sent.`);
      await load();
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Batch mark failed');
    } finally {
      setMarking(false);
    }
  };

  const applyEarlyBirdDiscount = async () => {
    const explicitSelection = selectedIds.length > 0;
    const targets = explicitSelection
      ? selectedIds
      : invoices.filter((i) => i.summer_eligible && !i.early_bird_applied).map((i) => i.transaction_id);
    if (targets.length === 0) {
      setError(
        explicitSelection
          ? 'No invoices selected.'
          : 'Select invoices, or ensure summer invoices (Jul+Aug, >5 lessons) are in the list.'
      );
      return;
    }
    const msg = explicitSelection
      ? `Apply early bird −$100 (“Early bird discount”) to ${targets.length} selected invoice(s)?`
      : `Apply early bird −$100 (“Early bird discount”) to ${targets.length} summer invoice(s)?\n` +
        `Only summer invoices (July + August lessons, more than 5) will be updated.`;
    if (!window.confirm(msg)) return;
    setMarking(true);
    setError('');
    try {
      // Selected rows are the target — do not re-filter them away as non-summer.
      const res = await invoiceSendService.applyEarlyBird(targets, {
        summerOnly: !explicitSelection,
      });
      const n = res.data?.updated ?? 0;
      setNotice(`Applied early bird −$100 to ${n} invoice(s). PDF net updated.`);
      await load();
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Apply early bird failed');
    } finally {
      setMarking(false);
    }
  };

  const fetchPdfBlob = async (transactionId) => {
    const res = await invoiceSendService.downloadPdf(transactionId, {
      timeout: 120000,
    });
    const blob = res.data;
    await assertPdfBlob(blob);
    return blob;
  };

  const showPdfPreview = (blob, transactionId, studentName, anchorEl) => {
    if (anchorEl?.scrollIntoView) {
      anchorEl.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
    }
    const anchorRect = anchorEl?.getBoundingClientRect?.() || null;
    setPdfPreview({
      blob,
      transactionId,
      title: studentName
        ? `Invoice #${transactionId} — ${studentName}`
        : `Invoice #${transactionId}`,
      anchorRect,
    });
  };

  const downloadPdf = async (transactionId, studentName, anchorEl) => {
    setPdfBusyId(transactionId);
    setError('');
    setNotice(`Generating PDF #${transactionId}…`);
    try {
      const blob = await fetchPdfBlob(transactionId);
      if (onPhone) {
        savePdfBlob(blob, transactionId);
        setNotice(`Saved invoice-${transactionId}.pdf to Downloads.`);
      } else {
        showPdfPreview(blob, transactionId, studentName, anchorEl);
        setNotice(`Preview open — use Print or Download in the viewer.`);
      }
      return `invoice-${transactionId}.pdf`;
    } catch (err) {
      const msg = await parseApiError(err, 'PDF download failed');
      setError(msg);
      throw err;
    } finally {
      setPdfBusyId(null);
    }
  };

  const hasWa = (inv) => Boolean(inv.wa_app_link || inv.wa_link || inv.wa_web_link);

  const waQueue = useMemo(
    () => invoices.filter((inv) => !inv.invoice_sent_at && hasWa(inv)),
    [invoices]
  );

  const findNextUnsentWithWa = () => {
    if (waQueue.length === 0) return null;
    if (!lastNextWaId) return waQueue[0];
    const i = waQueue.findIndex((inv) => inv.transaction_id === lastNextWaId);
    if (i < 0) return waQueue[0];
    if (i < waQueue.length - 1) return waQueue[i + 1];
    return waQueue[0];
  };

  /** Open WhatsApp and copy message only (no PDF). */
  const openWaOnly = async (inv) => {
    if (loading) return;
    if (!hasWa(inv)) {
      setError('No WhatsApp number for this student.');
      return;
    }
    const tid = inv.transaction_id;
    const mode = getWhatsAppSendMode();
    const forceWeb = mode === 'web';

    setError('');
    setNotice('');

    const openedApp = openWhatsApp(inv, { forceWeb: forceWeb || onPhone });
    const copied = await copyToClipboard(inv.message);

    if (!openedApp && !forceWeb && !onPhone) {
      setNotice(
        `#${tid}: WhatsApp popup blocked. ${copied ? 'Message copied — open chat and paste.' : ''}`
      );
    } else {
      setNotice(
        `#${tid}: WhatsApp open. ${copied ? 'Message copied — paste in chat. ' : ''}Send PDF later if they reply to request it.`
      );
    }
  };

  const prepareManualSend = async (inv, anchorEl) => {
    if (loading) return;
    if (!hasWa(inv)) {
      setError('No WhatsApp number for this student.');
      return;
    }
    const tid = inv.transaction_id;
    const mode = getWhatsAppSendMode();
    const forceWeb = mode === 'web';
    const filename = `invoice-${tid}.pdf`;

    setError('');
    setNotice('');
    setPdfBusyId(tid);

    // Must open WhatsApp in the same click turn — before any await (popup / iOS gesture).
    const openedApp = openWhatsApp(inv, { forceWeb: forceWeb || onPhone });
    // PDF preview is optional; actual reliable path is the download triggered by savePdfBlob().
    if (!openedApp && !forceWeb && !onPhone) {
      // If WhatsApp didn't open (popup blocked), we keep the page so PDF download still happens.
      setNotice(`WhatsApp popup blocked — generating PDF #${tid}. Open WhatsApp manually, then paste the copied message.`);
    } else {
      setNotice(`Generating PDF #${tid}…`);
    }

    try {
      const blob = await fetchPdfBlob(tid);
      const copied = await copyToClipboard(inv.message);

      if (onPhone) {
        savePdfBlob(blob, tid);
        setNotice(
          `#${tid}: WhatsApp should be open. ${copied ? 'Message copied — paste in chat. ' : ''}(2) Tap 📎 → Document → Downloads → ${filename}. (3) Mark sent when done.`
        );
      } else if (forceWeb) {
        savePdfBlob(blob, tid);
        setNotice(
          `#${tid}: WhatsApp Web opened. Attach Downloads/${filename} (📎). ${copied ? 'Message copied.' : ''}`
        );
      } else {
        showPdfPreview(blob, tid, inv.student_name, anchorEl);
        setNotice(
          `#${tid}: WhatsApp + PDF viewer open. ${copied ? 'Message copied. ' : ''}Use Download then attach in WhatsApp, or drag from preview.`
        );
      }
    } catch (err) {
      const msg = await parseApiError(err, 'PDF download failed');
      if (err?.response?.status === 401) {
        setError(`${msg} — please log in again.`);
      } else {
        setError(msg);
      }
    } finally {
      setPdfBusyId(null);
    }
  };

  const cycleSendMode = () => {
    const next = cycleWhatsAppSendMode();
    setSendMode(next);
    const hints = {
      app: onPhone ? 'Opens WhatsApp + saves PDF for 📎 attach.' : 'WhatsApp Desktop + PDF tab — drag onto chat.',
      web: 'WhatsApp Web + attach PDF from Downloads.',
    };
    setNotice(`Send mode: ${sendModeLabel(next)}. ${hints[next]}`);
  };

  const openNextWa = async () => {
    const next = findNextUnsentWithWa();
    if (!next) {
      setError('No invoice with WhatsApp link in this list.');
      return;
    }
    setLastNextWaId(next.transaction_id);
    const row = document.querySelector(`[data-invoice-id="${next.transaction_id}"]`);
    row?.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
    await openWaOnly(next);
  };

  return (
    <section className="card send-invoices-workspace accounts-workspace">
      <div className="workspace-head">
        <div>
          <h2>Send Invoices (WhatsApp)</h2>
          <p>
            On iPhone use <strong>WA + PDF</strong> only (Share PDF removed — iOS blocks it). On Mac: WA + PDF → drag PDF onto WhatsApp.
          </p>
        </div>
        <div className="workspace-tools">
          <select
            className="filter-select billing-month-select"
            value={billingMonth}
            onChange={(e) => {
              const m = Number(e.target.value);
              const range = createdRangeForBillingMonth(m);
              setBillingMonth(m);
              setFromDate(range.from);
              setToDate(range.to);
              // Earlier months are usually already marked sent; show them so they can be resent.
              setSentFilter(m === defaultBillingMonth() ? 'unsent' : 'all');
              if (!earlyBird) {
                const heading = monthHeading(m);
                setMessageHeading(heading);
                setDebouncedHeading(heading);
              }
            }}
            title="Lesson month. Also sets the created-date range so you can resend an earlier month."
          >
            {BILLING_MONTHS.map((m) => (
              <option key={m} value={m}>
                {m}月份
              </option>
            ))}
          </select>
          <input className="search-input" type="date" value={fromDate} onChange={(e) => setFromDate(e.target.value)} title="From" />
          <span className="date-sep">–</span>
          <input className="search-input" type="date" value={toDate} onChange={(e) => setToDate(e.target.value)} title="To" />
          <select
            className="filter-select"
            value={sentFilter}
            onChange={(e) => setSentFilter(e.target.value)}
            title="Filter by Mark sent"
          >
            <option value="unsent">未標記發送</option>
            <option value="sent">已標記發送</option>
            <option value="all">全部（含已標記）</option>
          </select>
          <select
            className="filter-select"
            value={waFilter}
            onChange={(e) => setWaFilter(e.target.value)}
            title="Filter by WhatsApp number"
          >
            <option value="all">全部 WhatsApp</option>
            <option value="has_wa">有 WhatsApp</option>
            <option value="missing_wa">無 WhatsApp</option>
          </select>
          <button type="button" className="refresh-btn" onClick={load} disabled={loading}>
            {loading ? 'Loading…' : 'Refresh'}
          </button>
        </div>
      </div>

      <div className="message-compose-bar">
        <label className="early-bird-checkbox compose-field">
          <input
            type="checkbox"
            checked={earlyBird}
            onChange={(e) => handleEarlyBirdChange(e.target.checked)}
          />
          <span>Early bird 早鳥優惠 (暑期班)</span>
        </label>
        <label className="compose-field compose-heading">
          <span>Message heading</span>
          <input
            type="text"
            className="search-input"
            value={messageHeading}
            onChange={(e) => setMessageHeading(e.target.value)}
            placeholder={earlyBird ? SUMMER_HEADING : monthHeading(billingMonth)}
            disabled={earlyBird}
          />
        </label>
        {!earlyBird && (
          <label className="compose-field compose-remarks">
            <span>Remarks (included in WhatsApp message)</span>
            <textarea
              className="remarks-input"
              value={messageRemarks}
              onChange={(e) => setMessageRemarks(e.target.value)}
              rows={3}
              placeholder="Optional extra text for all messages…"
            />
          </label>
        )}
        {earlyBird && (
          <div className="compose-field compose-remarks early-bird-hint">
            <span>Remarks (auto per student)</span>
            <p>
              Amount line: <code>金額 Amount: HK$XXXX(19/7 前付款只需$YYYY)</code> ($100 off).
              Remarks by form — e.g. P1: 原價$1296四堂，新價是$1332。 / F.2: 原價$1368四堂，新價是$1404。
              (F.1 only: no price change, promo only.)
            </p>
            <p>
              To write the discount on the invoice (PDF / net): select summer invoices, then{' '}
              <strong>Apply −$100</strong> below. Preset: minus $100, remarks “Early bird discount”.
              Qualifies when July + August lessons &gt; 5.
            </p>
          </div>
        )}
        {loading && (
          <span className="compose-loading">Updating messages…</span>
        )}
      </div>

      <div className="send-banner">
        <strong>PDF only</strong> opens an in-app viewer (Print / Download). <strong>WA + PDF</strong> opens WhatsApp and the same viewer on Mac.
      </div>

      <div className="status-note send-toolbar">
        <span>Total: {summary.total}</span>
        <span>With WA: {summary.with_whatsapp}</span>
        <span>Missing WA: {summary.missing_whatsapp}</span>
        <span>Unsent: {summary.unsent}</span>
        <label className="select-all-label">
          <input
            type="checkbox"
            checked={
              selectedIds.length > 0 &&
              selectedIds.length === invoices.filter((i) => i.wa_app_link || i.wa_link || i.wa_web_link).length
            }
            onChange={(e) => toggleAll(e.target.checked)}
          />
          Select all with WA
        </label>
        <button
          type="button"
          className="batch-mark-btn"
          disabled={marking || selectedIds.length === 0}
          onClick={markSelectedSent}
        >
          {marking ? '…' : `Mark sent (${selectedIds.length})`}
        </button>
        <button
          type="button"
          className="batch-mark-btn early-bird-apply-btn"
          disabled={marking || loading}
          title="Apply −$100 to selected invoices (or all summer-eligible if none selected)"
          onClick={applyEarlyBirdDiscount}
        >
          {marking ? '…' : `Apply −$100 early bird${selectedIds.length ? ` (${selectedIds.length})` : ''}`}
        </button>
        <button
          type="button"
          className="wa-manual-btn"
          disabled={Boolean(pdfBusyId) || loading}
          onClick={openNextWa}
        >
          Next: WA
        </button>
        <button
          type="button"
          className="fill-phone-btn"
          title="Desktop (drag PDF) → Browser → Share on phone only"
          onClick={cycleSendMode}
        >
          Send: {sendModeLabel(sendMode)}
        </button>
        {notice && <span className="success-text">{notice}</span>}
        {error && <span className="error-text">{error}</span>}
      </div>

      <div className="invoice-list">
        {invoices.map((inv) => {
          const rowHasWa = hasWa(inv);
          const sent = Boolean(inv.invoice_sent_at);
          const isOpen = expanded[inv.transaction_id];
          return (
            <article
              key={inv.transaction_id}
              data-invoice-id={inv.transaction_id}
              className={`invoice-card ${sent ? 'is-sent' : ''} ${rowHasWa ? 'has-wa' : 'no-wa'}`}
            >
              <div className="invoice-card-head">
                <label className="inv-check">
                  <input
                    type="checkbox"
                    disabled={!rowHasWa}
                    checked={Boolean(selected[inv.transaction_id])}
                    onChange={(e) =>
                      setSelected((p) => ({ ...p, [inv.transaction_id]: e.target.checked }))
                    }
                  />
                </label>
                <div className="inv-main">
                  <h3>
                    #{inv.transaction_id} — {inv.student_name}
                    {inv.chi_name ? <span className="chi"> ({inv.chi_name})</span> : null}
                  </h3>
                  <div className="inv-meta">
                    <span>Created {inv.created_at || '—'}</span>
                    <span>Due {inv.due_date || '—'}</span>
                    <span>{inv.lesson_count} lesson(s)</span>
                    <span>HK${fmtMoney(inv.net)}</span>
                    {inv.discount ? <span>{inv.discount}</span> : null}
                    {inv.summer_eligible ? (
                      <span className="summer-badge" title="July + August lessons, more than 5">
                        Summer{inv.jul_aug_lesson_count ? ` (${inv.jul_aug_lesson_count})` : ''}
                      </span>
                    ) : null}
                    {inv.early_bird_applied ? (
                      <span className="early-bird-badge">−$100 early bird</span>
                    ) : null}
                    {inv.whatsapp ? <span>WA {inv.whatsapp}</span> : <span className="warn">No WhatsApp</span>}
                    {sentFilter !== 'unsent' && (
                      <span className={inv.pay_status ? 'paid-badge' : 'warn'}>
                        {inv.pay_status === 2 ? '已入帳' : inv.pay_status === 1 ? '已付' : '未付'}
                      </span>
                    )}
                    {sent && <span className="sent-badge">Sent {inv.invoice_sent_at}</span>}
                  </div>
                </div>
                <div className="inv-actions">
                  <button type="button" className="fill-phone-btn" onClick={() => copyMessage(inv.message)}>
                    Copy
                  </button>
                  {rowHasWa && (
                    <button
                      type="button"
                      className="wa-manual-btn"
                      disabled={loading || pdfBusyId === inv.transaction_id}
                      title={onPhone ? 'Opens WhatsApp app + saves PDF' : 'Desktop: WhatsApp + PDF tab'}
                      onClick={(e) => prepareManualSend(inv, e.currentTarget)}
                    >
                      {pdfBusyId === inv.transaction_id ? '…' : 'WA + PDF'}
                    </button>
                  )}
                  <button
                    type="button"
                    className="fill-phone-btn"
                    disabled={pdfBusyId === inv.transaction_id}
                    onClick={(e) =>
                      downloadPdf(inv.transaction_id, inv.student_name, e.currentTarget).catch(
                        async (err) => setError(await parseApiError(err, 'PDF download failed'))
                      )
                    }
                  >
                    {pdfBusyId === inv.transaction_id ? '…' : 'PDF only'}
                  </button>
                  {rowHasWa && (
                    <button
                      type="button"
                      className="wa-open-btn"
                      disabled={loading}
                      onClick={() => openWaOnly(inv)}
                    >
                      Open WA
                    </button>
                  )}
                  {rowHasWa && waWebLink(inv) && sendMode === 'app' && (
                    <a
                      className="fill-phone-btn wa-web-fallback"
                      href={waWebLink(inv)}
                      target="_blank"
                      rel="noopener noreferrer"
                      title="Use if WhatsApp Desktop did not open"
                    >
                      WA web
                    </a>
                  )}
                  {!sent && (
                    <button
                      type="button"
                      className="batch-mark-btn"
                      disabled={marking}
                      onClick={() => markOneSent(inv)}
                    >
                      Mark sent
                    </button>
                  )}
                  <button
                    type="button"
                    className="refresh-btn"
                    onClick={() =>
                      setExpanded((p) => ({ ...p, [inv.transaction_id]: !p[inv.transaction_id] }))
                    }
                  >
                    {isOpen ? 'Hide' : 'Message'}
                  </button>
                </div>
              </div>
              {isOpen && <pre className="message-preview">{inv.message}</pre>}
            </article>
          );
        })}
        {!loading && invoices.length === 0 && (
          <p className="empty-hint">
            No invoices for this lesson month and created-date range.
            {sentFilter === 'unsent' ? ' Use 全部（含已標記） to resend invoices already marked sent, including paid ones.' : ''}
          </p>
        )}
      </div>

      {pdfPreview && (
        <InvoicePdfViewer
          blob={pdfPreview.blob}
          transactionId={pdfPreview.transactionId}
          title={pdfPreview.title}
          anchorRect={pdfPreview.anchorRect}
          onClose={() => setPdfPreview(null)}
        />
      )}
    </section>
  );
}
