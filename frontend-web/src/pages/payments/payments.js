import React, { useCallback, useEffect, useMemo, useState } from 'react';
import './payments.css';
import { invoiceSendService, paymentsService } from '../../services';

const PAY_STATUS = {
  0: '未付 Unpaid',
  1: '已付未入公司帳',
  2: '已入公司銀行',
};

const PAY_TYPE = {
  0: '支票 Cheque',
  1: '現金 Cash',
};

const BANK = {
  0: '公司帳 Company',
  1: '私人帳 Personal',
};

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

const hkTodayISO = () => hkOffsetDateISO(0);
const hkTomorrowISO = () => hkOffsetDateISO(1);

/** Fiscal year start (1 Apr) in Asia/Hong_Kong. */
const hkFiscalYearStartISO = () => {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Hong_Kong',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).formatToParts(new Date());
  const y = Number(parts.find((p) => p.type === 'year')?.value);
  const m = Number(parts.find((p) => p.type === 'month')?.value);
  const fy = m >= 4 ? y : y - 1;
  return `${fy}-04-01`;
};

/** Default Payments "From" — early enough to include Mar–Apr lesson invoices. */
const defaultPaymentsFromISO = () => {
  const fy = hkFiscalYearStartISO(); // e.g. 2026-04-01
  const y = Number(fy.slice(0, 4));
  return `${y}-01-01`;
};

const fmtMoney = (n) => {
  const v = Number(n);
  if (!Number.isFinite(v)) return '—';
  return v.toLocaleString('en-US');
};

