import React, { useCallback, useEffect, useMemo, useState } from 'react';
import './classes.css';
import { classesService } from '../../services';

const FORMS = ['F1', 'F2', 'F3', 'F4', 'F5', 'F6', 'P1', 'P2', 'P3', 'P4', 'P5', 'P6'];

const FORM_NEXT = {
  F1: 'F2', F2: 'F3', F3: 'F4', F4: 'F5', F5: 'F6',
  P1: 'P2', P2: 'P3', P3: 'P4', P4: 'P5', P5: 'P6', P6: 'F1',
};

/** Current 4-lesson term price by form (for promotion price suggestion). */
const FORM_FOUR_LESSON_PRICE = {
  P1: 1332, P2: 1332, P3: 1332, P4: 1332, P5: 1332, P6: 1332,
  F1: 1368, F2: 1404, F3: 1440, F4: 1476, F5: 1512, F6: 1548,
};

const normalizeFormKey = (raw) => {
  let s = String(raw || '').trim().toUpperCase().replace(/\./g, '').replace(/\s+/g, '');
  if (!s) return null;
  const m = s.match(/^([FP])([1-6])$/);
  return m ? `${m[1]}${m[2]}` : null;
};

/** Infer form from class code, e.g. MA4IGCSE → F4, EN3P1 → P3. */
const inferFormFromClassCode = (code) => {
  const upper = String(code || '').trim().toUpperCase();
  if (!upper) return null;
  const primary = upper.match(/P([1-6])/);
  if (primary) return `P${primary[1]}`;
  const secondary = upper.match(/^[A-Z]{1,3}([1-6])/);
  if (secondary) return `F${secondary[1]}`;
  return null;
};

const resolveClassForm = (form, classCode) => {
  const fromCode = inferFormFromClassCode(classCode);
  const fromField = normalizeFormKey(form);
  if (fromCode && fromField && fromCode !== fromField) {
    return fromCode;
  }
  return fromField || fromCode;
};

const suggestPromotedClassCode = (code, nextForm) => {
  const s = String(code || '').trim();
  if (!s) return '';
  return s.replace(/^([A-Za-z]+)(\d)(.*)$/, (_, letters, digit, rest) => {
    const n = Number(digit);
    if (!Number.isFinite(n)) return s;
    if (n === 6 && nextForm === 'F1') return `${letters}1${rest}`;
    if (n >= 1 && n < 6) return `${letters}${n + 1}${rest}`;
    return s;
  });
};

const hkAcademicYearDates = () => {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Hong_Kong',
    year: 'numeric',
    month: '2-digit',
  }).formatToParts(new Date());
  const y = Number(parts.find((p) => p.type === 'year')?.value);
  const m = Number(parts.find((p) => p.type === 'month')?.value);
  const startYear = m >= 7 ? y : y - 1;
  return {
    start_date: `${startYear}-07-01`,
    end_date: `${startYear + 1}-06-30`,
  };
};

/** Academic year start year (Jul–Jun) from class start/end dates. */
const academicYearStartFromDates = (startDate, endDate) => {
  const start = String(startDate || '').trim().slice(0, 10);
  if (/^\d{4}-\d{2}-\d{2}$/.test(start)) {
    return start.slice(0, 4);
  }
  const end = String(endDate || '').trim().slice(0, 10);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(end)) return null;
  const y = Number(end.slice(0, 4));
  const m = Number(end.slice(5, 7));
  return String(m <= 6 ? y - 1 : y);
};

const academicYearStartFromClass = (cls) =>
  academicYearStartFromDates(cls?.start_date, cls?.end_date);

const isCurrentAcademicYearClass = (cls) => {
  const clsYear = academicYearStartFromClass(cls);
  const curYear = hkAcademicYearDates().start_date.slice(0, 4);
  return clsYear != null && clsYear === curYear;
};

const nextAcademicYearDatesFromClass = (startDate, endDate) => {
  const srcYear = academicYearStartFromDates(startDate, endDate);
  if (!srcYear) return hkPromotedAcademicYearDates();
  const nextYear = Number(srcYear) + 1;
  return {
    start_date: `${nextYear}-07-01`,
    end_date: `${nextYear + 1}-06-30`,
  };
};

const hkPromotedAcademicYearDates = () => {
  const startYear = Number(hkAcademicYearDates().start_date.slice(0, 4)) + 1;
  return {
    start_date: `${startYear}-07-01`,
    end_date: `${startYear + 1}-06-30`,
  };
};

const suggestPromotedPrice = (nextForm, noOfLesson) => {
  const base = FORM_FOUR_LESSON_PRICE[nextForm];
  if (!base) return '';
  const n = Number(noOfLesson);
  if (!Number.isFinite(n) || n <= 0 || n === 4) return String(base);
  return String(Math.round((base * n) / 4));
};

const parseListDay = (day) => {
  if (typeof day === 'number' && day >= 0 && day <= 6) return day;
  const label = String(day || '').trim().slice(0, 3).toLowerCase();
  const hit = DAYS.find((d) => d.label.toLowerCase() === label);
  return hit ? hit.value : 0;
};

const buildPromotedForm = (detail) => {
  const base = detailToForm(detail);
  const currentForm = resolveClassForm(base.form, base.class_code);
  const nextForm = currentForm ? FORM_NEXT[currentForm] : null;
  if (!nextForm) return null;
  const dates = nextAcademicYearDatesFromClass(base.start_date, base.end_date);
  return {
    ...base,
    class_code: suggestPromotedClassCode(base.class_code, nextForm),
    form: nextForm,
    start_date: dates.start_date,
    end_date: dates.end_date,
    status: 1,
    price: suggestPromotedPrice(nextForm, base.no_of_lesson),
  };
};

/** Quick prefill from list row while full class detail loads. */
const buildPromotedFormFromList = (cls, teacherList = []) => {
  const currentForm = resolveClassForm(cls?.form, cls?.class_code);
  const nextForm = currentForm ? FORM_NEXT[currentForm] : null;
  if (!nextForm) return null;
  const dates = nextAcademicYearDatesFromClass(cls?.start_date, cls?.end_date);
  const teacherMatch = teacherList.find((t) => t.name === cls?.teacher);
  const start = parseTimeParts(cls?.start_time, '16:00');
  const end = parseTimeParts(cls?.end_time, '17:30');
  return {
    class_code: suggestPromotedClassCode(cls?.class_code, nextForm),
    teacher_id: teacherMatch?.teacher_id || '',
    subject_code: cls?.subject_code != null ? String(cls.subject_code) : '',
    form: nextForm,
    day: parseListDay(cls?.day),
    start_time: joinTime(start.hour, start.minute),
    end_time: joinTime(end.hour, end.minute),
    start_date: dates.start_date,
    end_date: dates.end_date,
    status: 1,
    price: suggestPromotedPrice(nextForm, cls?.no_of_lesson),
    no_of_lesson: cls?.no_of_lesson != null ? String(cls.no_of_lesson) : '4',
  };
};

const DAYS = [
  { value: 0, label: 'Sun' },
  { value: 1, label: 'Mon' },
  { value: 2, label: 'Tue' },
  { value: 3, label: 'Wed' },
  { value: 4, label: 'Thu' },
  { value: 5, label: 'Fri' },
  { value: 6, label: 'Sat' },
];

/** Parse time string to zero-padded HH / mm parts. */
const parseTimeParts = (t, fallback = '16:00') => {
  const s = String(t || '').trim();
  const match = s.match(/^(\d{1,2}):(\d{2})/);
  if (!match) {
    const [hour, minute] = fallback.split(':');
    return { hour, minute };
  }
  const h = Math.min(23, Math.max(0, Number(match[1])));
  const m = Math.min(59, Math.max(0, Number(match[2])));
  return {
    hour: String(h).padStart(2, '0'),
    minute: String(m).padStart(2, '0'),
  };
};

const joinTime = (hour, minute) => `${hour}:${minute}`;

