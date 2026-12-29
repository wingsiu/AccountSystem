import React, { useCallback, useEffect, useMemo, useState } from 'react';
import './receipt-backfill.css';
import { paymentsService, receiptBackfillService } from '../../services';

const PAY_STATUS = {
  0: '未付',
  1: '已付未入公司帳',
  2: '已入公司銀行',
};

const BANK = { 0: '公司銀行', 1: '私人帳' };

function mapPaymentRow(p, reason = 'search') {
  return {
    transaction_id: p.transaction_id,
    student_name: p.student_name,
    net: Math.ceil(Number(p.net) || 0),
    final_price: p.final_price != null ? Math.ceil(Number(p.final_price)) : undefined,
    minus: p.minus != null ? Number(p.minus) : 0,
    month: p.month,
    pay_status: p.pay_status,
    pay_date: p.pay_date,
    class: p.class,
    remarks: p.remarks,
    receipt_ref: p.receipt_ref,
    score: null,
    reasons: [reason],
  };
}

/** Expected pay amount for sum-check (after optional early bird −$100). */
function payAmountForMatch(m, earlyBird) {
  const net = Number(m?.net) || 0;
  const minus = Number(m?.minus) || 0;
  const alreadyEB =
    Math.abs(minus - 100) < 0.01 || /early bird discount/i.test(String(m?.remarks || ''));
  const wantEB = Boolean(earlyBird || m?.needs_early_bird);
  if (!wantEB) return net;
  if (alreadyEB) return net;
  if (m?.final_price != null) return Math.max(0, Number(m.final_price) - 100);
  // Search rows often lack final_price — treat current net as list price before discount.
  return Math.max(0, net - 100);
}

function confirmedIdsOf(item) {
  if (!item) return [];
  const ids = item.confirmed_transaction_ids || [];
  const out = [];
  const seen = new Set();
  for (const raw of ids.length ? ids : item.confirmed_transaction_id ? [item.confirmed_transaction_id] : []) {
    const n = Number(raw);
    if (!n || seen.has(n)) continue;
    seen.add(n);
    out.push(n);
  }
  return out;
}