export default function PaymentsPage() {
  const [payStatusFilter, setPayStatusFilter] = useState('0');
  /** Filter list by bank: 'all' | '0' (company) | '1' (personal). */
  const [bankFilter, setBankFilter] = useState('all');
  const [fromDate, setFromDate] = useState(defaultPaymentsFromISO);
  const [toDate, setToDate] = useState(hkTomorrowISO);
  /** Lesson period from view_transaction_total: yy-min-max (26-03-04 = Mar–Apr 2026). */
  const [monthFrom, setMonthFrom] = useState('26-03-04');
  const [search, setSearch] = useState('');
  const [payments, setPayments] = useState([]);
  const [summary, setSummary] = useState({ total: 0, unpaid: 0, paid_not_banked: 0, paid_in_bank: 0 });
  const [loading, setLoading] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [batchPayDate, setBatchPayDate] = useState('');
  /** Default bank for new unpaid rows / Apply bank to selected. */
  const [defaultBank, setDefaultBank] = useState('1');
  const [selected, setSelected] = useState({});
  /** Snapshot of selected rows so they survive search/filter changes. */
  const [selectedMeta, setSelectedMeta] = useState({});
  const [edits, setEdits] = useState({});

  const load = useCallback(async () => {
    setLoading(true);
    setError('');
    try {
      const params = {
        from: fromDate,
        to: toDate,
        month_from: monthFrom.trim() || '26-03-04',
        search: search.trim() || undefined,
      };
      if (payStatusFilter !== 'all') params.pay_status = Number(payStatusFilter);
      if (bankFilter !== 'all') params.bank = Number(bankFilter);
      const res = await paymentsService.list(params);
      const rows = res.data?.payments || [];
      setPayments(rows);
      setSummary(res.data?.summary || { total: rows.length, unpaid: 0, paid_not_banked: 0, paid_in_bank: 0 });

      const suggested =
        (res.data?.default_pay_date && String(res.data.default_pay_date).trim()) || hkTodayISO();
      setBatchPayDate((prev) => prev || suggested);

      setEdits((prev) => {
        const next = { ...prev };
        rows.forEach((row) => {
          const tid = row.transaction_id;
          const unpaid = row.pay_status === 0;
          if (next[tid]) {
            next[tid] = {
              pay_date: next[tid].pay_date || (unpaid ? suggested : row.pay_date || suggested),
              bank_date: next[tid].bank_date ?? (row.bank_date || ''),
              pay_type: next[tid].pay_type ?? (unpaid ? 1 : row.pay_type ?? 1),
              cheque: next[tid].cheque || row.cheque || '',
              bank: next[tid].bank ?? (row.bank != null ? String(row.bank) : defaultBank),
            };
          } else {
            next[tid] = {
              pay_date: unpaid ? suggested : (row.pay_date || suggested),
              bank_date: row.bank_date || '',
              pay_type: unpaid ? 1 : (row.pay_type ?? 1),
              cheque: row.cheque || '',
              bank: unpaid ? defaultBank : String(row.bank ?? defaultBank),
            };
          }
        });
        return next;
      });
      setSelectedMeta((prev) => {
        const next = { ...prev };
        rows.forEach((row) => {
          if (next[row.transaction_id]) {
            next[row.transaction_id] = {
              transaction_id: row.transaction_id,
              student_name: row.student_name,
              net: row.net,
              class: row.class,
            };
          }
        });
        return next;
      });
    } catch (err) {
      setPayments([]);
      setError(err?.response?.data?.reason || err?.message || 'Failed to load payments');
    } finally {
      setLoading(false);
    }
  }, [payStatusFilter, bankFilter, search, fromDate, toDate, monthFrom, defaultBank]);

  useEffect(() => {
    const t = setTimeout(load, search ? 300 : 0);
    return () => clearTimeout(t);
  }, [load, search]);

  const selectedIds = useMemo(
    () => Object.keys(selected).filter((id) => selected[id]).map(Number),
    [selected]
  );

  const hiddenSelectedCount = useMemo(() => {
    const visible = new Set(payments.map((p) => p.transaction_id));
    return selectedIds.filter((id) => !visible.has(id)).length;
  }, [payments, selectedIds]);

  const toggleSelected = (tid, checked, row) => {
    setSelected((p) => {
      const next = { ...p };
      if (checked) next[tid] = true;
      else delete next[tid];
      return next;
    });
    setSelectedMeta((p) => {
      const next = { ...p };
      if (checked) {
        next[tid] = {
          transaction_id: tid,
          student_name: row?.student_name || p[tid]?.student_name || `#${tid}`,
          net: row?.net ?? p[tid]?.net,
          class: row?.class ?? p[tid]?.class,
        };
      } else {
        delete next[tid];
      }
      return next;
    });
  };

  const clearSelection = () => {
    setSelected({});
    setSelectedMeta({});
  };

  const setEdit = (tid, field, value) => {
    setEdits((prev) => ({
      ...prev,
      [tid]: { ...prev[tid], [field]: value },
    }));
  };

  const viewReceiptPhoto = async (tid, title) => {
    try {
      const res = await paymentsService.downloadReceiptPhoto(tid);
      const url = URL.createObjectURL(res.data);
      const w = window.open(url, '_blank');
      if (!w) {
        setError('Popup blocked — allow popups to view photo.');
        URL.revokeObjectURL(url);
        return;
      }
      w.document.title = title || `Invoice #${tid}`;
      setTimeout(() => URL.revokeObjectURL(url), 60_000);
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Could not load photo');
    }
  };

  const resolvePayDateForPhoto = (tid) => {
    const row = payments.find((p) => p.transaction_id === tid);
    return (
      edits[tid]?.pay_date?.trim() ||
      row?.pay_date ||
      batchPayDate ||
      hkTodayISO()
    );
  };

  const uploadPhotoFor = async (tid, file) => {
    if (!file) return;
    const payDate = resolvePayDateForPhoto(tid);
    setSaving(true);
    setError('');
    try {
      await paymentsService.uploadReceiptPhoto(tid, file, payDate);
      setNotice(`Photo saved for #${tid}.`);
      await load();
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Photo upload failed');
    } finally {
      setSaving(false);
    }
  };

  const removePhoto = async (tid) => {
    if (!window.confirm(`Remove receipt photo for invoice #${tid}?`)) return;
    setSaving(true);
    setError('');
    try {
      await paymentsService.deleteReceiptPhoto(tid);
      setNotice(`Photo removed for #${tid}.`);
      await load();
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Could not remove photo');
    } finally {
      setSaving(false);
    }
  };

  const applyBatchPayDate = () => {
    const date = batchPayDate || hkTodayISO();
    setBatchPayDate(date);
    setEdits((prev) => {
      const next = { ...prev };
      selectedIds.forEach((tid) => {
        next[tid] = {
          ...next[tid],
          pay_date: date,
          bank_date: next[tid]?.bank_date ?? '',
          pay_type: next[tid]?.pay_type ?? 1,
          cheque: next[tid]?.cheque || '',
          bank: next[tid]?.bank ?? defaultBank,
        };
      });
      return next;
    });
    setNotice(`Set pay date ${date} on ${selectedIds.length} selected invoice(s).`);
  };

  const applyBankToSelected = () => {
    setEdits((prev) => {
      const next = { ...prev };
      selectedIds.forEach((tid) => {
        next[tid] = {
          ...next[tid],
          pay_date: next[tid]?.pay_date || batchPayDate || hkTodayISO(),
          bank_date: next[tid]?.bank_date ?? '',
          pay_type: next[tid]?.pay_type ?? 1,
          cheque: next[tid]?.cheque || '',
          bank: defaultBank,
        };
      });
      return next;
    });
    setNotice(`Set bank ${BANK[defaultBank]} on ${selectedIds.length} selected invoice(s).`);
  };

  const applyEarlyBirdDiscount = async () => {
    if (selectedIds.length === 0) {
      setError('Select at least one invoice.');
      return;
    }
    const msg =
      `Apply early bird −$100 (“Early bird discount”) to ${selectedIds.length} selected invoice(s)?\n` +
      `Sets minus=$100, remarks, and recomputes net.`;
    if (!window.confirm(msg)) return;
    setSaving(true);
    setError('');
    setNotice('');
    try {
      const res = await invoiceSendService.applyEarlyBird(selectedIds, { summerOnly: false });
      const n = res.data?.updated ?? 0;
      setNotice(`Applied early bird −$100 to ${n} invoice(s).`);
      await load();
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Apply early bird failed');
    } finally {
      setSaving(false);
    }
  };

  const saveBatch = async () => {
    if (selectedIds.length === 0) {
      setError('Select at least one invoice.');
      return;
    }
    // Fill any missing pay dates from batch date (company + personal)
    const missingDates = selectedIds.filter((tid) => !edits[tid]?.pay_date?.trim());
    if (missingDates.length > 0) {
      if (!batchPayDate?.trim()) {
        setError(`請先設定 Batch pay date（尚欠 ${missingDates.length} 張）。`);
        return;
      }
      setEdits((prev) => {
        const next = { ...prev };
        missingDates.forEach((tid) => {
          if (next[tid]) next[tid] = { ...next[tid], pay_date: batchPayDate };
        });
        return next;
      });
    }

    // Status 1 + cheque must have bank_date before save
    const chequeNeedBank = selectedIds.filter((tid) => {
      const row = payments.find((p) => p.transaction_id === tid);
      const e = edits[tid];
      const status = row?.pay_status ?? 0;
      const payType = Number(e?.pay_type ?? row?.pay_type ?? 1);
      return status === 1 && payType === 0 && !e?.bank_date?.trim();
    });
    if (chequeNeedBank.length > 0) {
      setError(
        `已付未入公司帳的支票須填 Bank date 才能儲存：#${chequeNeedBank.slice(0, 8).join(', #')}` +
          (chequeNeedBank.length > 8 ? '…' : '')
      );
      return;
    }

    const items = selectedIds.map((tid) => {
      const e = edits[tid];
      const row = payments.find((p) => p.transaction_id === tid);
      const status = row?.pay_status ?? 0;
      const payDate = e?.pay_date?.trim() || batchPayDate;
      const payType = Number(e?.pay_type ?? row?.pay_type ?? 1);
      const payload = {
        transaction_id: tid,
        pay_date: payDate,
        pay_type: payType,
        cheque: e?.cheque?.trim() || null,
        bank: Number(e?.bank ?? row?.bank ?? defaultBank),
      };
      // Unpaid / paid-not-banked cash: server sets bank_date = pay_date (do not send).
      // Paid-not-banked cheque / already-banked: send bank_date when present.
      const bankDate = e?.bank_date?.trim() || null;
      if (status === 1 && payType === 0 && bankDate) {
        payload.bank_date = bankDate;
      } else if (status === 2 && bankDate) {
        payload.bank_date = bankDate;
      }
      return payload;
    });
    const personalN = items.filter((i) => i.bank === 1).length;
    const companyN = items.filter((i) => i.bank === 0).length;
    const bankSummary = [
      personalN ? `${personalN} 私人帳` : null,
      companyN ? `${companyN} 公司銀行` : null,
    ]
      .filter(Boolean)
      .join(', ');
    if (!window.confirm(`Save ${items.length} payment(s) (${bankSummary})?`)) return;

    setSaving(true);
    setError('');
    setNotice('');
    try {
      const res = await paymentsService.batchUpdate({ items });
      setNotice(`Updated ${res.data?.updated ?? 0} payment(s).`);
      clearSelection();
      await load();
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Batch save failed');
    } finally {
      setSaving(false);
    }
  };

  return (
    <section className="card payments-workspace accounts-workspace">
      <div className="workspace-head">
        <div>
          <h2>Payments</h2>
          <p>
            Mark unpaid as paid, or edit paid invoices (pay date, bank date, bank, type, cheque).
            Add or remove parent photos in the Photo column (or use Receipt Backfill for bulk).
            Use <strong>Print receipts</strong> in the menu for R-ordered photo + A5 invoice print.
          </p>
        </div>
        <div className="workspace-tools">
          <label>
            Status
            <select
              className="filter-select"
              value={payStatusFilter}
              onChange={(e) => setPayStatusFilter(e.target.value)}
            >
              <option value="0">Unpaid</option>
              <option value="1">Paid not banked</option>
              <option value="2">In company bank</option>
              <option value="all">All</option>
            </select>
          </label>
          <label>
            Bank
            <select
              className="filter-select"
              value={bankFilter}
              onChange={(e) => setBankFilter(e.target.value)}
              title="0 = 公司帳, 1 = 私人帳"
            >
              <option value="all">All</option>
              <option value="0">公司帳 (0)</option>
              <option value="1">私人帳 (1)</option>
            </select>
          </label>
          <label>
            Month ≥
            <input
              type="text"
              value={monthFrom}
              onChange={(e) => setMonthFrom(e.target.value)}
              placeholder="26-03-04"
              title="Lesson period yy-minMonth-maxMonth (e.g. 26-03-04 = Mar–Apr 2026)"
              style={{ width: 100 }}
            />
          </label>
          <label>
            From
            <input type="date" value={fromDate} onChange={(e) => setFromDate(e.target.value)} />
          </label>
          <span className="date-sep">–</span>
          <label>
            To
            <input type="date" value={toDate} onChange={(e) => setToDate(e.target.value)} />
          </label>
          <label>
            Search
            <input
              type="search"
              placeholder="Name or invoice #"
              value={search}
              onChange={(e) => setSearch(e.target.value)}
            />
          </label>
          <button type="button" onClick={load} disabled={loading}>
            {loading ? 'Loading…' : 'Refresh'}
          </button>
        </div>
      </div>

      {error && <p className="form-error">{error}</p>}
      {notice && <p className="form-notice">{notice}</p>}
      <p className="summary-line">
        Loaded {payments.length} · DB unpaid {summary.unpaid} · paid-not-banked {summary.paid_not_banked} ·
        in-bank {summary.paid_in_bank}
      </p>

      <div className="payments-batch-bar">
        <label>
          Batch pay date
          <input type="date" value={batchPayDate} onChange={(e) => setBatchPayDate(e.target.value)} />
        </label>
        <button type="button" onClick={applyBatchPayDate} disabled={!selectedIds.length}>
          Apply date to selected
        </button>
        <label>
          Default bank
          <select
            className="filter-select"
            value={defaultBank}
            onChange={(e) => setDefaultBank(e.target.value)}
          >
            <option value="1">私人帳 (bank=1)</option>
            <option value="0">公司銀行 (bank=0)</option>
          </select>
        </label>
        <button type="button" onClick={applyBankToSelected} disabled={!selectedIds.length}>
          Apply bank to selected
        </button>
        <button
          type="button"
          className="early-bird-apply-btn"
          onClick={applyEarlyBirdDiscount}
          disabled={saving || !selectedIds.length}
          title="Set minus=$100, remarks=Early bird discount, recompute net"
        >
          {saving ? '…' : `Apply −$100 early bird (${selectedIds.length})`}
        </button>
        <button type="button" className="batch-save-btn" onClick={saveBatch} disabled={saving || !selectedIds.length}>
          {saving ? 'Saving…' : `Save selected (${selectedIds.length})`}
        </button>
        {selectedIds.length > 0 && (
          <button type="button" onClick={clearSelection}>
            Clear selection
          </button>
        )}
      </div>

      {selectedIds.length > 0 && (
        <div className="payments-selected-cart">
          <strong>Selected {selectedIds.length}</strong>
          {hiddenSelectedCount > 0 && (
            <span className="cart-hidden"> ({hiddenSelectedCount} from other searches, still kept)</span>
          )}
          <button
            type="button"
            className="early-bird-apply-btn"
            onClick={applyEarlyBirdDiscount}
            disabled={saving}
            title="Set minus=$100, remarks=Early bird discount, recompute net"
          >
            {saving ? '…' : `Apply −$100 early bird`}
          </button>
          <button
            type="button"
            className="batch-save-btn"
            onClick={saveBatch}
            disabled={saving}
          >
            {saving ? 'Saving…' : 'Save selected'}
          </button>
          <span className="cart-list">
            {selectedIds.map((id) => {
              const m = selectedMeta[id];
              return (
                <button
                  key={id}
                  type="button"
                  className="cart-chip"
                  title="Click to unselect"
                  onClick={() => toggleSelected(id, false)}
                >
                  #{id}
                  {m?.student_name ? ` ${m.student_name}` : ''}
                  ×
                </button>
              );
            })}
          </span>
        </div>
      )}

      <div className="table-wrap">
        <table className="payments-table">
          <thead>
            <tr>
              <th />
              <th>Invoice #</th>
              <th>Month</th>
              <th>Student</th>
              <th>Class</th>
              <th>Net</th>
              <th>Discount</th>
              <th>Minus</th>
              <th>Remarks</th>
              <th>Status</th>
              <th>Type</th>
              <th>Pay date</th>
              <th>Bank date</th>
              <th>Bank</th>
              <th>Cheque #</th>
              <th>R / ref</th>
              <th>Photo</th>
            </tr>
          </thead>
          <tbody>
            {payments.map((row) => {
              const tid = row.transaction_id;
              const edit = edits[tid] || {};
              const unpaid = row.pay_status === 0;
              const rowBank = edit.bank ?? (row.bank != null ? String(row.bank) : defaultBank);
              const missingDate = unpaid && !edit.pay_date;
              const payType = Number(edit.pay_type ?? row.pay_type ?? 1);
              // Bank date input: only paid-not-banked cheque (required) or already-banked (editable).
              // Unpaid + paid-not-banked cash: server sets bank_date = pay_date on save.
              const showBankDateInput =
                (row.pay_status === 1 && payType === 0) || row.pay_status === 2;
              const bankDateRequired = row.pay_status === 1 && payType === 0;
              return (
                <tr
                  key={tid}
                  className={`${unpaid ? 'row-unpaid' : ''} ${missingDate ? 'row-missing-date' : ''} ${
                    selected[tid] ? 'row-selected' : ''
                  } row-clickable`}
                  onClick={() => toggleSelected(tid, !selected[tid], row)}
                >
                  <td onClick={(e) => e.stopPropagation()}>
                    <input
                      type="checkbox"
                      checked={Boolean(selected[tid])}
                      onChange={(e) => toggleSelected(tid, e.target.checked, row)}
                    />
                  </td>
                  <td>{tid}</td>
                  <td title="Lesson period yy-minMonth-maxMonth">{row.month || '—'}</td>
                  <td>{row.student_name}</td>
                  <td className="class-cell">{row.class}</td>
                  <td>{fmtMoney(row.net)}</td>
                  <td>{row.discount && row.discount !== '0%' ? row.discount : '—'}</td>
                  <td>
                    {row.minus != null && Math.abs(Number(row.minus)) > 0.001
                      ? fmtMoney(row.minus)
                      : '—'}
                  </td>
                  <td className="remarks-cell" title={row.remarks || ''}>
                    {row.remarks || '—'}
                  </td>
                  <td>{PAY_STATUS[row.pay_status] ?? row.pay_status}</td>
                  <td onClick={(e) => e.stopPropagation()}>
                    <select
                      value={payType}
                      onChange={(e) => setEdit(tid, 'pay_type', Number(e.target.value))}
                    >
                      <option value={0}>{PAY_TYPE[0]}</option>
                      <option value={1}>{PAY_TYPE[1]}</option>
                    </select>
                  </td>
                  <td onClick={(e) => e.stopPropagation()}>
                    <input
                      type="date"
                      className={`cell-date ${missingDate ? 'cell-date-required' : ''}`}
                      value={edit.pay_date || ''}
                      onChange={(e) => setEdit(tid, 'pay_date', e.target.value)}
                      onFocus={(e) => {
                        e.currentTarget.scrollIntoView({ block: 'center', inline: 'nearest' });
                      }}
                    />
                  </td>
                  <td onClick={(e) => e.stopPropagation()}>
                    {showBankDateInput ? (
                      <input
                        type="date"
                        className={`cell-date ${
                          bankDateRequired && !edit.bank_date ? 'cell-date-required' : ''
                        }`}
                        value={edit.bank_date || ''}
                        onChange={(e) => setEdit(tid, 'bank_date', e.target.value)}
                        onFocus={(e) => {
                          e.currentTarget.scrollIntoView({ block: 'center', inline: 'nearest' });
                        }}
                        title={
                          bankDateRequired
                            ? 'Required: cheque deposit / bank date'
                            : 'Bank date'
                        }
                        required={bankDateRequired}
                      />
                    ) : (
                      <span className="bank-date-auto" title="Saved as pay date">
                        —
                      </span>
                    )}
                  </td>
                  <td onClick={(e) => e.stopPropagation()}>
                    <select
                      className="cell-bank"
                      value={rowBank}
                      onChange={(e) => setEdit(tid, 'bank', e.target.value)}
                    >
                      <option value="1">私人帳</option>
                      <option value="0">公司銀行</option>
                    </select>
                  </td>
                  <td onClick={(e) => e.stopPropagation()}>
                    {payType === 0 ? (
                      <input
                        type="text"
                        className="cell-cheque"
                        placeholder="Cheque #"
                        value={edit.cheque || ''}
                        onChange={(e) => setEdit(tid, 'cheque', e.target.value)}
                      />
                    ) : (
                      edit.cheque || row.cheque || '—'
                    )}
                  </td>
                  <td>{row.receipt_ref || '—'}</td>
                  <td className="photo-cell" onClick={(e) => e.stopPropagation()}>
                    <div className="photo-attach-wrap">
                      {row.has_receipt_photo ? (
                        <>
                          <button
                            type="button"
                            className="photo-thumb-btn photo-thumb-server"
                            title="View saved photo"
                            onClick={() => viewReceiptPhoto(tid, `#${tid} ${row.student_name || ''}`)}
                          >
                            View
                          </button>
                          <button
                            type="button"
                            className="photo-clear-btn"
                            title="Remove photo"
                            disabled={saving}
                            onClick={() => removePhoto(tid)}
                          >
                            ×
                          </button>
                        </>
                      ) : null}
                      <label className="photo-attach">
                        {row.has_receipt_photo ? 'Replace…' : 'Add…'}
                        <input
                          type="file"
                          accept="image/*,.pdf"
                          hidden
                          disabled={saving}
                          onChange={(e) => {
                            uploadPhotoFor(tid, e.target.files?.[0]);
                            e.target.value = '';
                          }}
                        />
                      </label>
                    </div>
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
        {!loading && payments.length === 0 && <p className="empty-hint">No payments match this filter.</p>}
      </div>
    </section>
  );
}
