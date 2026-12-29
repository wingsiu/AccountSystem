import React, { useCallback, useEffect, useRef, useState } from 'react';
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

const hkCalendarYear = () => {
  const y = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Hong_Kong',
    year: 'numeric',
  }).format(new Date());
  return Number(y);
};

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
  const [filter, setFilter] = useState('unpaid_invoice');
  const [anchorDate, setAnchorDate] = useState(hkTomorrowISO);
  const [search, setSearch] = useState('');
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [edits, setEdits] = useState({});
  const [phoneSource, setPhoneSource] = useState({});
  const [savingId, setSavingId] = useState(null);
  const [batchSaving, setBatchSaving] = useState(false);
  const [showAddModal, setShowAddModal] = useState(false);
  const [creating, setCreating] = useState(false);
  const [newForm, setNewForm] = useState({
    student_name: '',
    sex: 'M',
    school_code: '',
    form: '',
    tel_s: '',
    tel_p: '',
    whatsapp: '',
  });
  const [schoolSearch, setSchoolSearch] = useState('');
  const [schoolOptions, setSchoolOptions] = useState([]); // from API
  const [schoolLoading, setSchoolLoading] = useState(false);
  const [schoolDropdownOpen, setSchoolDropdownOpen] = useState(false);
  const [schoolHighlightIndex, setSchoolHighlightIndex] = useState(-1);
  const schoolSelectedRef = useRef(false);

  const resetNewForm = () => {
    setNewForm({
      student_name: '',
      sex: 'M',
      school_code: '',
      form: '',
      tel_s: '',
      tel_p: '',
      whatsapp: '',
    });
    setSchoolSearch('');
    setSchoolOptions([]);
    setSchoolHighlightIndex(-1);
  };

  const openAddModal = () => {
    resetNewForm();
    setShowAddModal(true);
  };

  const selectSchool = (s) => {
    schoolSelectedRef.current = true;
    const code = s.school_code;
    const label = code + (s.school_name ? ` - ${s.school_name}` : '');
    setNewForm((f) => ({ ...f, school_code: code, _school_name: s.school_name || null }));
    setSchoolSearch(label);
    setSchoolDropdownOpen(false);
    setSchoolHighlightIndex(-1);
  };

  // Load full school list once when add-student modal opens; filter locally while typing.
  useEffect(() => {
    if (!showAddModal) return undefined;

    let cancelled = false;
    (async () => {
      setSchoolLoading(true);
      try {
        const res = await studentsService.listSchools();
        if (cancelled) return;
        setSchoolOptions(res.data?.schools || []);
      } catch {
        if (cancelled) return;
        const codes = [...new Set(students.map((s) => s.school_code).filter(Boolean))].sort();
        setSchoolOptions(codes.map((code) => ({ school_code: code, school_name: null })));
      } finally {
        if (!cancelled) setSchoolLoading(false);
      }
    })();

    return () => {
      cancelled = true;
    };
  }, [showAddModal, students]);

  const schoolQuery = (() => {
    const raw = schoolSearch.trim();
    if (!raw) return '';
    // After picking from dropdown the field shows "CODE - Name"; match by code only.
    return raw.split(' - ')[0].trim().toLowerCase();
  })();

  const filteredSchools = schoolQuery
    ? schoolOptions.filter(
        (s) =>
          (s.school_code || '').toLowerCase().includes(schoolQuery) ||
          (s.school_name || '').toLowerCase().includes(schoolSearch.trim().toLowerCase())
      )
    : schoolOptions;

  const visibleSchools = filteredSchools.slice(0, 20);

  const handleCreateStudent = async (e) => {
    e.preventDefault();
    const name = (newForm.student_name || '').trim();
    if (!name) {
      setError('Student name is required.');
      return;
    }
    setCreating(true);
    setError('');
    try {
      const waRaw = newForm.whatsapp.trim();
      const waNormalized = waRaw ? normalizeHKPhone(waRaw) : null;
      const payload = {
        student_name: name,
        sex: newForm.sex,
        school_code: newForm.school_code.trim() || undefined,
        form: newForm.form || undefined,
        tel_s: newForm.tel_s.trim() || undefined,
        tel_p: newForm.tel_p.trim() || undefined,
        whatsapp: waNormalized || undefined,
        whatsapp_name: waNormalized ? name : undefined,
      };
      await studentsService.createStudent(payload);
      resetNewForm();
      setShowAddModal(false);
      setNotice('Student created successfully.');
      await load();
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Failed to create student');
    } finally {
      setCreating(false);
    }
  };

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
      if (filter === 'unpaid_invoice') {
        params.invoice_year = hkCalendarYear();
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

  const saveStudentOnce = (student, form) =>
    studentsService.updateStudent(student.id, {
      whatsapp: form.whatsapp.trim() || null,
      whatsapp_name: form.whatsapp_name.trim() || null,
    });

  const save = async (student) => {
    const form = edits[student.id];
    if (!form) return;
    setSavingId(student.id);
    setError('');
    try {
      let res;
      try {
        res = await saveStudentOnce(student, form);
      } catch (err) {
        const msg = err?.message || '';
        const stale =
          /connection reset|errno:\s*54|lost connection|network error/i.test(msg) ||
          err?.code === 'ECONNRESET';
        if (!stale) throw err;
        await new Promise((r) => setTimeout(r, 300));
        res = await saveStudentOnce(student, form);
      }
      const saved = res.data;
      setNotice(`Saved student ${student.id}`);
      setStudents((prev) =>
        prev.map((s) => (s.id === student.id ? { ...s, ...saved } : s))
      );
      setEdits((prev) => ({
        ...prev,
        [student.id]: {
          whatsapp: saved.whatsapp || '',
          whatsapp_name: saved.whatsapp_name || saved.student_name || student.student_name || '',
        },
      }));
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
            Default list: unpaid invoices from <strong>{hkCalendarYear()}</strong> with <strong>no WhatsApp</strong> yet
            (including invoices created today). Use <strong>Unbilled lessons</strong> only before you create invoices in Billing.
          </p>
        </div>
        <div className="workspace-tools">
          <select
            className="filter-select"
            value={filter}
            onChange={(e) => setFilter(e.target.value)}
          >
            <option value="unpaid_invoice">Needs WhatsApp (unpaid invoice, this year)</option>
            <option value="billing_queue">Unbilled lessons (before invoice)</option>
            <option value="missing">Missing WhatsApp (all)</option>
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
            placeholder="Search name / id / phone / school"
          />
          <button type="button" className="batch-save-btn" style={{background:'#0d9488'}} onClick={openAddModal}>
            + Add Student
          </button>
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

      {showAddModal && (
        <div className="modal-overlay" onClick={() => setShowAddModal(false)}>
          <div className="modal-content add-student-modal" onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3>Add New Student</h3>
              <button className="modal-close" onClick={() => setShowAddModal(false)}>✕</button>
            </div>
            <form onSubmit={handleCreateStudent}>
              <div className="form-grid">
                <div className="form-field full-width">
                  <label>Student Name *</label>
                  <input
                    type="text"
                    value={newForm.student_name}
                    onChange={(e) => setNewForm((f) => ({ ...f, student_name: e.target.value }))}
                    placeholder="CHAN TAI MAN"
                    required
                  />
                </div>
                <div className="form-field">
                  <label>Sex *</label>
                  <select value={newForm.sex} onChange={(e) => setNewForm((f) => ({ ...f, sex: e.target.value }))}>
                    <option value="M">Male</option>
                    <option value="F">Female</option>
                  </select>
                </div>
                <div className="form-field">
                  <label>School Code</label>
                  <div className="autocomplete-field">
                    <input
                      type="text"
                      value={schoolSearch}
                      onChange={(e) => {
                        const val = e.target.value;
                        setSchoolSearch(val);
                        setNewForm((f) => ({ ...f, school_code: val, _school_name: null }));
                        setSchoolDropdownOpen(true);
                        setSchoolHighlightIndex(-1);
                      }}
                      onFocus={() => {
                        setSchoolDropdownOpen(true);
                        setSchoolHighlightIndex(-1);
                      }}
                      onBlur={() => {
                        // Close only if user didn't just select from dropdown
                        setTimeout(() => {
                          if (!schoolSelectedRef.current) {
                            setSchoolDropdownOpen(false);
                          }
                          schoolSelectedRef.current = false;
                        }, 150);
                      }}
                      onKeyDown={(e) => {
                        if (e.key === 'Escape') {
                          setSchoolDropdownOpen(false);
                          setSchoolHighlightIndex(-1);
                          return;
                        }
                        if (!schoolDropdownOpen || visibleSchools.length === 0) return;
                        if (e.key === 'ArrowDown') {
                          e.preventDefault();
                          setSchoolHighlightIndex((i) => (i + 1) % visibleSchools.length);
                        } else if (e.key === 'ArrowUp') {
                          e.preventDefault();
                          setSchoolHighlightIndex((i) => (i <= 0 ? visibleSchools.length - 1 : i - 1));
                        } else if (e.key === 'Enter' && schoolHighlightIndex >= 0) {
                          e.preventDefault();
                          selectSchool(visibleSchools[schoolHighlightIndex]);
                        }
                      }}
                      placeholder="Search school code or name..."
                      autoComplete="off"
                    />
                    {schoolDropdownOpen && visibleSchools.length > 0 && (
                      <ul className="autocomplete-dropdown">
                        {visibleSchools.map((s, idx) => (
                          <li
                            key={s.school_code}
                            className={`autocomplete-item${idx === schoolHighlightIndex ? ' highlighted' : ''}`}
                            onMouseDown={(e) => {
                              e.preventDefault();
                              e.stopPropagation();
                              selectSchool(s);
                            }}
                            onMouseEnter={() => setSchoolHighlightIndex(idx)}
                          >
                            <strong>{s.school_code}</strong>
                            {s.school_name ? ` — ${s.school_name}` : ''}
                          </li>
                        ))}
                      </ul>
                    )}
                    {schoolDropdownOpen && !schoolLoading && schoolQuery && visibleSchools.length === 0 && (
                      <div className="autocomplete-empty">No matching schools</div>
                    )}
                    {schoolLoading && <span className="loading-inline">Loading schools…</span>}
                  </div>
                  {newForm.school_code && (
                    <div style={{ marginTop: 3, fontSize: '0.82rem', color: '#2563eb', fontWeight: 500 }}>
                      🏫 {newForm._school_name || newForm.school_code}
                    </div>
                  )}
                </div>
                <div className="form-field">
                  <label>Form / Grade</label>
                  <select value={newForm.form} onChange={(e) => setNewForm((f) => ({ ...f, form: e.target.value }))}>
                    <option value="">— Select —</option>
                    <option value="P1">P1</option>
                    <option value="P2">P2</option>
                    <option value="P3">P3</option>
                    <option value="P4">P4</option>
                    <option value="P5">P5</option>
                    <option value="P6">P6</option>
                    <option value="F1">F1</option>
                    <option value="F2">F2</option>
                    <option value="F3">F3</option>
                    <option value="F4">F4</option>
                    <option value="F5">F5</option>
                    <option value="F6">F6</option>
                  </select>
                </div>
                <div className="form-field">
                  <label>Student Phone</label>
                  <input
                    type="text"
                    value={newForm.tel_s}
                    onChange={(e) => setNewForm((f) => ({ ...f, tel_s: e.target.value }))}
                    placeholder="91234567"
                  />
                </div>
                <div className="form-field">
                  <label>Parent Phone</label>
                  <input
                    type="text"
                    value={newForm.tel_p}
                    onChange={(e) => setNewForm((f) => ({ ...f, tel_p: e.target.value }))}
                    placeholder="98765432"
                  />
                </div>
                <div className="form-field">
                  <label>WhatsApp</label>
                  <div style={{ display: 'flex', gap: 6, alignItems: 'center', flexWrap: 'wrap' }}>
                    <input
                      type="text"
                      value={newForm.whatsapp}
                      onChange={(e) => setNewForm((f) => ({ ...f, whatsapp: e.target.value }))}
                      placeholder="85291234567"
                      style={{ flex: 1, minWidth: 140 }}
                    />
                    <select
                      value=""
                      onChange={(e) => {
                        const src = e.target.value;
                        if (!src) return;
                        const phone = src === 'tel_p' ? newForm.tel_p : newForm.tel_s;
                        const normalized = normalizeHKPhone(phone);
                        if (normalized) setNewForm((f) => ({ ...f, whatsapp: normalized }));
                        else setError(`No valid phone in ${src === 'tel_p' ? 'parent' : 'student'} field.`);
                      }}
                      style={{ minWidth: 110, fontSize: '0.8rem' }}
                    >
                      <option value="">Use phone:</option>
                      <option value="tel_p">Parent phone</option>
                      <option value="tel_s">Student phone</option>
                    </select>
                  </div>
                </div>
              </div>
              <div className="form-actions">
                <button type="button" className="cancel-btn" onClick={() => setShowAddModal(false)}>Cancel</button>
                <button type="submit" className="batch-save-btn" disabled={creating}>
                  {creating ? 'Creating…' : 'Create Student'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </section>
  );
}