export default function ReceiptBackfillPage() {
  const [status, setStatus] = useState(null);
  const [manifest, setManifest] = useState(null);
  const [index, setIndex] = useState(0);
  const [loading, setLoading] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [selectedTxs, setSelectedTxs] = useState([]);
  const [payDate, setPayDate] = useState('');
  const [bank, setBank] = useState('0');
  const [markPaid, setMarkPaid] = useState(true);
  const [earlyBird, setEarlyBird] = useState(false);
  const [filter, setFilter] = useState('pending'); // pending | all | done | no_match
  const [imgBlobUrl, setImgBlobUrl] = useState(null);
  const [studentSearch, setStudentSearch] = useState('');
  const [searchResults, setSearchResults] = useState([]);
  const [searching, setSearching] = useState(false);
  const [searchError, setSearchError] = useState('');
  const [linkedMatches, setLinkedMatches] = useState([]);
  const [linkedLoading, setLinkedLoading] = useState(false);
  const [amountOverride, setAmountOverride] = useState('');
  const [ebAmountMatches, setEbAmountMatches] = useState([]);
  const [ebAmountLoading, setEbAmountLoading] = useState(false);
  const [liveOcrMatches, setLiveOcrMatches] = useState([]);
  const [liveOcrLoading, setLiveOcrLoading] = useState(false);
  const [payeeName, setPayeeName] = useState('');

  const load = useCallback(async () => {
    setLoading(true);
    setError('');
    try {
      const [st, man] = await Promise.all([
        receiptBackfillService.status(),
        receiptBackfillService.manifest().catch((e) => {
          if (e?.response?.status === 404) return { data: null };
          throw e;
        }),
      ]);
      setStatus(st.data);
      setManifest(man.data);
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Load failed');
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  const items = manifest?.items || [];
  const filtered = useMemo(() => {
    if (filter === 'all') return items.map((it, i) => ({ it, i }));
    if (filter === 'done') return items.map((it, i) => ({ it, i })).filter(({ it }) => it.done || it.status === 'done');
    if (filter === 'no_match') {
      return items.map((it, i) => ({ it, i })).filter(({ it }) => !it.done && it.status === 'no_match');
    }
    return items.map((it, i) => ({ it, i })).filter(({ it }) => !it.done && it.status !== 'done');
  }, [items, filter]);

  const current = filtered[Math.min(index, Math.max(0, filtered.length - 1))] || null;
  const item = current?.it;
  const realIndex = current?.i ?? 0;

  useEffect(() => {
    if (!item) return;
    const confirmed = confirmedIdsOf(item);
    // Prefer confirmed; otherwise only auto-pick an invoice that is still free
    // (not already claimed by another backfill photo).
    const claimed = new Set();
    for (const it of items) {
      if (it.file === item.file) continue;
      if (!(it.done || it.status === 'done')) continue;
      for (const id of confirmedIdsOf(it)) claimed.add(id);
    }
    const freeTop = (item.matches || []).find(
      (m) => m?.transaction_id && !claimed.has(Number(m.transaction_id))
    );
    setSelectedTxs(
      confirmed.length
        ? confirmed
        : freeTop?.transaction_id
          ? [Number(freeTop.transaction_id)]
          : []
    );
    setPayDate(item.date || freeTop?.pay_date || '');
    setBank('0');
    setMarkPaid(true);
    setEarlyBird(Boolean(freeTop?.needs_early_bird || item.needs_early_bird));
    setPayeeName('');
    setStudentSearch('');
    setSearchResults([]);
    setSearchError('');
    setLinkedMatches([]);
    setAmountOverride(item.amount != null ? String(item.amount) : '');
    setEbAmountMatches([]);
    setLiveOcrMatches([]);
  }, [item?.file]); // eslint-disable-line react-hooks/exhaustive-deps

  // Refresh OCR candidate rows from live DB (old app / Payments edits won't be in manifest).
  useEffect(() => {
    const raw = item?.matches || [];
    if (!item?.file || raw.length === 0) {
      setLiveOcrMatches([]);
      setLiveOcrLoading(false);
      return undefined;
    }
    let cancelled = false;
    setLiveOcrLoading(true);
    (async () => {
      try {
        const rows = await Promise.all(
          raw.map(async (m) => {
            const tid = Number(m.transaction_id);
            if (!tid) return m;
            try {
              const res = await paymentsService.list({
                search: String(tid),
                from: '2026-01-01',
                to: new Date().toISOString().slice(0, 10),
                month_from: '26-01-01',
              });
              const hit = (res.data?.payments || []).find((p) => Number(p.transaction_id) === tid);
              if (!hit) return { ...m, stale: true };
              const live = mapPaymentRow(hit, 'live');
              return {
                ...m,
                ...live,
                // keep scan ranking / hints
                score: m.score,
                reasons: m.reasons,
                needs_early_bird: m.needs_early_bird,
                early_bird_pay: m.early_bird_pay,
                summer_eligible: m.summer_eligible ?? live.summer_eligible,
                final_price:
                  live.final_price != null
                    ? live.final_price
                    : m.final_price != null
                      ? m.final_price
                      : undefined,
              };
            } catch {
              return m;
            }
          })
        );
        if (!cancelled) setLiveOcrMatches(rows);
      } catch {
        if (!cancelled) setLiveOcrMatches(raw);
      } finally {
        if (!cancelled) setLiveOcrLoading(false);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [item?.file, JSON.stringify((item?.matches || []).map((m) => m.transaction_id))]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    let revoked = false;
    let url = null;
    setImgBlobUrl(null);
    if (!item?.file) return undefined;
    (async () => {
      try {
        const res = await receiptBackfillService.fetchImageBlob(item.file);
        url = URL.createObjectURL(res.data);
        if (!revoked) setImgBlobUrl(url);
        else URL.revokeObjectURL(url);
      } catch {
        if (!revoked) setImgBlobUrl(null);
      }
    })();
    return () => {
      revoked = true;
      if (url) URL.revokeObjectURL(url);
    };
  }, [item?.file]);

  // Load full invoice details for confirmed links (done items / empty OCR).
  useEffect(() => {
    const ids = confirmedIdsOf(item);
    if (!ids.length) {
      setLinkedMatches([]);
      setLinkedLoading(false);
      return undefined;
    }
    let cancelled = false;
    setLinkedLoading(true);
    (async () => {
      try {
        const rows = await Promise.all(
          ids.map(async (tid) => {
            const res = await paymentsService.list({
              search: String(tid),
              from: '2026-01-01',
              to: new Date().toISOString().slice(0, 10),
              month_from: '26-01-01',
            });
            const hit = (res.data?.payments || []).find((p) => Number(p.transaction_id) === tid);
            return hit ? mapPaymentRow(hit, 'linked') : null;
          })
        );
        if (!cancelled) setLinkedMatches(rows.filter(Boolean));
      } catch {
        if (!cancelled) setLinkedMatches([]);
      } finally {
        if (!cancelled) setLinkedLoading(false);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [item?.file, item?.confirmed_transaction_id, JSON.stringify(item?.confirmed_transaction_ids)]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    const q = studentSearch.trim();
    if (q.length < 1) {
      setSearchResults([]);
      setSearchError('');
      setSearching(false);
      return undefined;
    }
    let cancelled = false;
    setSearching(true);
    setSearchError('');
    const t = setTimeout(async () => {
      try {
        const res = await paymentsService.list({
          search: q,
          from: '2026-01-01',
          to: new Date().toISOString().slice(0, 10),
          month_from: '26-01-01',
        });
        if (cancelled) return;
        const rows = (res.data?.payments || [])
          .filter((p) => !p.has_receipt_photo)
          .map(mapPaymentRow);
        setSearchResults(rows);
        if (rows.length === 0) {
          setSearchError('');
        } else if (rows.length === 1) {
          setSelectedTxs([rows[0].transaction_id]);
          if (rows[0].pay_date) setPayDate(rows[0].pay_date);
          setMarkPaid(true);
          setEarlyBird(Boolean(rows[0].needs_early_bird));
        }
      } catch (err) {
        if (!cancelled) {
          setSearchResults([]);
          setSearchError(err?.response?.data?.reason || err?.message || 'Search failed');
        }
      } finally {
        if (!cancelled) setSearching(false);
      }
    }, 280);
    return () => {
      cancelled = true;
      clearTimeout(t);
    };
  }, [studentSearch]);

  // When Early bird is on: find invoices where pay ≈ OCR (= list − $100).
  useEffect(() => {
    if (!earlyBird || !item?.file) {
      setEbAmountMatches([]);
      setEbAmountLoading(false);
      return undefined;
    }
    const amt = amountOverride.trim() === '' ? null : Number(amountOverride);
    if (amt == null || !Number.isFinite(amt) || amt <= 0) {
      setEbAmountMatches([]);
      return undefined;
    }
    let cancelled = false;
    setEbAmountLoading(true);
    (async () => {
      try {
        const res = await paymentsService.list({
          from: '2026-01-01',
          to: new Date().toISOString().slice(0, 10),
          month_from: '26-01-01',
          amount: Math.round(amt),
          amount_mode: 'early_bird',
        });
        if (cancelled) return;
        const claimed = new Set();
        for (const it of items) {
          if (it.file === item.file) continue;
          if (!(it.done || it.status === 'done')) continue;
          for (const id of confirmedIdsOf(it)) claimed.add(id);
        }
        const rows = (res.data?.payments || [])
          .filter((p) => !p.has_receipt_photo)
          .map((p) => mapPaymentRow(p, 'early_bird_amount'))
          .filter((m) => !claimed.has(Number(m.transaction_id)));
        setEbAmountMatches(rows);
        if (rows.length === 1) {
          setSelectedTxs([rows[0].transaction_id]);
          if (rows[0].pay_date) setPayDate(rows[0].pay_date);
          else if (item.date) setPayDate(item.date);
          setMarkPaid(true);
        }
      } catch {
        if (!cancelled) setEbAmountMatches([]);
      } finally {
        if (!cancelled) setEbAmountLoading(false);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [earlyBird, amountOverride, item?.file]); // eslint-disable-line react-hooks/exhaustive-deps

  const go = (delta) => {
    setIndex((i) => Math.max(0, Math.min(filtered.length - 1, i + delta)));
  };

  const confirm = async () => {
    if (!item || selectedTxs.length === 0) {
      setError('Select at least one invoice (tick 2 for shared photo).');
      return;
    }
    if (sumMismatch) {
      setError(
        `Invoice sum ${selectedNetSum} ≠ photo OCR ${ocrAmount} — fix selection or early bird before confirm`
      );
      return;
    }

    const findRow = (id) =>
      displayMatches.find((x) => x.transaction_id === id) ||
      ocrMatches.find((x) => x.transaction_id === id) ||
      linkedMatches.find((x) => x.transaction_id === id) ||
      searchResults.find((x) => x.transaction_id === id);

    const invDates = selectedTxs
      .map((id) => {
        const m = findRow(id);
        return m?.pay_date ? `#${id} invoice pay ${m.pay_date}` : `#${id} (no pay_date yet)`;
      })
      .join('\n');

    const dateDiffs = selectedTxs
      .map((id) => {
        const m = findRow(id);
        if (!payDate || !m?.pay_date || m.pay_date === payDate) return null;
        return `#${id}: invoice ${m.pay_date} ≠ photo ${payDate}`;
      })
      .filter(Boolean);

    const ok = window.confirm(
      [
        'Confirm & attach receipt photo?',
        '',
        `File: ${item.file}`,
        `Pay date to write: ${payDate || '(required)'}`,
        `Invoices (${selectedTxs.length}):`,
        invDates,
        selectedNetSum > 0 ? `Sum: ${selectedNetSum}${ocrAmount != null ? ` · OCR ${ocrAmount}` : ''}` : null,
        earlyBird ? 'Early bird −$100 each' : null,
        markPaid ? 'Mark paid if unpaid' : null,
        dateDiffs.length
          ? `\n⚠ PAY DATE DIFFERENCE\n${dateDiffs.join('\n')}\nOK = use photo date ${payDate}.`
          : null,
      ]
        .filter(Boolean)
        .join('\n')
    );
    if (!ok) return;

    setSaving(true);
    setError('');
    setNotice('');
    try {
      await receiptBackfillService.confirm({
        file: item.file,
        transaction_ids: selectedTxs.map(Number),
        pay_date: payDate || undefined,
        bank: Number(bank),
        pay_type: 1,
        mark_paid: markPaid,
        early_bird: earlyBird,
        amount: ocrAmount != null ? ocrAmount : undefined,
        payee_name: payeeName.trim() || undefined,
      });
      const ids = selectedTxs.join(', #');
      setNotice(
        `Saved photo → invoice #${ids}${earlyBird ? ' (−$100 early bird each)' : ''}${
          payeeName.trim() ? ` · payee fingerprint “${payeeName.trim()}”` : ''
        }`
      );
      const nextIndex = Math.min(index, Math.max(0, filtered.length - 2));
      await load();
      setIndex(nextIndex);
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Confirm failed');
    } finally {
      setSaving(false);
    }
  };

  const skip = () => go(1);

  const ocrMatches = liveOcrMatches.length > 0 ? liveOcrMatches : item?.matches || [];
  const showSearchList = studentSearch.trim().length > 0;

  const claimedElsewhere = useMemo(() => {
    const set = new Set();
    const currentFile = item?.file;
    for (const it of items) {
      if (it.file === currentFile) continue;
      if (!(it.done || it.status === 'done')) continue;
      for (const id of confirmedIdsOf(it)) set.add(id);
    }
    return set;
  }, [items, item?.file]);

  const safeOcrMatches = useMemo(
    () => ocrMatches.filter((m) => !claimedElsewhere.has(Number(m.transaction_id))),
    [ocrMatches, claimedElsewhere]
  );

  const ocrAmountRaw = amountOverride.trim() === '' ? null : Number(amountOverride);
  const ocrAmount =
    ocrAmountRaw != null && Number.isFinite(ocrAmountRaw) ? ocrAmountRaw : null;

  const filterByOcrPay = (rows) => {
    if (ocrAmount == null) return rows;
    return rows.filter((m) => Math.abs(payAmountForMatch(m, earlyBird) - ocrAmount) <= 1);
  };

  // Prefer live linked invoice details when OCR list is empty (e.g. GIF).
  // Early bird on → prefer amount matches where pay = OCR (= list − 100).
  const displayMatches = showSearchList
    ? filterByOcrPay(searchResults)
    : linkedMatches.length > 0
      ? linkedMatches
      : earlyBird && ebAmountMatches.length > 0
        ? ebAmountMatches
        : earlyBird && ocrAmount != null
          ? filterByOcrPay(safeOcrMatches)
          : safeOcrMatches;

  const toggleMatch = (m) => {
    const tid = m.transaction_id;
    setSelectedTxs((prev) => {
      if (prev.includes(tid)) return prev.filter((x) => x !== tid);
      return [...prev, tid];
    });
    setPayDate(item?.date || m.pay_date || '');
    setMarkPaid(true);
    if (m.needs_early_bird) setEarlyBird(true);
  };

  const selectedNetSum = useMemo(() => {
    const byId = new Map(displayMatches.map((m) => [m.transaction_id, m]));
    for (const m of ocrMatches) byId.set(m.transaction_id, m);
    for (const m of linkedMatches) byId.set(m.transaction_id, m);
    for (const m of ebAmountMatches) byId.set(m.transaction_id, m);
    for (const m of searchResults) byId.set(m.transaction_id, m);
    return selectedTxs.reduce((sum, id) => sum + payAmountForMatch(byId.get(id), earlyBird), 0);
  }, [selectedTxs, displayMatches, ocrMatches, linkedMatches, ebAmountMatches, searchResults, earlyBird]);

  const sumMatchesOcr =
    ocrAmount != null && selectedNetSum > 0 && Math.abs(ocrAmount - selectedNetSum) <= 1;
  const sumMismatch =
    ocrAmount != null && selectedTxs.length > 0 && selectedNetSum > 0 && !sumMatchesOcr;

  const summary = useMemo(() => {
    const all = items;
    return {
      total: all.length,
      done: all.filter((x) => x.done || x.status === 'done').length,
      no_match: all.filter((x) => !x.done && x.status === 'no_match').length,
      review: all.filter((x) => !x.done && x.status === 'review').length,
      auto: all.filter((x) => !x.done && x.status === 'auto').length,
    };
  }, [items]);

  return (
    <section className="card receipt-backfill">
      <div className="workspace-head">
        <div>
          <h2>Receipt backfill</h2>
          <p>
            Folder: <code>{status?.folder || '…'}</code>
            {status ? ` · ${status.image_count} images` : ''}
            {manifest ? ` · scanned ${manifest.total}` : ' · run scan first'}
          </p>
          <p className="hint">
            Put photos in that folder, then run:{' '}
            <code>node scripts/receipt-backfill-scan.mjs</code>
            <br />
            Confirmed photos teach payer name / account masks (saved as{' '}
            <code>payer-fingerprints.json</code>) for easier rematch.
          </p>
        </div>
        <div className="workspace-tools">
          <select value={filter} onChange={(e) => { setFilter(e.target.value); setIndex(0); }}>
            <option value="pending">Pending</option>
            <option value="no_match">No match</option>
            <option value="done">Done</option>
            <option value="all">All</option>
          </select>
          <button type="button" onClick={load} disabled={loading}>
            {loading ? 'Loading…' : 'Refresh'}
          </button>
        </div>
      </div>

      {error && <p className="form-error">{error}</p>}
      {notice && <p className="form-notice">{notice}</p>}

      <p className="summary-line">
        Done {summary.done}/{summary.total} · review {summary.review} · auto {summary.auto} · no
        match {summary.no_match}
      </p>

      {!manifest && (
        <p className="empty-hint">
          No manifest yet. After photos are in the folder, run the scan script on this Mac, then
          Refresh.
        </p>
      )}

      {item && (
        <div className="backfill-grid">
          <div className="backfill-photo">
            <div className="backfill-nav">
              <button type="button" onClick={() => go(-1)} disabled={index <= 0}>
                ← Prev
              </button>
              <span>
                {index + 1} / {filtered.length} (file #{realIndex + 1})
              </span>
              <button type="button" onClick={() => go(1)} disabled={index >= filtered.length - 1}>
                Next →
              </button>
            </div>
            <p className="file-name">{item.file}</p>
            {item.note ? <p className="form-notice">{item.note}</p> : null}
            <p>
              Pay date (from photo): <strong>{item.date || '—'}</strong>
              {item.date_source === 'filename' ? ' · file name fallback' : ''}
              {item.file_date && item.file_date !== item.date
                ? ` · file ${item.file_date}`
                : ''}
              {' · '}status: {item.status}
            </p>
            <label>
              Photo amount (edit if OCR wrong)
              <input
                type="number"
                step="1"
                min="0"
                value={amountOverride}
                onChange={(e) => setAmountOverride(e.target.value)}
                placeholder={item.amount != null ? String(item.amount) : 'e.g. 2636'}
              />
            </label>
            {item.amount != null &&
              ocrAmount != null &&
              Number(item.amount) !== ocrAmount && (
              <p className="search-hint">
                OCR scanned {item.amount} — using override {ocrAmount} for sum check.
              </p>
            )}
            {confirmedIdsOf(item).length > 0 && (
              <p className="form-notice">
                Linked invoice:{' '}
                <strong>#{confirmedIdsOf(item).join(', #')}</strong>
                {item.file?.toLowerCase().endsWith('.gif') ? (
                  <span> (GIF — OCR usually fails; linked manually / from attach)</span>
                ) : null}
              </p>
            )}
            {imgBlobUrl && (
              <img src={imgBlobUrl} alt={item.file} className="backfill-img" />
            )}
            {!imgBlobUrl && item.file?.toLowerCase().endsWith('.gif') && (
              <p className="search-hint">
                Animated GIF often cannot be OCR’d or previewed here — open the file in Finder if
                needed.
              </p>
            )}
            <details>
              <summary>OCR text</summary>
              <pre>{item.ocr_preview}</pre>
            </details>
          </div>

          <div className="backfill-match">
            <h3>Match invoice(s)</h3>
            <p className="search-hint">
              Tick invoices for this photo. Already-linked invoices are hidden. Same photo can
              attach to several only when their nets sum to the OCR amount.
            </p>
            {!showSearchList &&
              (item.matches || []).some((m) => claimedElsewhere.has(Number(m.transaction_id))) && (
              <p className="form-notice">
                Best OCR match already has a receipt photo (hidden). Pick another free invoice,
                or remove that photo in Payments first to re-link.
              </p>
            )}

            <label className="student-search">
              Search by student name / invoice #
              <input
                type="search"
                placeholder="e.g. Chan or 12345"
                value={studentSearch}
                onChange={(e) => setStudentSearch(e.target.value)}
                autoComplete="off"
              />
            </label>
            {searching && <p className="search-hint">Searching…</p>}
            {searchError && <p className="form-error">{searchError}</p>}
            {!showSearchList && liveOcrLoading && (
              <p className="search-hint">Refreshing invoice nets from database…</p>
            )}
            {!showSearchList && linkedMatches.length > 0 && (
              <p className="search-hint">Confirmed link(s) — details below.</p>
            )}
            {!showSearchList &&
              linkedMatches.length === 0 &&
              safeOcrMatches.length > 0 && (
              <p className="search-hint">
                OCR candidates (not linked yet) — tick the correct invoice
                {ocrAmount != null ? ` (photo ${ocrAmount})` : ''}.
              </p>
            )}
            {!showSearchList &&
              ocrMatches.length === 0 &&
              linkedMatches.length === 0 &&
              !linkedLoading &&
              !(item.done || item.status === 'done') && (
              <p className="search-hint">
                No OCR amount match — type the student name above to pick an invoice.
              </p>
            )}
            {!showSearchList && linkedLoading && (
              <p className="search-hint">Loading linked invoice…</p>
            )}
            {showSearchList && !searching && searchResults.length === 0 && !searchError && (
              <p className="search-hint">
                No invoices without a receipt photo for “{studentSearch.trim()}”
                (Jan 2026+; already-photo ones are hidden).
              </p>
            )}

            <div className="match-list">
              {displayMatches.map((m) => (
                <label
                  key={`${showSearchList ? 's' : linkedMatches.length ? 'l' : 'o'}-${m.transaction_id}`}
                  className={`match-row ${selectedTxs.includes(m.transaction_id) ? 'on' : ''}`}
                >
                  <input
                    type="checkbox"
                    checked={selectedTxs.includes(m.transaction_id)}
                    onChange={() => toggleMatch(m)}
                  />
                  <span>
                    <strong>#{m.transaction_id}</strong> {m.student_name}
                    <br />
                    net {m.net}
                    {m.final_price != null && m.final_price !== m.net
                      ? ` (list ${m.final_price})`
                      : ''}
                    {m.needs_early_bird ? ' · pay−$100' : ''}
                    {' · '}
                    {m.month} · {PAY_STATUS[m.pay_status] || m.pay_status}
                    {m.pay_date ? ` · pay ${m.pay_date}` : ''}
                    {m.class ? (
                      <>
                        <br />
                        <small>{m.class}</small>
                      </>
                    ) : null}
                    <br />
                    <small>
                      {m.score != null
                        ? `score ${m.score} (${(m.reasons || []).join(', ')})`
                        : (m.reasons || []).includes('linked')
                          ? 'linked invoice'
                          : 'manual search'}
                      {m.summer_eligible ? ' · summer' : ''}
                      {m.receipt_ref ? ` · ${m.receipt_ref}` : ''}
                      {m.remarks ? ` · ${m.remarks}` : ''}
                    </small>
                  </span>
                </label>
              ))}
            </div>

            {selectedTxs.length > 0 && (
              <p className={`search-hint${sumMismatch ? ' form-error' : ''}`}>
                Selected {selectedTxs.length}: #{selectedTxs.join(', #')}
                {selectedNetSum > 0 ? ` · sum ${selectedNetSum}` : ''}
                {ocrAmount != null ? ` · OCR ${ocrAmount}` : ''}
                {sumMatchesOcr ? ' ✓ sum matches OCR' : ''}
                {sumMismatch
                  ? ` ✗ sum must match photo (±1) before confirm`
                  : ''}
                {ocrAmount == null && selectedTxs.length > 1
                  ? ' · no OCR amount (e.g. GIF) — check sum manually'
                  : ''}
              </p>
            )}

            <label>
              Pay date
              <input type="date" value={payDate} onChange={(e) => setPayDate(e.target.value)} />
            </label>
            <label>
              Bank
              <select value={bank} onChange={(e) => setBank(e.target.value)}>
                <option value="0">{BANK[0]}</option>
                <option value="1">{BANK[1]}</option>
              </select>
            </label>
            <label className="check-row">
              <input type="checkbox" checked={markPaid} onChange={(e) => setMarkPaid(e.target.checked)} />
              Mark paid if still unpaid
            </label>
            <label className="check-row">
              <input
                type="checkbox"
                checked={earlyBird}
                onChange={(e) => setEarlyBird(e.target.checked)}
              />
              Early bird −$100 (remarks: Early bird discount)
            </label>
            <label>
              Bank FPS / payee name (optional — teach fingerprint for unknown payers)
              <input
                type="text"
                value={payeeName}
                onChange={(e) => setPayeeName(e.target.value)}
                placeholder="e.g. CHAN TAI MAN / LUI C Y"
              />
            </label>
            {earlyBird && (
              <p className="search-hint">
                {ebAmountLoading
                  ? 'Searching invoices where pay ≈ OCR (list − $100)…'
                  : ocrAmount != null
                    ? `Early bird: showing invoices with pay ≈ ${ocrAmount} (list − $100). Found ${ebAmountMatches.length}.`
                    : 'Set photo amount above to search early-bird matches.'}
              </p>
            )}

            <div className="backfill-actions">
              <button
                type="button"
                className="batch-save-btn"
                onClick={confirm}
                disabled={saving || selectedTxs.length === 0 || sumMismatch}
              >
                {saving
                  ? 'Saving…'
                  : selectedTxs.length > 1
                    ? `Confirm & attach to ${selectedTxs.length}`
                    : 'Confirm & attach'}
              </button>
              <button type="button" onClick={skip}>
                Skip
              </button>
            </div>
          </div>
        </div>
      )}

      {manifest && filtered.length === 0 && (
        <p className="empty-hint">Nothing in this filter.</p>
      )}
    </section>
  );
}
