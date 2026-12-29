import React, { useCallback, useEffect, useMemo, useState } from 'react';
import './billing.css';
import { billingService } from '../../services';

const fmt = (n) => {
  const v = Number(n);
  if (!Number.isFinite(v)) return '-';
  return v.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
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

const lookupDiscount = (subjectCount, tiers) => {
  if (!tiers?.length || subjectCount <= 0) {
    return { des: '—', rate: 1 };
  }
  const exact = tiers.find((t) => t.subject_count === subjectCount);
  if (exact) return { des: exact.des || '—', rate: Number(exact.discount) || 1 };
  const below = tiers.filter((t) => t.subject_count <= subjectCount).sort((a, b) => b.subject_count - a.subject_count);
  if (below.length) {
    const t = below[0];
    return { des: t.des || '—', rate: Number(t.discount) || 1 };
  }
  return { des: tiers[0].des || '—', rate: Number(tiers[0].discount) || 1 };
};

const calcStudentTotals = (lessons, tiers) => {
  const selected = lessons.filter((l) => l.included);
  const original = selected.reduce((s, l) => s + (Number(l.price) || 0), 0);
  const subjects = new Set(selected.map((l) => l.subject_code).filter(Boolean));
  const { des, rate } = lookupDiscount(subjects.size, tiers);
  const final = Math.ceil(original * rate);
  return {
    lessonCount: selected.length,
    subjectCount: subjects.size,
    originalPrice: original,
    discount: des,
    discountRate: rate,
    finalPrice: final,
    net: final,
  };
};

export default function BillingPage() {
  const [billingDate, setBillingDate] = useState(hkTomorrowISO);
  const [discountTiers, setDiscountTiers] = useState([]);
  const [draftStudents, setDraftStudents] = useState([]);
  const [loading, setLoading] = useState(false);
  const [confirming, setConfirming] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [expanded, setExpanded] = useState({});
  const [includeStudent, setIncludeStudent] = useState({});

  const loadPreview = useCallback(async () => {
    setLoading(true);
    setError('');
    setNotice('');
    try {
      const res = await billingService.getPreview(billingDate);
      const data = res.data || {};
      setDiscountTiers(data.discount_tiers || []);

      const students = (data.students || []).map((stu) => ({
        ...stu,
        lessons: (stu.lessons || []).map((ls) => ({
          ...ls,
          included: true,
        })),
      }));
      setDraftStudents(students);

      const exp = {};
      const inc = {};
      students.forEach((s) => {
        exp[s.student_id] = true;
        inc[s.student_id] = true;
      });
      setExpanded(exp);
      setIncludeStudent(inc);
    } catch (err) {
      setDraftStudents([]);
      const status = err?.response?.status;
      const reason = err?.response?.data?.reason || err?.message || 'Failed to load billing preview';
      setError(status ? `[${status}] ${reason}` : reason);
    } finally {
      setLoading(false);
    }
  }, [billingDate]);

  useEffect(() => {
    loadPreview();
  }, [loadPreview]);

  const enrichedStudents = useMemo(() => {
    return draftStudents.map((stu) => {
      const totals = calcStudentTotals(stu.lessons, discountTiers);
      return { ...stu, ...totals };
    });
  }, [draftStudents, discountTiers]);

  const summary = useMemo(() => {
    const active = enrichedStudents.filter((s) => includeStudent[s.student_id] && s.lessonCount > 0);
    return {
      student_count: active.length,
      lesson_count: active.reduce((n, s) => n + s.lessonCount, 0),
      total_net: active.reduce((n, s) => n + s.net, 0),
    };
  }, [enrichedStudents, includeStudent]);

  const toggleStudent = (id) => {
    setExpanded((prev) => ({ ...prev, [id]: !prev[id] }));
  };

  const expandAllLessons = () => {
    const exp = {};
    draftStudents.forEach((s) => {
      exp[s.student_id] = true;
    });
    setExpanded(exp);
  };

  const collapseAllLessons = () => {
    const exp = {};
    draftStudents.forEach((s) => {
      exp[s.student_id] = false;
    });
    setExpanded(exp);
  };

  const allExpanded = useMemo(() => {
    if (draftStudents.length === 0) return false;
    return draftStudents.every((s) => expanded[s.student_id]);
  }, [draftStudents, expanded]);

  const setLessonIncluded = (studentId, lessonStuId, included) => {
    setDraftStudents((prev) =>
      prev.map((stu) => {
        if (stu.student_id !== studentId) return stu;
        return {
          ...stu,
          lessons: stu.lessons.map((ls) =>
            ls.lesson_stu_id === lessonStuId ? { ...ls, included } : ls
          ),
        };
      })
    );
  };

  const removeLesson = (studentId, lessonStuId) => {
    setLessonIncluded(studentId, lessonStuId, false);
  };

  const toggleAllLessons = (studentId, included) => {
    setDraftStudents((prev) =>
      prev.map((stu) => {
        if (stu.student_id !== studentId) return stu;
        return {
          ...stu,
          lessons: stu.lessons.map((ls) => ({ ...ls, included })),
        };
      })
    );
  };

  const handleConfirm = async () => {
    const items = enrichedStudents
      .filter((s) => includeStudent[s.student_id])
      .map((s) => ({
        student_id: s.student_id,
        lesson_stu_ids: (s.lessons || []).filter((l) => l.included).map((l) => l.lesson_stu_id),
      }))
      .filter((item) => item.lesson_stu_ids.length > 0);

    if (items.length === 0) {
      setError('Select at least one student with at least one lesson.');
      return;
    }

    const totalLessons = items.reduce((n, i) => n + i.lesson_stu_ids.length, 0);
    const ok = window.confirm(
      `Create ${items.length} invoice(s) with ${totalLessons} lesson(s) total?\n\n` +
        'This writes to the database (transactions + transaction_lesson).'
    );
    if (!ok) return;

    setConfirming(true);
    setError('');
    try {
      const res = await billingService.confirmBatch({ date: billingDate, items });
      const created = res.data?.created || [];
      setNotice(`Created ${created.length} invoice(s). IDs: ${created.map((c) => c.transaction_id).join(', ')}`);
      await loadPreview();
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Failed to create invoices');
    } finally {
      setConfirming(false);
    }
  };

  const dateLabel = useMemo(() => {
    if (!billingDate) return '';
    try {
      return new Date(`${billingDate}T12:00:00+08:00`).toLocaleDateString('en-HK', {
        weekday: 'long',
        year: 'numeric',
        month: 'long',
        day: 'numeric',
        timeZone: 'Asia/Hong_Kong',
      });
    } catch {
      return billingDate;
    }
  }, [billingDate]);

  return (
    <section className="card billing-workspace accounts-workspace">
      <div className="workspace-head">
        <div>
          <h2>Batch Student Billing</h2>
          <p>
            Students with a lesson on the anchor date get one invoice; all their unbilled lessons are included.
            Remove lessons before creating.
          </p>
        </div>
        <div className="workspace-tools">
          <label style={{ display: 'flex', alignItems: 'center', gap: 6, fontSize: 13 }}>
            Anchor date
            <input
              className="search-input"
              type="date"
              value={billingDate}
              onChange={(e) => setBillingDate(e.target.value)}
              style={{ minWidth: 160 }}
            />
          </label>
          <button type="button" className="refresh-btn" onClick={loadPreview} disabled={loading || confirming}>
            {loading ? 'Loading…' : 'Refresh preview'}
          </button>
        </div>
      </div>

      <div className="preview-banner">
        Anchor date (HK): <strong>{dateLabel || billingDate}</strong>.
        Only students with unbilled lessons appear here. Each invoice includes <strong>all</strong> their
        remaining unbilled lessons (any date). <strong>WhatsApp can stay empty</strong> — set later in Students
        before sending. Uncheck or remove lessons, then create the remaining invoices.
      </div>

      <div className="status-note">
        <span>Students: {summary.student_count}</span>
        <span>Lessons selected: {summary.lesson_count}</span>
        <span>Total net: {fmt(summary.total_net)}</span>
        {notice && <span className="success-text">{notice}</span>}
        {error && <span className="error-text">{error}</span>}
      </div>

      {enrichedStudents.length > 0 && (
        <div className="global-lesson-toolbar">
          <button type="button" className="ghost-toolbar-btn" onClick={expandAllLessons}>
            Show all lessons
          </button>
          <button type="button" className="ghost-toolbar-btn" onClick={collapseAllLessons}>
            Hide all lessons
          </button>
          <span className="toolbar-hint">
            {allExpanded ? 'All lesson tables visible' : 'Lesson tables collapsed'}
          </span>
        </div>
      )}

      {enrichedStudents.length === 0 && !loading && !error && (
        <div className="empty-state">
          No students with unbilled lessons on {billingDate} (HK).
        </div>
      )}

      {enrichedStudents.map((stu) => (
        <div key={stu.student_id} className="student-card">
          <div className="student-card-header">
            <div style={{ display: 'flex', alignItems: 'flex-start', gap: 10 }}>
              <input
                type="checkbox"
                checked={!!includeStudent[stu.student_id]}
                onChange={(e) =>
                  setIncludeStudent((prev) => ({ ...prev, [stu.student_id]: e.target.checked }))
                }
                onClick={(e) => e.stopPropagation()}
                title="Include student when creating invoices"
              />
              <div
                className="student-title-block"
                onClick={() => toggleStudent(stu.student_id)}
                onKeyDown={(e) => e.key === 'Enter' && toggleStudent(stu.student_id)}
                role="button"
                tabIndex={0}
              >
                <h3>
                  {stu.student_name}
                  {stu.chi_name ? ` (${stu.chi_name})` : ''}
                </h3>
                <div className="student-meta">
                  ID {stu.student_id}
                  {stu.tel_p ? ` · Parent: ${stu.tel_p}` : ''}
                  {stu.tel_s ? ` · Student: ${stu.tel_s}` : ''}
                  {' · '}
                  {stu.lessonCount}/{stu.lessons?.length ?? 0} lesson(s) selected · {stu.subjectCount} subject(s)
                </div>
              </div>
            </div>
            <div className="student-totals">
              <div>Original: {fmt(stu.originalPrice)}</div>
              <div>Discount: {stu.discount || '—'}</div>
              <div>
                Net: <strong>{fmt(stu.net)}</strong>
              </div>
              <button
                type="button"
                className="toggle-lessons-btn"
                onClick={() => toggleStudent(stu.student_id)}
              >
                {expanded[stu.student_id] ? 'Hide lessons' : 'Show lessons'}
              </button>
            </div>
          </div>

          {expanded[stu.student_id] && (
            <>
              <div className="lesson-toolbar">
                <button
                  type="button"
                  className="link-btn"
                  onClick={() => toggleAllLessons(stu.student_id, true)}
                >
                  Select all
                </button>
                <button
                  type="button"
                  className="link-btn"
                  onClick={() => toggleAllLessons(stu.student_id, false)}
                >
                  Clear all
                </button>
              </div>
              <table className="lesson-table">
                <thead>
                  <tr>
                    <th style={{ width: 36 }} />
                    <th>Class</th>
                    <th>Teacher</th>
                    <th>Date</th>
                    <th>Time</th>
                    <th>Room</th>
                    <th>Price</th>
                    <th />
                  </tr>
                </thead>
                <tbody>
                  {(stu.lessons || []).map((ls) => (
                    <tr
                      key={ls.lesson_stu_id}
                      className={!ls.included ? 'lesson-row-excluded' : ls.on_anchor_date ? 'lesson-row-anchor' : ''}
                    >
                      <td>
                        <input
                          type="checkbox"
                          checked={!!ls.included}
                          onChange={(e) =>
                            setLessonIncluded(stu.student_id, ls.lesson_stu_id, e.target.checked)
                          }
                        />
                      </td>
                      <td>{ls.class_code}</td>
                      <td>{ls.teacher || '-'}</td>
                      <td>
                        {ls.lesson_date}
                        {ls.on_anchor_date ? (
                          <span className="anchor-tag"> anchor</span>
                        ) : null}
                      </td>
                      <td>
                        {ls.start_time || '-'}
                        {ls.end_time ? ` – ${ls.end_time}` : ''}
                      </td>
                      <td>{ls.room ?? '-'}</td>
                      <td>{fmt(ls.price)}</td>
                      <td>
                        <button
                          type="button"
                          className="remove-lesson-btn"
                          onClick={() => removeLesson(stu.student_id, ls.lesson_stu_id)}
                          title="Remove from this invoice"
                        >
                          Remove
                        </button>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </>
          )}
        </div>
      ))}

      <div className="billing-actions">
        <button
          type="button"
          className="refresh-btn"
          disabled={loading || confirming || summary.lesson_count === 0}
          onClick={handleConfirm}
        >
          {confirming ? 'Creating…' : `Create ${summary.student_count} invoice(s)`}
        </button>
        <span className="confirm-disabled-note">
          Writes one new invoice per selected student with the checked lessons only.
        </span>
      </div>
    </section>
  );
}