function TimeHmRow({ value, onChange, ariaLabelPrefix = 'Time', compact = false }) {
  const parsed = parseTimeParts(value);
  const [hourText, setHourText] = useState(parsed.hour);
  const [minuteText, setMinuteText] = useState(parsed.minute);

  useEffect(() => {
    const { hour, minute } = parseTimeParts(value);
    setHourText(hour);
    setMinuteText(minute);
  }, [value]);

  const commit = (hText, mText) => {
    let h = Number.parseInt(hText, 10);
    let m = Number.parseInt(mText, 10);
    if (!Number.isFinite(h)) h = 0;
    if (!Number.isFinite(m)) m = 0;
    h = Math.min(23, Math.max(0, h));
    m = Math.min(59, Math.max(0, m));
    const hour = String(h).padStart(2, '0');
    const minute = String(m).padStart(2, '0');
    setHourText(hour);
    setMinuteText(minute);
    const next = joinTime(hour, minute);
    if (next !== value) onChange(next);
  };

  const handleDigitChange = (part, raw) => {
    const digits = raw.replace(/\D/g, '').slice(0, 2);
    if (part === 'hour') {
      setHourText(digits);
      if (digits.length === 2 && minuteText.length === 2) {
        commit(digits, minuteText);
      }
    } else {
      setMinuteText(digits);
      if (digits.length === 2 && hourText.length === 2) {
        commit(hourText, digits);
      }
    }
  };

  const rowClass = compact ? 'time-hm-row compact-time-hm' : 'time-hm-row';

  return (
    <div className={rowClass}>
      <input
        type="text"
        inputMode="numeric"
        maxLength={2}
        className="time-hm-input"
        value={hourText}
        onChange={(e) => handleDigitChange('hour', e.target.value)}
        onBlur={() => commit(hourText, minuteText)}
        aria-label={`${ariaLabelPrefix} hour`}
        placeholder="HH"
      />
      <span className="time-hm-sep">:</span>
      <input
        type="text"
        inputMode="numeric"
        maxLength={2}
        className="time-hm-input"
        value={minuteText}
        onChange={(e) => handleDigitChange('minute', e.target.value)}
        onBlur={() => commit(hourText, minuteText)}
        aria-label={`${ariaLabelPrefix} minute`}
        placeholder="mm"
      />
    </div>
  );
}

function TimeHmSelect({ label, value, onChange }) {
  return (
    <div className="form-field">
      <label>{label}</label>
      <TimeHmRow value={value} onChange={onChange} ariaLabelPrefix={label} />
    </div>
  );
}

const hkTodayISO = () => {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Hong_Kong',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).formatToParts(new Date());
  const y = parts.find((p) => p.type === 'year')?.value;
  const m = parts.find((p) => p.type === 'month')?.value;
  const d = parts.find((p) => p.type === 'day')?.value;
  return `${y}-${m}-${d}`;
};

/** Promotion only after class term end_date (HK). */
const classTermEnded = (endDate) => {
  const end = String(endDate || '').trim().slice(0, 10);
  if (!end) return false;
  return hkTodayISO() > end;
};

const canPromoteClass = (cls) => {
  const form = resolveClassForm(cls?.form, cls?.class_code);
  return cls?.status === 1 && Boolean(FORM_NEXT[form]) && classTermEnded(cls.end_date);
};

const wasPromoted = (cls) => Boolean(cls?.promoted_to_id || cls?.promoted_to_code);

const isPromotedNewClass = (cls) => Boolean(cls?.promoted_from_id || cls?.promoted_from_code);

/** Original F6 from a past academic year — no further promotion. */
const isLegacyF6 = (cls) => {
  const form = resolveClassForm(cls?.form, cls?.class_code);
  return cls?.status === 1
    && form === 'F6'
    && !isCurrentAcademicYearClass(cls)
    && !wasPromoted(cls);
};

/** F6 in the current academic year (e.g. promoted from F5) — leave blank. */
const isCurrentYearF6 = (cls) => {
  const form = resolveClassForm(cls?.form, cls?.class_code);
  return form === 'F6' && isCurrentAcademicYearClass(cls);
};

const addDaysToISO = (iso, days) => {
  const [y, m, d] = iso.split('-').map(Number);
  const dt = new Date(y, m - 1, d + days);
  return [
    dt.getFullYear(),
    String(dt.getMonth() + 1).padStart(2, '0'),
    String(dt.getDate()).padStart(2, '0'),
  ].join('-');
};

const hkWeekdayNumeric = (iso) => {
  const weekday = new Intl.DateTimeFormat('en-US', {
    timeZone: 'Asia/Hong_Kong',
    weekday: 'long',
  }).format(new Date(`${iso}T12:00:00+08:00`));
  const map = {
    Sunday: 0, Monday: 1, Tuesday: 2, Wednesday: 3, Thursday: 4, Friday: 5, Saturday: 6,
  };
  return map[weekday] ?? 0;
};

/** Next occurrence of class weekday (0=Sun … 6=Sat), matching legacy ark logic. */
const nextWeekdayISO = (targetDay, baseISO = hkTodayISO()) => {
  const current = hkWeekdayNumeric(baseISO);
  const diff = (targetDay - current + 7) % 7;
  return addDaysToISO(baseISO, diff);
};

const ROOMS = [
  { value: '', label: '—' },
  { value: 'A', label: 'A' },
  { value: 'B', label: 'B' },
  { value: 'C', label: 'C' },
  { value: 'D', label: 'D' },
];

const generateLessonDrafts = (detail, count) => {
  const classDay = detail.day ?? 0;
  const firstDate = nextWeekdayISO(classDay);
  const start = parseTimeParts(detail.start_time, '16:00');
  const end = parseTimeParts(detail.end_time, '17:30');
  return Array.from({ length: count }, (_, i) => ({
    key: `draft-${i}-${Date.now()}`,
    date: addDaysToISO(firstDate, i * 7),
    start_time: joinTime(start.hour, start.minute),
    end_time: joinTime(end.hour, end.minute),
    teacher_id: detail.teacher_id || '',
    room_id: 'A',
    selectedForEnrol: true,
  }));
};

const defaultClassForm = () => {
  const dates = hkAcademicYearDates();
  return {
    class_code: '',
    teacher_id: '',
    subject_code: '',
    form: 'F1',
    day: 0,
    start_time: '16:00',
    end_time: '17:30',
    start_date: dates.start_date,
    end_date: dates.end_date,
    status: 1,
    price: '',
    no_of_lesson: '',
  };
};

/** Match backend ClassesController.computeUnitPrice */
const previewUnitPrice = (startTime, endTime, price, noOfLesson) => {
  const p = Number(price);
  const n = Number(noOfLesson);
  if (!Number.isFinite(p) || !Number.isFinite(n) || p <= 0 || n <= 0) return null;
  const start = parseTimeMinutes(startTime);
  const end = parseTimeMinutes(endTime);
  if (start == null || end == null || end <= start) return null;
  const duration = (end - start) / 5;
  if (duration <= 0) return null;
  return p / n / duration;
};

const parseTimeMinutes = (t) => {
  const s = String(t || '').trim();
  if (!s) return null;
  const match = s.match(/^(\d{1,2}):(\d{2})/);
  if (!match) return null;
  const h = Number(match[1]);
  const m = Number(match[2]);
  if (!Number.isFinite(h) || !Number.isFinite(m)) return null;
  return h * 60 + m;
};

const normalizeTimeValue = (value) => {
  const { hour, minute } = parseTimeParts(value);
  return joinTime(hour, minute);
};

/** Duration in 5-minute blocks (legacy ark). */
const lessonDurationBlocks = (startTime, endTime) => {
  const start = parseTimeMinutes(startTime);
  const end = parseTimeMinutes(endTime);
  if (start == null || end == null || end <= start) return null;
  return (end - start) / 5;
};

const lessonDurationLabel = (startTime, endTime) => {
  const start = parseTimeMinutes(startTime);
  const end = parseTimeMinutes(endTime);
  if (start == null || end == null || end <= start) return '—';
  const mins = end - start;
  const blocks = mins / 5;
  const h = Math.floor(mins / 60);
  const m = mins % 60;
  let label = '';
  if (h > 0 && m > 0) label = `${h}h ${m}m`;
  else if (h > 0) label = `${h}h`;
  else label = `${m}m`;
  return `${label} (${blocks}×5m)`;
};

/** Stored lesson unit_price = class unit_price × duration blocks. */
const lessonStoredPrice = (classUnitPrice, startTime, endTime) => {
  const blocks = lessonDurationBlocks(startTime, endTime);
  const rate = Number(classUnitPrice);
  if (blocks == null || !Number.isFinite(rate)) return null;
  return Math.round(rate * blocks);
};

const classStudentStatusLabel = (status) => {
  if (status === 1) return 'Active';
  if (status === 0) return 'Inactive';
  return status != null ? String(status) : '—';
};

const detailToForm = (detail) => {
  const start = parseTimeParts(detail.start_time, '16:00');
  const end = parseTimeParts(detail.end_time, '17:30');
  return {
    class_code: detail.class_code || '',
    teacher_id: detail.teacher_id || '',
    subject_code: detail.subject_code != null ? String(detail.subject_code) : '',
    form: detail.form || 'F1',
    day: detail.day ?? 0,
    start_time: joinTime(start.hour, start.minute),
    end_time: joinTime(end.hour, end.minute),
    start_date: detail.start_date || hkAcademicYearDates().start_date,
    end_date: detail.end_date || hkAcademicYearDates().end_date,
    status: detail.status ?? 1,
    price: detail.price != null ? String(detail.price) : '',
    no_of_lesson: detail.no_of_lesson != null ? String(detail.no_of_lesson) : '',
  };
};

