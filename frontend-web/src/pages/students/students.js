import React, { useCallback, useEffect, useState } from 'react';
import './students.css';
import { studentsService } from '../../services';

/** Default phone source for “Fill from phone” — parent first. */
const DEFAULT_PHONE_SOURCE = 'tel_p';

/** Match backend StudentsController.normalizeHKPhone */
const normalizeHKPhone = (input) => {
  if (!input || !String(input).trim()) return null;
  let s = String(input).trim().replace(/\s/g, '').replace(/-/g, '');
  if (s.startsWith('+')) s = s.slice(1);
  const digits = s.replace(/\D/g, '');
  if (!digits) return null;
  if (digits.length === 8 && /^[569]/.test(digits)) return `852${digits}`;
  if (digits.startsWith('852')) return digits;
  return digits;
};

const normField = (v) => (v || '').trim();

const hkTomorrowISO = () => {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Hong_Kong',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).formatToParts(new Date(Date.now() + 86400000));
  const y = parts.find((p) => p.type === 'year')?.value;
  const m = parts.find((p) => p.type === 'month')?.value;
  const d = parts.find((p) => p.type === 'day')?.value;
  return `${y}-${m}-${d}`;
};

export default function StudentsPage() {
  const [students, setStudents] = useState([]);
  const [summary, setSummary] = useState({ total: 0, missing_whatsapp: 0, with_whatsapp: 0 });
  const [filter, setFilter] = useState('billing_queue');
  const [anchorDate, setAnchorDate] = useState(hkTomorrowISO);
  const [search, setSearch] = useState('');
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [edits, setEdits] = useState({});
  const [phoneSource, setPhoneSource] = useState({});
  const [savingId, setSavingId] = useState(null);
  const [batchSaving, setBatchSaving] = useState(false);

  const load = useCallback(async () => {
    setLoading(true);
    setError('');
    try {
      const params = {
        filter,
        search: search.trim() || undefined,
      };
      if (filter === 'billing_queue') {
        params.anchor_date = anchorDate;
      }
      const res = await studentsService.listStudents(params);
      const rows = res.data?.students || [];
      setStudents(rows);
      setSummary(res.data?.summary || { total: rows.length, missing_whatsapp: 0, with_whatsapp: 0 });
      const nextEdits = {};
      const nextSource = {};
      rows.forEach((s) => {
        nextEdits[s.id] = {
          whatsapp: s.whatsapp || '',
          whatsapp_name: s.whatsapp_name || s.student_name || '',
        };
        nextSource[s.id] = DEFAULT_PHONE_SOURCE;
      });
      setEdits(nextEdits);
      setPhoneSource(nextSource);
    } catch (err) {
      setStudents([]);
      setError(err?.response?.data?.reason || err?.message || 'Failed to load students');
    } finally {
      setLoading(false);
    }
  }, [filter, search, anchorDate]);

  useEffect(() => {
    const t = setTimeout(load, search ? 300 : 0);
    return () => clearTimeout(t);
  }, [load, search]);

  const setEdit = (id, field, value) => {
    setEdits((prev) => ({
      ...prev,
      [id]: { ...prev[id], [field]: value },
    }));
  };

  const fillFromPhone = async (student) => {
    const source = phoneSource[student.id] || DEFAULT_PHONE_SOURCE;
    try {
      const res = await studentsService.previewPhone(student.id, source);
      const normalized = res.data?.normalized || '';
      if (!normalized) {
        setError(`No valid number in ${source === 'tel_p' ? 'parent' : 'student'} phone.`);
        return;
      }
      setEdit(student.id, 'whatsapp', normalized);
      setError('');
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Failed to normalize phone');
    }
  };

  const isRowDirty = (stu) => {
    const edit = edits[stu.id];
    if (!edit) return false;
    const savedWa = normField(stu.whatsapp);
    const savedName = normField(stu.whatsapp_name || stu.student_name);
    return (
      normField(edit.whatsapp) !== savedWa ||
      normField(edit.whatsapp_name) !== savedName
    );
  };

  const dirtyCount = students.filter(isRowDirty).length;

  const fillAllFromPhone = (source) => {
    let filled = 0;
    const next = { ...edits };
    students.forEach((stu) => {
      const raw = source === 'tel_s' ? stu.tel_s : stu.tel_p;
      const normalized = normalizeHKPhone(raw);
      if (normalized) {
        next[stu.id] = {
          ...next[stu.id],
          whatsapp: normalized,
          whatsapp_name: next[stu.id]?.whatsapp_name || stu.whatsapp_name || stu.student_name || '',
        };
        filled += 1;
      }
    });
    setEdits(next);
    setPhoneSource((prev) => {
      const p = { ...prev };
      students.forEach((s) => {
        p[s.id] = source;
      });
      return p;
    });
    setNotice(`Filled ${filled} row(s) from ${source === 'tel_p' ? 'parent' : 'student'} phone.`);
    setError('');
  };

  const saveBatch = async () => {
    const dirty = students.filter(isRowDirty);
    if (dirty.length === 0) {
      setNotice('No changes to save.');
      return;
    }
    const msg = `Save WhatsApp for ${dirty.length} student(s)? This updates the database.`;
    if (!window.confirm(msg)) return;

    setBatchSaving(true);
    setError('');
    setNotice('');
    try {
      const payload = dirty.map((stu) => {
        const form = edits[stu.id];
        return {
          id: stu.id,
          whatsapp: normField(form.whatsapp) || null,
          whatsapp_name: normField(form.whatsapp_name) || null,
        };
      });
      const res = await studentsService.batchUpdateStudents(payload);
      const saved = res.data?.students || [];
      const byId = Object.fromEntries(saved.map((s) => [s.id, s]));
      setStudents((prev) => prev.map((s) => (byId[s.id] ? { ...s, ...byId[s.id] } : s)));
      const nextEdits = { ...edits };
      saved.forEach((s) => {
        nextEdits[s.id] = {
          whatsapp: s.whatsapp || '',
          whatsapp_name: s.whatsapp_name || s.student_name || '',
        };
      });
      setEdits(nextEdits);
      setNotice(`Saved ${res.data?.updated ?? saved.length} student(s).`);
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Batch save failed');
    } finally {
      setBatchSaving(false);
    }
  };

  const save = async (student) => {
    const form = edits[student.id];
    if (!form) return;
    setSavingId(student.id);
    setError('');
    try {
      const res = await studentsService.updateStudent(student.id, {
        whatsapp: form.whatsapp.trim() || null,
        whatsapp_name: form.whatsapp_name.trim() || null,
      });
      setNotice(`Saved student ${student.id}`);
      setStudents((prev) =>
        prev.map((s) => (s.id === student.id ? { ...s, ...res.data } : s))
      );
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Failed to save');
    } finally {
      setSavingId(null);
    }
  };

  const waLink = (num) => {
    const n = (num || '').replace(/\D/g, '');
    return n ? `https://wa.me/${n}` : null;
  };

  return (
    <section className="card students-workspace accounts-workspace">
      <div className="workspace-head">
        <div>
          <h2>Students — WhatsApp directory</h2>
          <p>
            WhatsApp is <strong>optional</strong> until you send messages (Phase 4). Students with no new
            lessons stay null — use <strong>Student Billing</strong> to create the remaining invoices first.
          </p>
        </div>
        <div className="workspace-tools">
          <select
            className="filter-select"
            value={filter}
            onChange={(e) => setFilter(e.target.value)}
          >
            <option value="billing_queue">Needs billing (unbilled lessons)</option>
            <option value="missing">Missing WhatsApp</option>
            <option value="has">Has WhatsApp</option>
            <option value="all">All active</option>
          </select>
          {filter === 'billing_queue' && (
            <input
              className="search-input"
              type="date"
              value={anchorDate}
              onChange={(e) => setAnchorDate(e.target.value)}
              style={{ minWidth: 150 }}
              title="Match billing anchor date"
            />
          )}
          <input
            className="search-input"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Search name / id / phone"
          />
          <button type="button" className="fill-phone-btn" onClick={() => fillAllFromPhone('tel_p')} disabled={loading || !students.length}>
            Fill all (parent)
          </button>
          <button type="button" className="fill-phone-btn" onClick={() => fillAllFromPhone('tel_s')} disabled={loading || !students.length}>
            Fill all (student)
          </button>
          <button
            type="button"
            className="batch-save-btn"
            onClick={saveBatch}
            disabled={loading || batchSaving || dirtyCount === 0}
          >
            {batchSaving ? 'Saving…' : `Finish editing (${dirtyCount})`}
          </button>
          <button type="button" className="refresh-btn" onClick={load} disabled={loading}>
            {loading ? 'Loading…' : 'Refresh'}
          </button>
        </div>
      </div>

      <div className="status-note">
        <span>Shown: {summary.total}</span>
        <span>Missing WA: {summary.missing_whatsapp}</span>
        <span>With WA: {summary.with_whatsapp}</span>
        {notice && <span className="success-text">{notice}</span>}
        {error && <span className="error-text">{error}</span>}
      </div>

      <div className="table-wrap">
        <table>
          <thead>
            <tr>
              <th>ID</th>
              <th>Name</th>
              <th>School</th>
              <th>tel_s</th>
              <th>tel_p</th>
              <th>Fill from</th>
              <th>WhatsApp</th>
              <th>WA name</th>
              <th></th>
            </tr>
          </thead>
          <tbody>
            {students.map((stu) => {
              const edit = edits[stu.id] || {};
              const hasWa = Boolean((edit.whatsapp || '').trim());
              const src = phoneSource[stu.id] || DEFAULT_PHONE_SOURCE;
              const link = waLink(edit.whatsapp);
              return (
                <tr key={stu.id} className={hasWa ? 'row-has-wa' : 'row-missing-wa'}>
                  <td>{stu.id}</td>
                  <td>
                    {stu.student_name}
                    {stu.chi_name ? <div style={{ fontSize: '0.78rem', color: '#64748b' }}>{stu.chi_name}</div> : null}
                  </td>
                  <td>{stu.school_code || '-'} {stu.form || ''}</td>
                  <td>{stu.tel_s || '-'}</td>
                  <td>{stu.tel_p || '-'}</td>
                  <td className="edit-row">
                    <div className="phone-source-row">
                      <label>
                        <input
                          type="radio"
                          name={`src-${stu.id}`}
                          checked={src === 'tel_p'}
                          onChange={() => setPhoneSource((p) => ({ ...p, [stu.id]: 'tel_p' }))}
                        />
                        Parent
                      </label>
                      <label>
                        <input
                          type="radio"
                          name={`src-${stu.id}`}
                          checked={src === 'tel_s'}
                          onChange={() => setPhoneSource((p) => ({ ...p, [stu.id]: 'tel_s' }))}
                        />
                        Student
                      </label>
                      <button
                        type="button"
                        className="fill-phone-btn"
                        onClick={() => fillFromPhone(stu)}
                      >
                        Fill
                      </button>
                    </div>
                  </td>
                  <td className="edit-row">
                    <input
                      type="text"
                      value={edit.whatsapp || ''}
                      onChange={(e) => setEdit(stu.id, 'whatsapp', e.target.value)}
                      placeholder="85291234567"
                    />
                    {link && (
                      <a className="wa-link" href={link} target="_blank" rel="noopener noreferrer">
                        Open WA
                      </a>
                    )}
                  </td>
                  <td className="edit-row">
                    <input
                      type="text"
                      value={edit.whatsapp_name || ''}
                      onChange={(e) => setEdit(stu.id, 'whatsapp_name', e.target.value)}
                      placeholder="Contact name"
                    />
                  </td>
                  <td>
                    <button
                      type="button"
                      className="save-row-btn refresh-btn"
                      disabled={savingId === stu.id}
                      onClick={() => save(stu)}
                    >
                      {savingId === stu.id ? '…' : 'Save'}
                    </button>
                  </td>
                </tr>
              );
            })}
            {!loading && students.length === 0 && (
              <tr>
                <td colSpan="9">No students match this filter.</td>
              </tr>
            )}
          </tbody>
        </table>
      </div>
    </section>
  );
}