export default function ClassesPage() {
  const [classes, setClasses] = useState([]);
  const [statusFilter, setStatusFilter] = useState('active');
  const [classSearch, setClassSearch] = useState('');
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');
  const [modalError, setModalError] = useState('');
  const [notice, setNotice] = useState('');

  const [showModal, setShowModal] = useState(false);
  const [modalMode, setModalMode] = useState('add');
  const [editingId, setEditingId] = useState(null);
  const [promotingFromId, setPromotingFromId] = useState(null);
  const [promoteSourceClass, setPromoteSourceClass] = useState(null);
  const [promoteStudents, setPromoteStudents] = useState([]);
  const [promoteStudentsLoading, setPromoteStudentsLoading] = useState(false);
  const [saving, setSaving] = useState(false);
  const [classForm, setClassForm] = useState(defaultClassForm);

  const [teachers, setTeachers] = useState([]);
  const [subjects, setSubjects] = useState([]);
  const [lookupsLoading, setLookupsLoading] = useState(false);

  const [showStudentsModal, setShowStudentsModal] = useState(false);
  const [studentsClass, setStudentsClass] = useState(null);
  const [enrolledStudents, setEnrolledStudents] = useState([]);
  const [candidateStudents, setCandidateStudents] = useState([]);
  const [studentSearch, setStudentSearch] = useState('');
  const [selectedStudentIds, setSelectedStudentIds] = useState([]);
  const [enrollDate, setEnrollDate] = useState(hkTodayISO);
  const [studentsLoading, setStudentsLoading] = useState(false);
  const [addingStudents, setAddingStudents] = useState(false);
  const [togglingStudentId, setTogglingStudentId] = useState(null);

  const [showLessonsModal, setShowLessonsModal] = useState(false);
  const [lessonsClass, setLessonsClass] = useState(null);
  const [lessonsClassDetail, setLessonsClassDetail] = useState(null);
  const [existingLessons, setExistingLessons] = useState([]);
  const [lessonCount, setLessonCount] = useState(4);
  const [lessonDrafts, setLessonDrafts] = useState([]);
  const [lessonsLoading, setLessonsLoading] = useState(false);
  const [creatingLessons, setCreatingLessons] = useState(false);
  const [lessonsError, setLessonsError] = useState('');
  const [enrolActiveStudents, setEnrolActiveStudents] = useState(true);
  const [activeStudentCount, setActiveStudentCount] = useState(0);
  const [classStudentsInLessons, setClassStudentsInLessons] = useState([]);
  const [selectedEnrolStudentIds, setSelectedEnrolStudentIds] = useState({});
  const [selectedEnrolLessonIds, setSelectedEnrolLessonIds] = useState({});
  const [enrollingStudents, setEnrollingStudents] = useState(false);

  const enrolledActiveCount = useMemo(
    () => enrolledStudents.filter((s) => s.status === 1).length,
    [enrolledStudents],
  );

  const promoteActiveCount = useMemo(
    () => promoteStudents.filter((s) => s.status === 1).length,
    [promoteStudents],
  );

  const selectedEnrolStudentList = useMemo(
    () => Object.keys(selectedEnrolStudentIds)
      .filter((id) => selectedEnrolStudentIds[id])
      .map(Number),
    [selectedEnrolStudentIds],
  );

  const selectedEnrolLessonList = useMemo(
    () => Object.keys(selectedEnrolLessonIds)
      .filter((id) => selectedEnrolLessonIds[id])
      .map(Number),
    [selectedEnrolLessonIds],
  );

  const selectedDraftEnrolCount = useMemo(
    () => lessonDrafts.filter((row) => row.selectedForEnrol !== false).length,
    [lessonDrafts],
  );

  const unitPricePreview = useMemo(
    () => previewUnitPrice(
      classForm.start_time,
      classForm.end_time,
      classForm.price,
      classForm.no_of_lesson,
    ),
    [classForm.start_time, classForm.end_time, classForm.price, classForm.no_of_lesson],
  );

  const lessonDraftsTotalPrice = useMemo(() => {
    if (!lessonsClassDetail || lessonDrafts.length === 0) return null;
    const rate = lessonsClassDetail.unit_price;
    let total = 0;
    let valid = 0;
    for (const row of lessonDrafts) {
      const price = lessonStoredPrice(rate, row.start_time, row.end_time);
      if (price != null) {
        total += price;
        valid += 1;
      }
    }
    return valid > 0 ? total : null;
  }, [lessonsClassDetail, lessonDrafts]);

  const load = useCallback(async () => {
    setLoading(true);
    setError('');
    try {
      const res = await classesService.listClasses({ status: statusFilter });
      setClasses(res.data?.classes || []);
    } catch (err) {
      setClasses([]);
      setError(err?.response?.data?.reason || err?.message || 'Failed to load classes');
    } finally {
      setLoading(false);
    }
  }, [statusFilter]);

  const filteredClasses = useMemo(() => {
    const q = classSearch.trim().toLowerCase();
    if (!q) return classes;
    return classes.filter((cls) => {
      const code = String(cls.class_code || '').toLowerCase();
      const subject = String(cls.subject || cls.subject_code || '').toLowerCase();
      const teacher = String(cls.teacher || '').toLowerCase();
      return code.includes(q) || subject.includes(q) || teacher.includes(q);
    });
  }, [classes, classSearch]);

  useEffect(() => {
    load();
  }, [load]);

  const loadLookups = useCallback(async () => {
    setLookupsLoading(true);
    try {
      const [tRes, sRes] = await Promise.all([
        classesService.listTeachers(),
        classesService.listSubjects(),
      ]);
      setTeachers(tRes.data?.teachers || []);
      setSubjects(sRes.data?.subjects || []);
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Failed to load teachers/subjects');
    } finally {
      setLookupsLoading(false);
    }
  }, []);

  const closeModal = () => {
    setShowModal(false);
    setEditingId(null);
    setPromotingFromId(null);
    setPromoteSourceClass(null);
    setPromoteStudents([]);
    setPromoteStudentsLoading(false);
    setModalError('');
    setModalMode('add');
    setClassForm(defaultClassForm());
  };

  const closeStudentsModal = () => {
    setShowStudentsModal(false);
    setStudentsClass(null);
    setEnrolledStudents([]);
    setCandidateStudents([]);
    setStudentSearch('');
    setSelectedStudentIds([]);
    setEnrollDate(hkTodayISO());
  };

  const closeLessonsModal = () => {
    setShowLessonsModal(false);
    setLessonsClass(null);
    setLessonsClassDetail(null);
    setExistingLessons([]);
    setLessonCount(4);
    setLessonDrafts([]);
    setLessonsError('');
    setEnrolActiveStudents(true);
    setActiveStudentCount(0);
    setClassStudentsInLessons([]);
    setSelectedEnrolStudentIds({});
    setSelectedEnrolLessonIds({});
    setEnrollingStudents(false);
  };

  const loadClassStudentsForLessons = useCallback(async (classId) => {
    const res = await classesService.listClassStudents(classId);
    const students = res.data?.students || [];
    setClassStudentsInLessons(students);
    setActiveStudentCount(
      res.data?.active_count ?? students.filter((s) => s.status === 1).length,
    );
  }, []);

  const loadExistingLessons = useCallback(async (classId) => {
    const res = await classesService.listClassLessons(classId);
    setExistingLessons(res.data?.lessons || []);
    if (res.data?.active_student_count != null) {
      setActiveStudentCount(res.data.active_student_count);
    }
    await loadClassStudentsForLessons(classId);
  }, [loadClassStudentsForLessons]);

  const openLessonsModal = async (cls) => {
    setLessonsClass(cls);
    setShowLessonsModal(true);
    setLessonCount(4);
    setLessonDrafts([]);
    setLessonsLoading(true);
    setLessonsError('');
    setError('');
    try {
      const detailRes = await classesService.getClass(cls.id);
      setLessonsClassDetail(detailRes.data);

      if (!teachers.length) {
        const teachersRes = await classesService.listTeachers();
        setTeachers(teachersRes.data?.teachers || []);
      }

      await loadClassStudentsForLessons(cls.id);

      try {
        const lessonsRes = await classesService.listClassLessons(cls.id);
        setExistingLessons(lessonsRes.data?.lessons || []);
        if (lessonsRes.data?.active_student_count != null) {
          setActiveStudentCount(lessonsRes.data.active_student_count);
        }
      } catch (lessonsErr) {
        setExistingLessons([]);
        setLessonsError(
          lessonsErr?.response?.data?.reason
          || lessonsErr?.message
          || 'Could not load existing lessons. You can still add new ones if the server supports it.',
        );
      }
    } catch (err) {
      setLessonsError(err?.response?.data?.reason || err?.message || 'Failed to load class');
    } finally {
      setLessonsLoading(false);
    }
  };

  const handleGenerateLessons = () => {
    if (!lessonsClassDetail) {
      setLessonsError('Class details are still loading.');
      return;
    }
    const count = Number(lessonCount);
    if (!Number.isFinite(count) || count < 1 || count > 24) {
      setLessonsError('Number of lessons must be between 1 and 24.');
      return;
    }
    setLessonsError('');
    setLessonDrafts(generateLessonDrafts(lessonsClassDetail, count));
  };

  const updateLessonDraft = (index, field, value) => {
    const nextValue = (field === 'start_time' || field === 'end_time')
      ? normalizeTimeValue(value)
      : value;
    setLessonDrafts((prev) => prev.map((row, i) => (
      i === index ? { ...row, [field]: nextValue } : row
    )));
  };

  const removeLessonDraft = (index) => {
    setLessonDrafts((prev) => prev.filter((_, i) => i !== index));
    setLessonsError('');
  };

  const toggleEnrolStudent = (studentId) => {
    setSelectedEnrolStudentIds((prev) => ({
      ...prev,
      [studentId]: !prev[studentId],
    }));
  };

  const toggleEnrolLesson = (lessonId) => {
    setSelectedEnrolLessonIds((prev) => ({
      ...prev,
      [lessonId]: !prev[lessonId],
    }));
  };

  const toggleAllEnrolStudents = (checked) => {
    if (!checked) {
      setSelectedEnrolStudentIds({});
      return;
    }
    const next = {};
    classStudentsInLessons.forEach((s) => {
      next[s.student_id] = true;
    });
    setSelectedEnrolStudentIds(next);
  };

  const toggleAllEnrolLessons = (checked) => {
    if (!checked) {
      setSelectedEnrolLessonIds({});
      return;
    }
    const next = {};
    existingLessons.forEach((l) => {
      next[l.id] = true;
    });
    setSelectedEnrolLessonIds(next);
  };

  const toggleDraftEnrol = (key, checked) => {
    setLessonDrafts((prev) => prev.map((row) => (
      row.key === key ? { ...row, selectedForEnrol: checked } : row
    )));
  };

  const handleEnrolSelectedStudents = async () => {
    if (!lessonsClass) return;
    if (selectedEnrolStudentList.length === 0 || selectedEnrolLessonList.length === 0) {
      setLessonsError('Select at least one student and one lesson.');
      return;
    }
    setEnrollingStudents(true);
    setLessonsError('');
    try {
      const res = await classesService.enrolStudentsInLessons(lessonsClass.id, {
        lesson_ids: selectedEnrolLessonList,
        student_ids: selectedEnrolStudentList,
      });
      const enrolled = res.data?.enrolled ?? 0;
      setNotice(
        `Enrolled ${selectedEnrolStudentList.length} student(s) in ${selectedEnrolLessonList.length} lesson(s) (${enrolled} enrolment(s)).`,
      );
      setSelectedEnrolStudentIds({});
      setSelectedEnrolLessonIds({});
      await loadExistingLessons(lessonsClass.id);
    } catch (err) {
      setLessonsError(err?.response?.data?.reason || err?.message || 'Failed to enrol students');
    } finally {
      setEnrollingStudents(false);
    }
  };

  const handleCreateLessons = async () => {
    if (!lessonsClass || lessonDrafts.length === 0) {
      setLessonsError('Generate at least one lesson before saving.');
      return;
    }
    for (let i = 0; i < lessonDrafts.length; i += 1) {
      const row = lessonDrafts[i];
      if (!row.date) {
        setLessonsError(`Lesson ${i + 1}: date is required.`);
        return;
      }
      if (!row.start_time || !row.end_time) {
        setLessonsError(`Lesson ${i + 1}: start and end time are required.`);
        return;
      }
      const [sh, sm] = row.start_time.split(':').map(Number);
      const [eh, em] = row.end_time.split(':').map(Number);
      if (eh * 60 + em <= sh * 60 + sm) {
        setLessonsError(`Lesson ${i + 1}: end time must be after start time.`);
        return;
      }
    }

    setCreatingLessons(true);
    setLessonsError('');
    try {
      const selectedStudentIds = selectedEnrolStudentList;
      const payload = {
        lessons: lessonDrafts.map((row) => ({
          date: row.date,
          start_time: row.start_time,
          end_time: row.end_time,
          teacher_id: row.teacher_id || undefined,
          room_id: row.room_id || undefined,
          enrol_students: row.selectedForEnrol !== false,
        })),
      };
      if (selectedStudentIds.length > 0) {
        payload.student_ids = selectedStudentIds;
        payload.enrol_active_students = false;
      } else {
        payload.enrol_active_students = enrolActiveStudents;
      }
      const res = await classesService.createClassLessons(lessonsClass.id, payload);
      const created = res.data?.created ?? lessonDrafts.length;
      const enrolments = res.data?.lesson_enrolments ?? 0;
      let msg = `Added ${created} lesson(s) to ${lessonsClass.class_code || 'class'}.`;
      if (enrolments > 0) {
        if (selectedStudentIds.length > 0) {
          msg += ` Enrolled ${selectedStudentIds.length} selected student(s) (${enrolments} enrolment(s)).`;
        } else if (enrolActiveStudents) {
          msg += ` Enrolled active students (${enrolments} enrolment(s)).`;
        }
      }
      setNotice(msg);
      setLessonDrafts([]);
      setSelectedEnrolStudentIds({});
      await loadExistingLessons(lessonsClass.id);
    } catch (err) {
      setLessonsError(err?.response?.data?.reason || err?.message || 'Failed to create lessons');
    } finally {
      setCreatingLessons(false);
    }
  };

  const loadEnrolledStudents = useCallback(async (classId) => {
    const res = await classesService.listClassStudents(classId);
    setEnrolledStudents(res.data?.students || []);
  }, []);

  const loadCandidateStudents = useCallback(async (classId, search = '') => {
    const res = await classesService.listStudentCandidates(classId, {
      search: search.trim() || undefined,
    });
    setCandidateStudents(res.data?.students || []);
  }, []);

  const handleToggleStudentStatus = async (student, context = 'students') => {
    const classId = context === 'lessons' ? lessonsClass?.id : studentsClass?.id;
    if (!classId || togglingStudentId != null) return;
    const nextStatus = student.status === 1 ? 0 : 1;
    setTogglingStudentId(student.student_id);
    const setErr = context === 'lessons' ? setLessonsError : setError;
    setErr('');
    try {
      const res = await classesService.updateClassStudentStatus(
        classId,
        student.student_id,
        { status: nextStatus },
      );
      const updated = res.data;
      const newStatus = updated?.status ?? nextStatus;
      if (context === 'lessons') {
        setClassStudentsInLessons((prev) => prev.map((s) => (
          s.student_id === student.student_id ? { ...s, status: newStatus } : s
        )));
        setActiveStudentCount((prev) => {
          if (student.status === 1 && newStatus === 0) return Math.max(0, prev - 1);
          if (student.status !== 1 && newStatus === 1) return prev + 1;
          return prev;
        });
      } else {
        setEnrolledStudents((prev) => prev.map((s) => (
          s.student_id === student.student_id ? { ...s, status: newStatus } : s
        )));
      }
    } catch (err) {
      setErr(err?.response?.data?.reason || err?.message || 'Failed to update student status');
    } finally {
      setTogglingStudentId(null);
    }
  };

  const openStudentsModal = async (cls) => {
    setStudentsClass(cls);
    setShowStudentsModal(true);
    setStudentSearch('');
    setSelectedStudentIds([]);
    setEnrollDate(hkTodayISO());
    setStudentsLoading(true);
    setError('');
    try {
      await Promise.all([
        loadEnrolledStudents(cls.id),
        loadCandidateStudents(cls.id, ''),
      ]);
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Failed to load class students');
      closeStudentsModal();
    } finally {
      setStudentsLoading(false);
    }
  };

  useEffect(() => {
    if (!showStudentsModal || !studentsClass) return undefined;
    const t = setTimeout(() => {
      loadCandidateStudents(studentsClass.id, studentSearch);
    }, studentSearch ? 300 : 0);
    return () => clearTimeout(t);
  }, [showStudentsModal, studentsClass, studentSearch, loadCandidateStudents]);

  const toggleStudentSelection = (id) => {
    setSelectedStudentIds((prev) => (
      prev.includes(id) ? prev.filter((x) => x !== id) : [...prev, id]
    ));
  };

  const handleAddStudents = async () => {
    if (!studentsClass || selectedStudentIds.length === 0) {
      setError('Select at least one student.');
      return;
    }
    setAddingStudents(true);
    setError('');
    try {
      const res = await classesService.addClassStudents(studentsClass.id, {
        student_ids: selectedStudentIds,
        enroll_date: enrollDate,
      });
      const added = res.data?.added ?? 0;
      setNotice(`Added ${added} student(s) to ${studentsClass.class_code || 'class'}.`);
      setSelectedStudentIds([]);
      await Promise.all([
        loadEnrolledStudents(studentsClass.id),
        loadCandidateStudents(studentsClass.id, studentSearch),
      ]);
    } catch (err) {
      setError(err?.response?.data?.reason || err?.message || 'Failed to add students');
    } finally {
      setAddingStudents(false);
    }
  };

  const openAddModal = async () => {
    setModalMode('add');
    setEditingId(null);
    setPromotingFromId(null);
    setPromoteSourceClass(null);
    setShowModal(true);
    setLookupsLoading(true);
    try {
      const [tRes, sRes] = await Promise.all([
        classesService.listTeachers(),
        classesService.listSubjects(),
      ]);
      const tList = tRes.data?.teachers || [];
      const sList = sRes.data?.subjects || [];
      setTeachers(tList);
      setSubjects(sList);
      setClassForm({
        ...defaultClassForm(),
        teacher_id: tList[0]?.teacher_id || '',
        subject_code: sList[0] ? String(sList[0].subject_code) : '',
      });
    } catch (err) {
      setShowModal(false);
      setError(err?.response?.data?.reason || err?.message || 'Failed to load teachers/subjects');
    } finally {
      setLookupsLoading(false);
    }
  };

  const openEditModal = async (cls) => {
    setModalMode('edit');
    setEditingId(cls.id);
    setPromotingFromId(null);
    setPromoteSourceClass(null);
    setError('');
    setModalError('');
    setShowModal(true);
    setLookupsLoading(true);
    try {
      const lookupTask = (teachers.length > 0 && subjects.length > 0)
        ? Promise.resolve()
        : loadLookups();
      const detailRes = await Promise.all([
        classesService.getClass(cls.id),
        lookupTask,
      ]).then(([detail]) => detail);
      const detail = detailRes.data;
      setClassForm(detailToForm(detail));
    } catch (err) {
      setShowModal(false);
      setEditingId(null);
      setError(err?.response?.data?.reason || err?.message || 'Failed to load class');
    } finally {
      setLookupsLoading(false);
    }
  };

  const openPromoteModal = async (cls) => {
    const currentForm = resolveClassForm(cls?.form, cls?.class_code);
    if (!FORM_NEXT[currentForm]) {
      setError(`${currentForm || cls?.form || 'This class'} cannot be promoted further.`);
      return;
    }
    if (!classTermEnded(cls.end_date)) {
      const end = cls.end_date || '—';
      setError(`Class term has not ended yet (end date ${end}). Promote only after the end date.`);
      return;
    }
    if (cls.status !== 1) {
      setError('Only active classes can be promoted.');
      return;
    }
    const quickFill = buildPromotedFormFromList(cls, teachers);
    if (!quickFill) {
      setError(`Cannot promote ${cls.class_code || 'this class'}.`);
      return;
    }
    setModalMode('promote');
    setPromotingFromId(cls.id);
    setPromoteSourceClass(cls);
    setEditingId(null);
    setError('');
    setModalError('');
    setClassForm(quickFill);
    setShowModal(true);
    setLookupsLoading(true);
    setPromoteStudentsLoading(true);
    try {
      const lookupTask = (teachers.length > 0 && subjects.length > 0)
        ? Promise.resolve()
        : loadLookups();
      const [detailRes, studentsRes] = await Promise.all([
        classesService.getClass(cls.id),
        classesService.listClassStudents(cls.id),
        lookupTask,
      ]);
      const promoted = buildPromotedForm(detailRes.data);
      if (promoted) {
        setClassForm(promoted);
      }
      setPromoteStudents(studentsRes.data?.students || []);
    } catch (err) {
      setShowModal(false);
      setPromotingFromId(null);
      setPromoteSourceClass(null);
      setPromoteStudents([]);
      setClassForm(defaultClassForm());
      setError(err?.response?.data?.reason || err?.message || 'Failed to load class for promotion');
    } finally {
      setLookupsLoading(false);
      setPromoteStudentsLoading(false);
    }
  };

  const validateForm = () => {
    const code = (classForm.class_code || '').trim();
    if (!code) return 'Class code is required.';
    if (!classForm.teacher_id) return 'Teacher is required.';
    if (!classForm.subject_code) return 'Subject is required.';
    const price = Number(classForm.price);
    const noOfLesson = Number(classForm.no_of_lesson);
    if (!Number.isFinite(price) || price <= 0) return 'Price must be a positive number.';
    if (!Number.isFinite(noOfLesson) || noOfLesson <= 0) return 'Number of lessons must be a positive number.';
    return null;
  };

  const handleSubmit = async (e) => {
    e.preventDefault();
    const validationError = validateForm();
    if (validationError) {
      setModalError(validationError);
      setError(validationError);
      return;
    }

    setSaving(true);
    setError('');
    setModalError('');
    try {
      const payload = {
        class_code: classForm.class_code.trim(),
        teacher_id: classForm.teacher_id,
        subject_code: Number(classForm.subject_code),
        form: classForm.form || undefined,
        day: Number(classForm.day),
        start_time: classForm.start_time,
        end_time: classForm.end_time,
        start_date: classForm.start_date,
        end_date: classForm.end_date,
        status: modalMode === 'promote' ? 1 : Number(classForm.status),
        price: Number(classForm.price),
        no_of_lesson: Number(classForm.no_of_lesson),
      };

      if (modalMode === 'promote' && promotingFromId) {
        const res = await classesService.promoteClass(promotingFromId, payload);
        const newCode = res.data?.new_class?.class_code || payload.class_code;
        const oldCode = promoteSourceClass?.class_code || `#${promotingFromId}`;
        const copied = res.data?.students_copied ?? promoteActiveCount;
        setNotice(
          `Promoted ${oldCode} → ${newCode}. Old class is inactive.${copied ? ` ${copied} active student(s) copied.` : ''}`
        );
      } else if (modalMode === 'edit' && editingId) {
        await classesService.updateClass(editingId, payload);
        setNotice('Class updated successfully.');
      } else {
        await classesService.createClass(payload);
        setNotice('Class created successfully.');
      }
      closeModal();
      await load();
    } catch (err) {
      const action = modalMode === 'promote' ? 'promote' : modalMode === 'edit' ? 'update' : 'create';
      const msg = err?.response?.data?.reason || err?.message || `Failed to ${action} class`;
      setModalError(msg);
      setError(msg);
    } finally {
      setSaving(false);
    }
  };

  const statusLabel = (s) => (s === 1 ? 'Active' : s === 0 ? 'Inactive' : String(s ?? ''));

  return (
    <section className="card classes-workspace accounts-workspace">
      <div className="workspace-head">
        <div>
          <h2>Classes</h2>
          <p>
            Manage class records (legacy ark <code>classes</code> table). Add or edit classes with teacher, subject, schedule, and pricing.
          </p>
        </div>
        <div className="workspace-tools">
          <input
            type="search"
            className="class-search-input"
            placeholder="Search class code…"
            value={classSearch}
            onChange={(e) => setClassSearch(e.target.value)}
          />
          <select
            className="filter-select"
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value)}
          >
            <option value="active">Active</option>
            <option value="inactive">Inactive</option>
            <option value="all">All</option>
          </select>
          <button type="button" className="batch-save-btn" onClick={openAddModal}>
            + Add Class
          </button>
        </div>
      </div>

      <div className="status-note">
        <span>
          Shown: {filteredClasses.length}
          {classSearch.trim() && classes.length !== filteredClasses.length
            ? ` of ${classes.length}`
            : ''}
        </span>
        {notice && <span className="success-text">{notice}</span>}
        {error && <span className="error-text">{error}</span>}
      </div>

      <div className="table-wrap">
        <table className="data-table">
          <thead>
            <tr>
              <th>Code</th>
              <th>Subject</th>
              <th>Teacher</th>
              <th>Form</th>
              <th>Day</th>
              <th>Time</th>
              <th>Price</th>
              <th>Lessons</th>
              <th>Unit Price</th>
              <th>Status</th>
              <th />
            </tr>
          </thead>
          <tbody>
            {loading && (
              <tr>
                <td colSpan="11">Loading classes…</td>
              </tr>
            )}
            {!loading && filteredClasses.map((cls) => (
              <tr key={cls.id} className={cls.status === 1 ? 'row-active' : 'row-inactive'}>
                <td><strong>{cls.class_code || '—'}</strong></td>
                <td>{cls.subject || cls.subject_code || '—'}</td>
                <td>{cls.teacher || '—'}</td>
                <td>{cls.form || '—'}</td>
                <td>{cls.day || '—'}</td>
                <td>{cls.start_time || '—'} – {cls.end_time || '—'}</td>
                <td>{cls.price ?? '—'}</td>
                <td>{cls.no_of_lesson ?? '—'}</td>
                <td>{cls.unit_price != null ? Number(cls.unit_price).toFixed(1) : '—'}</td>
                <td>{statusLabel(cls.status)}</td>
                <td>
                  <div className="row-actions">
                    <button
                      type="button"
                      className="edit-row-btn"
                      onClick={() => openLessonsModal(cls)}
                    >
                      Lessons
                    </button>
                    <button
                      type="button"
                      className="edit-row-btn"
                      onClick={() => openStudentsModal(cls)}
                    >
                      Students
                    </button>
                    <button
                      type="button"
                      className="edit-row-btn"
                      onClick={() => openEditModal(cls)}
                    >
                      Edit
                    </button>
                    {canPromoteClass(cls) && !wasPromoted(cls) && (
                      <button
                        type="button"
                        className="promote-row-btn promote-can"
                        onClick={() => openPromoteModal(cls)}
                        title={`Promote to ${FORM_NEXT[resolveClassForm(cls.form, cls.class_code)]}`}
                      >
                        Promote
                      </button>
                    )}
                    {(wasPromoted(cls) || (isPromotedNewClass(cls) && !isCurrentYearF6(cls))) && (
                      <button
                        type="button"
                        className="promote-row-btn promote-done"
                        disabled
                        title={
                          wasPromoted(cls)
                            ? `Promoted to ${cls.promoted_to_code || 'new class'}`
                            : `Promoted from ${cls.promoted_from_code || 'previous class'}`
                        }
                      >
                        {wasPromoted(cls)
                          ? `Promoted${cls.promoted_to_code ? ` → ${cls.promoted_to_code}` : ''}`
                          : 'Promoted'}
                      </button>
                    )}
                    {isLegacyF6(cls) && (
                      <button
                        type="button"
                        className="promote-row-btn promote-final"
                        disabled
                        title="Final form — cannot promote further"
                      >
                        Final
                      </button>
                    )}
                  </div>
                </td>
              </tr>
            ))}
            {!loading && filteredClasses.length === 0 && (
              <tr>
                <td colSpan="11">
                  {classes.length === 0 ? 'No classes match this filter.' : 'No classes match your search.'}
                </td>
              </tr>
            )}
          </tbody>
        </table>
      </div>

      {showModal && (
        <div className="modal-overlay" onClick={closeModal}>
          <div
            className={`modal-content add-class-modal${modalMode === 'promote' ? ' promote-class-modal' : ''}`}
            onClick={(e) => e.stopPropagation()}
          >
            <div className="modal-header">
              <h3>
                {modalMode === 'promote'
                  ? 'Promote Class'
                  : modalMode === 'edit'
                    ? 'Edit Class'
                    : 'Add Class'}
              </h3>
              <button type="button" className="modal-close" onClick={closeModal}>✕</button>
            </div>
            {modalMode === 'promote' && promoteSourceClass && (
              <div className="promote-banner">
                Promoting from <strong>{promoteSourceClass.class_code}</strong>
                {' '}({promoteSourceClass.form} → {classForm.form}).
                Edit details below, then confirm — the old class will be set <strong>inactive</strong>.
                {promoteActiveCount > 0 && (
                  <> {' '}<strong>{promoteActiveCount}</strong> active student(s) will be copied to the new class.</>
                )}
              </div>
            )}
            <form onSubmit={handleSubmit} noValidate>
              {modalError && (
                <div className="modal-error-banner">{modalError}</div>
              )}
              <div className="form-grid">
                <div className="form-field full-width">
                  <label>Class Code *</label>
                  <input
                    type="text"
                    value={classForm.class_code}
                    onChange={(e) => setClassForm((f) => ({ ...f, class_code: e.target.value }))}
                    placeholder="e.g. F1-MATH-MON"
                    required
                  />
                </div>
                <div className="form-field">
                  <label>Subject *</label>
                  <select
                    value={classForm.subject_code}
                    onChange={(e) => setClassForm((f) => ({ ...f, subject_code: e.target.value }))}
                    disabled={lookupsLoading}
                    required
                  >
                    {subjects.length === 0 && <option value="">— Loading —</option>}
                    {subjects.map((s) => (
                      <option key={s.subject_code} value={s.subject_code}>
                        {s.subject_code} — {s.short_name}
                      </option>
                    ))}
                  </select>
                </div>
                <div className="form-field">
                  <label>Teacher *</label>
                  <select
                    value={classForm.teacher_id}
                    onChange={(e) => setClassForm((f) => ({ ...f, teacher_id: e.target.value }))}
                    disabled={lookupsLoading}
                    required
                  >
                    {teachers.length === 0 && <option value="">— Loading —</option>}
                    {teachers.map((t) => (
                      <option key={t.teacher_id} value={t.teacher_id}>
                        {t.teacher_id} — {t.name}
                      </option>
                    ))}
                  </select>
                </div>
                <div className="form-field">
                  <label>Form</label>
                  <select
                    value={classForm.form}
                    onChange={(e) => {
                      const nextForm = e.target.value;
                      setClassForm((f) => ({
                        ...f,
                        form: nextForm,
                        price: modalMode === 'promote'
                          ? suggestPromotedPrice(nextForm, f.no_of_lesson)
                          : f.price,
                      }));
                    }}
                  >
                    {FORMS.map((f) => (
                      <option key={f} value={f}>{f}</option>
                    ))}
                  </select>
                </div>
                <div className="form-field">
                  <label>Day</label>
                  <select
                    value={classForm.day}
                    onChange={(e) => setClassForm((f) => ({ ...f, day: Number(e.target.value) }))}
                  >
                    {DAYS.map((d) => (
                      <option key={d.value} value={d.value}>{d.label}</option>
                    ))}
                  </select>
                </div>
                <TimeHmSelect
                  label="Start Time"
                  value={classForm.start_time}
                  onChange={(t) => setClassForm((f) => ({ ...f, start_time: t }))}
                />
                <TimeHmSelect
                  label="End Time"
                  value={classForm.end_time}
                  onChange={(t) => setClassForm((f) => ({ ...f, end_time: t }))}
                />
                <div className="form-field">
                  <label>Start Date</label>
                  <input
                    type="date"
                    value={classForm.start_date}
                    onChange={(e) => setClassForm((f) => ({ ...f, start_date: e.target.value }))}
                    required
                  />
                </div>
                <div className="form-field">
                  <label>End Date</label>
                  <input
                    type="date"
                    value={classForm.end_date}
                    onChange={(e) => setClassForm((f) => ({ ...f, end_date: e.target.value }))}
                    required
                  />
                </div>
                {modalMode !== 'promote' && (
                  <div className="form-field">
                    <label>Status</label>
                    <select
                      value={classForm.status}
                      onChange={(e) => setClassForm((f) => ({ ...f, status: Number(e.target.value) }))}
                    >
                      <option value={1}>Active</option>
                      <option value={0}>Inactive</option>
                    </select>
                  </div>
                )}
                <div className="form-field">
                  <label>Price *</label>
                  <input
                    type="number"
                    min="1"
                    value={classForm.price}
                    onChange={(e) => setClassForm((f) => ({ ...f, price: e.target.value }))}
                    placeholder="Total class fee"
                    required
                  />
                </div>
                <div className="form-field">
                  <label>Number of Lessons *</label>
                  <input
                    type="number"
                    min="1"
                    value={classForm.no_of_lesson}
                    onChange={(e) => {
                      const nextCount = e.target.value;
                      setClassForm((f) => ({
                        ...f,
                        no_of_lesson: nextCount,
                        price: modalMode === 'promote'
                          ? suggestPromotedPrice(f.form, nextCount)
                          : f.price,
                      }));
                    }}
                    placeholder="e.g. 12"
                    required
                  />
                </div>
                <div className="form-field full-width unit-price-preview">
                  <label>Unit Price (computed)</label>
                  <div className="unit-price-value">
                    {unitPricePreview != null ? unitPricePreview.toFixed(1) : '—'}
                  </div>
                </div>
              </div>
              {modalMode === 'promote' && (
                <section className="promote-students-section">
                  <h4>
                    Students ({promoteStudents.length})
                    {promoteStudents.length > 0 && (
                      <> · Active ({promoteActiveCount}) will copy</>
                    )}
                  </h4>
                  <div className="mini-table-wrap">
                    <table className="mini-table">
                      <thead>
                        <tr>
                          <th>Name</th>
                          <th>Sex</th>
                          <th>School</th>
                          <th>Form</th>
                          <th>Enrolled</th>
                          <th>Status</th>
                          <th>Copy?</th>
                        </tr>
                      </thead>
                      <tbody>
                        {promoteStudentsLoading && (
                          <tr><td colSpan="7">Loading students…</td></tr>
                        )}
                        {!promoteStudentsLoading && promoteStudents.length === 0 && (
                          <tr><td colSpan="7">No students enrolled in this class.</td></tr>
                        )}
                        {!promoteStudentsLoading && promoteStudents.map((s) => (
                          <tr
                            key={s.student_id}
                            className={s.status === 1 ? 'row-active-student' : s.status === 0 ? 'row-inactive-student' : ''}
                          >
                            <td>{s.student_name}</td>
                            <td>{s.sex || '—'}</td>
                            <td>{s.school_code || '—'}</td>
                            <td>{s.form || '—'}</td>
                            <td>{s.enroll_date || '—'}</td>
                            <td>{classStudentStatusLabel(s.status)}</td>
                            <td>{s.status === 1 ? 'Yes' : '—'}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                </section>
              )}
              <div className="form-actions">
                <button type="button" className="cancel-btn" onClick={closeModal}>
                  Cancel
                </button>
                <button type="submit" className="batch-save-btn" disabled={saving}>
                  {saving
                    ? 'Saving…'
                    : modalMode === 'promote'
                      ? 'Confirm Promotion'
                      : modalMode === 'edit'
                        ? 'Save Changes'
                        : 'Save Class'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {showStudentsModal && studentsClass && (
        <div className="modal-overlay" onClick={closeStudentsModal}>
          <div className="modal-content class-students-modal" onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3>
                Students — {studentsClass.class_code}
                {studentsClass.subject ? ` (${studentsClass.subject})` : ''}
              </h3>
              <button type="button" className="modal-close" onClick={closeStudentsModal}>✕</button>
            </div>

            <div className="class-students-body">
              <section className="class-students-section">
                <h4>
                  Enrolled ({enrolledStudents.length})
                  {enrolledStudents.length > 0 && (
                    <> · Active ({enrolledActiveCount})</>
                  )}
                </h4>
                <div className="mini-table-wrap">
                  <table className="mini-table">
                    <thead>
                      <tr>
                        <th>Name</th>
                        <th>Sex</th>
                        <th>School</th>
                        <th>Form</th>
                        <th>Enrolled</th>
                        <th>Status</th>
                      </tr>
                    </thead>
                    <tbody>
                      {studentsLoading && (
                        <tr><td colSpan="6">Loading…</td></tr>
                      )}
                      {!studentsLoading && enrolledStudents.map((s) => (
                        <tr
                          key={s.student_id}
                          className={s.status === 1 ? 'row-active-student' : s.status === 0 ? 'row-inactive-student' : ''}
                        >
                          <td>{s.student_name}</td>
                          <td>{s.sex || '—'}</td>
                          <td>{s.school_code || '—'}{s.school_name ? ` — ${s.school_name}` : ''}</td>
                          <td>{s.form || '—'}</td>
                          <td>{s.enroll_date || '—'}</td>
                          <td>
                            <button
                              type="button"
                              className={`status-toggle ${s.status === 1 ? 'is-active' : 'is-inactive'}`}
                              disabled={togglingStudentId === s.student_id}
                              onClick={() => handleToggleStudentStatus(s, 'students')}
                              title="Click to toggle active/inactive in this class"
                            >
                              {togglingStudentId === s.student_id
                                ? '…'
                                : classStudentStatusLabel(s.status)}
                            </button>
                          </td>
                        </tr>
                      ))}
                      {!studentsLoading && enrolledStudents.length === 0 && (
                        <tr><td colSpan="6">No students enrolled yet.</td></tr>
                      )}
                    </tbody>
                  </table>
                </div>
              </section>

              <section className="class-students-section">
                <h4>Add Students</h4>
                <div className="add-students-toolbar">
                  <input
                    type="search"
                    className="search-input"
                    placeholder="Search name or school code…"
                    value={studentSearch}
                    onChange={(e) => setStudentSearch(e.target.value)}
                  />
                  <label className="enroll-date-field">
                    Enroll date
                    <input
                      type="date"
                      value={enrollDate}
                      onChange={(e) => setEnrollDate(e.target.value)}
                    />
                  </label>
                  <button
                    type="button"
                    className="batch-save-btn"
                    disabled={addingStudents || selectedStudentIds.length === 0}
                    onClick={handleAddStudents}
                  >
                    {addingStudents ? 'Adding…' : `Add selected (${selectedStudentIds.length})`}
                  </button>
                </div>
                <div className="mini-table-wrap candidate-table-wrap">
                  <table className="mini-table">
                    <thead>
                      <tr>
                        <th />
                        <th>Name</th>
                        <th>Sex</th>
                        <th>School</th>
                        <th>Form</th>
                      </tr>
                    </thead>
                    <tbody>
                      {candidateStudents.map((s) => (
                        <tr
                          key={s.student_id}
                          className={selectedStudentIds.includes(s.student_id) ? 'row-selected' : ''}
                          onClick={() => toggleStudentSelection(s.student_id)}
                        >
                          <td>
                            <input
                              type="checkbox"
                              checked={selectedStudentIds.includes(s.student_id)}
                              onChange={() => toggleStudentSelection(s.student_id)}
                              onClick={(e) => e.stopPropagation()}
                            />
                          </td>
                          <td>{s.student_name}</td>
                          <td>{s.sex || '—'}</td>
                          <td>{s.school_code || '—'}{s.school_name ? ` — ${s.school_name}` : ''}</td>
                          <td>{s.form || '—'}</td>
                        </tr>
                      ))}
                      {!studentsLoading && candidateStudents.length === 0 && (
                        <tr><td colSpan="5">No matching students (or all already enrolled).</td></tr>
                      )}
                    </tbody>
                  </table>
                </div>
              </section>
            </div>
          </div>
        </div>
      )}

      {showLessonsModal && lessonsClass && (
        <div className="modal-overlay" onClick={closeLessonsModal}>
          <div className="modal-content class-lessons-modal" onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3>
                Lessons — {lessonsClass.class_code}
                {lessonsClass.subject ? ` (${lessonsClass.subject})` : ''}
              </h3>
              <button type="button" className="modal-close" onClick={closeLessonsModal}>✕</button>
            </div>

            <div className="class-lessons-body">
              {lessonsError && (
                <div className="lessons-error-banner">{lessonsError}</div>
              )}

              <section className="class-students-section">
                <h4>
                  Class students ({classStudentsInLessons.length})
                  {classStudentsInLessons.length > 0 && (
                    <> · Active ({activeStudentCount})</>
                  )}
                  {selectedEnrolStudentList.length > 0 && (
                    <> · Selected ({selectedEnrolStudentList.length})</>
                  )}
                </h4>
                <div className="mini-table-wrap active-students-wrap">
                  <table className="mini-table">
                    <thead>
                      <tr>
                        <th className="check-col">
                          <input
                            type="checkbox"
                            title="Select all students"
                            checked={
                              classStudentsInLessons.length > 0
                              && classStudentsInLessons.every((s) => selectedEnrolStudentIds[s.student_id])
                            }
                            onChange={(e) => toggleAllEnrolStudents(e.target.checked)}
                          />
                        </th>
                        <th>Name</th>
                        <th>Sex</th>
                        <th>School</th>
                        <th>Form</th>
                        <th>Status</th>
                      </tr>
                    </thead>
                    <tbody>
                      {lessonsLoading && (
                        <tr><td colSpan="6">Loading…</td></tr>
                      )}
                      {!lessonsLoading && classStudentsInLessons.map((s) => (
                        <tr
                          key={s.student_id}
                          className={[
                            s.status === 1 ? 'row-active-student' : s.status === 0 ? 'row-inactive-student' : '',
                            selectedEnrolStudentIds[s.student_id] ? 'row-selected' : '',
                          ].filter(Boolean).join(' ')}
                          onClick={() => toggleEnrolStudent(s.student_id)}
                        >
                          <td className="check-col" onClick={(e) => e.stopPropagation()}>
                            <input
                              type="checkbox"
                              checked={Boolean(selectedEnrolStudentIds[s.student_id])}
                              onChange={() => toggleEnrolStudent(s.student_id)}
                            />
                          </td>
                          <td>{s.student_name}</td>
                          <td>{s.sex || '—'}</td>
                          <td>{s.school_code || '—'}{s.school_name ? ` — ${s.school_name}` : ''}</td>
                          <td>{s.form || '—'}</td>
                          <td>
                            <button
                              type="button"
                              className={`status-toggle ${s.status === 1 ? 'is-active' : 'is-inactive'}`}
                              disabled={togglingStudentId === s.student_id}
                              onClick={(e) => {
                                e.stopPropagation();
                                handleToggleStudentStatus(s, 'lessons');
                              }}
                              title="Click to toggle active/inactive in this class"
                            >
                              {togglingStudentId === s.student_id
                                ? '…'
                                : classStudentStatusLabel(s.status)}
                            </button>
                          </td>
                        </tr>
                      ))}
                      {!lessonsLoading && classStudentsInLessons.length === 0 && (
                        <tr><td colSpan="6">No students enrolled in this class.</td></tr>
                      )}
                    </tbody>
                  </table>
                </div>
              </section>

              <div className="enrol-selected-toolbar">
                <button
                  type="button"
                  className="batch-save-btn"
                  disabled={
                    enrollingStudents
                    || selectedEnrolStudentList.length === 0
                    || selectedEnrolLessonList.length === 0
                  }
                  onClick={handleEnrolSelectedStudents}
                >
                  {enrollingStudents
                    ? 'Enrolling…'
                    : `Enrol selected (${selectedEnrolStudentList.length} students → ${selectedEnrolLessonList.length} lessons)`}
                </button>
              </div>

              <section className="class-students-section">
                <h4>
                  Existing lessons ({existingLessons.length})
                  {selectedEnrolLessonList.length > 0 && (
                    <> · Selected ({selectedEnrolLessonList.length})</>
                  )}
                </h4>
                <div className="mini-table-wrap">
                  <table className="mini-table">
                    <thead>
                      <tr>
                        <th className="check-col">
                          <input
                            type="checkbox"
                            title="Select all lessons"
                            checked={
                              existingLessons.length > 0
                              && existingLessons.every((l) => selectedEnrolLessonIds[l.id])
                            }
                            onChange={(e) => toggleAllEnrolLessons(e.target.checked)}
                          />
                        </th>
                        <th>Date</th>
                        <th>Start</th>
                        <th>End</th>
                        <th>Duration</th>
                        <th>Teacher</th>
                        <th>Room</th>
                        <th>Price</th>
                        <th># Stu</th>
                      </tr>
                    </thead>
                    <tbody>
                      {lessonsLoading && (
                        <tr><td colSpan="9">Loading…</td></tr>
                      )}
                      {!lessonsLoading && existingLessons.map((l) => (
                        <tr
                          key={l.id}
                          className={selectedEnrolLessonIds[l.id] ? 'row-selected' : ''}
                          onClick={() => toggleEnrolLesson(l.id)}
                        >
                          <td className="check-col" onClick={(e) => e.stopPropagation()}>
                            <input
                              type="checkbox"
                              checked={Boolean(selectedEnrolLessonIds[l.id])}
                              onChange={() => toggleEnrolLesson(l.id)}
                            />
                          </td>
                          <td>{l.date}</td>
                          <td>{l.start_time || '—'}</td>
                          <td>{l.end_time || '—'}</td>
                          <td>{lessonDurationLabel(l.start_time, l.end_time)}</td>
                          <td>{l.teacher || l.teacher_id || '—'}</td>
                          <td>{l.room_id || '—'}</td>
                          <td>{l.unit_price ?? '—'}</td>
                          <td>{l.student_count ?? 0}</td>
                        </tr>
                      ))}
                      {!lessonsLoading && existingLessons.length === 0 && (
                        <tr><td colSpan="9">No lessons yet.</td></tr>
                      )}
                    </tbody>
                  </table>
                </div>
              </section>

              <section className="class-students-section">
                <h4>Add Lessons</h4>
                {lessonsClassDetail && (
                  <p className="lessons-schedule-hint">
                    Class schedule: {DAYS.find((d) => d.value === (lessonsClassDetail.day ?? 0))?.label || '—'}
                    {' '}{lessonsClassDetail.start_time || '—'} – {lessonsClassDetail.end_time || '—'}
                    {' '}(weekly from next class day)
                    {lessonsClassDetail.unit_price != null && (
                      <> · Class unit rate: {Number(lessonsClassDetail.unit_price).toFixed(1)}</>
                    )}
                  </p>
                )}
                <div className="add-lessons-toolbar">
                  <label className="lesson-count-field">
                    No. of lessons
                    <input
                      type="number"
                      min="1"
                      max="24"
                      value={lessonCount}
                      onChange={(e) => setLessonCount(e.target.value)}
                    />
                  </label>
                  <button
                    type="button"
                    className="edit-row-btn"
                    disabled={lessonsLoading || !lessonsClassDetail}
                    onClick={handleGenerateLessons}
                  >
                    Generate
                  </button>
                  <button
                    type="button"
                    className="batch-save-btn"
                    disabled={creatingLessons || lessonDrafts.length === 0 || !lessonsClassDetail}
                    onClick={handleCreateLessons}
                  >
                    {creatingLessons ? 'Saving…' : `Save ${lessonDrafts.length} lesson(s)`}
                  </button>
                  {lessonDraftsTotalPrice != null && (
                    <span className="lessons-total-price">
                      Total: {lessonDraftsTotalPrice}
                    </span>
                  )}
                </div>
                <label className="enrol-active-checkbox">
                  <input
                    type="checkbox"
                    checked={enrolActiveStudents}
                    onChange={(e) => setEnrolActiveStudents(e.target.checked)}
                    disabled={selectedEnrolStudentList.length > 0}
                  />
                  {selectedEnrolStudentList.length > 0
                    ? `Enrol ${selectedEnrolStudentList.length} selected student(s) in ${selectedDraftEnrolCount} checked new lesson(s) on save`
                    : 'Enrol all active class students in checked new lessons on save'}
                  {!selectedEnrolStudentList.length && enrolActiveStudents && activeStudentCount > 0 && (
                    <> ({activeStudentCount} per lesson)</>
                  )}
                </label>

                {lessonDrafts.length > 0 && (
                  <div className="mini-table-wrap lesson-drafts-wrap">
                    <table className="mini-table lesson-drafts-table">
                      <thead>
                        <tr>
                          <th className="check-col" title="Enrol on save">Enrol</th>
                          <th>#</th>
                          <th>Date</th>
                          <th>Start</th>
                          <th>End</th>
                          <th>Duration</th>
                          <th>Price</th>
                          <th># Stu</th>
                          <th>Teacher</th>
                          <th>Room</th>
                          <th />
                        </tr>
                      </thead>
                      <tbody>
                        {lessonDrafts.map((row, index) => {
                          const duration = lessonDurationLabel(row.start_time, row.end_time);
                          const price = lessonStoredPrice(
                            lessonsClassDetail?.unit_price,
                            row.start_time,
                            row.end_time,
                          );
                          const draftStudentCount = selectedEnrolStudentList.length > 0
                            ? selectedEnrolStudentList.length
                            : (enrolActiveStudents && row.selectedForEnrol !== false ? activeStudentCount : 0);
                          return (
                          <tr key={row.key}>
                            <td className="check-col">
                              <input
                                type="checkbox"
                                checked={row.selectedForEnrol !== false}
                                onChange={(e) => toggleDraftEnrol(row.key, e.target.checked)}
                                title="Enrol selected students in this lesson on save"
                              />
                            </td>
                            <td>{index + 1}</td>
                            <td>
                              <input
                                type="date"
                                className="lesson-date-input"
                                value={row.date}
                                onChange={(e) => updateLessonDraft(index, 'date', e.target.value)}
                              />
                            </td>
                            <td>
                              <TimeHmRow
                                compact
                                value={row.start_time}
                                onChange={(t) => updateLessonDraft(index, 'start_time', t)}
                                ariaLabelPrefix={`Lesson ${index + 1} start`}
                              />
                            </td>
                            <td>
                              <TimeHmRow
                                compact
                                value={row.end_time}
                                onChange={(t) => updateLessonDraft(index, 'end_time', t)}
                                ariaLabelPrefix={`Lesson ${index + 1} end`}
                              />
                            </td>
                            <td className="lesson-computed-cell">{duration}</td>
                            <td className="lesson-computed-cell">{price ?? '—'}</td>
                            <td className="lesson-computed-cell">{draftStudentCount}</td>
                            <td>
                              <select
                                className="lesson-teacher-select"
                                value={row.teacher_id}
                                onChange={(e) => updateLessonDraft(index, 'teacher_id', e.target.value)}
                              >
                                {teachers.map((t) => (
                                  <option key={t.teacher_id} value={t.teacher_id}>
                                    {t.name || t.teacher_id}
                                  </option>
                                ))}
                              </select>
                            </td>
                            <td>
                              <select
                                className="lesson-room-select"
                                value={row.room_id}
                                onChange={(e) => updateLessonDraft(index, 'room_id', e.target.value)}
                              >
                                {ROOMS.map((r) => (
                                  <option key={r.value || 'none'} value={r.value}>{r.label}</option>
                                ))}
                              </select>
                            </td>
                            <td>
                              <button
                                type="button"
                                className="lesson-draft-delete-btn"
                                title="Remove this lesson"
                                disabled={creatingLessons}
                                onClick={() => removeLessonDraft(index)}
                              >
                                ✕
                              </button>
                            </td>
                          </tr>
                          );
                        })}
                      </tbody>
                    </table>
                  </div>
                )}
              </section>
            </div>
          </div>
        </div>
      )}
    </section>
  );
}
