import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import './payment-print.css';
import { invoiceSendService, paymentsService, printPortalService } from '../../services';
import { PDFDocument } from 'pdf-lib';

const BANK = {
  0: '公司帳 (0)',
  1: '私人帳 (1)',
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

const defaultFromISO = () => {
  const fy = hkFiscalYearStartISO();
  return `${Number(fy.slice(0, 4))}-01-01`;
};

/** Normalize to R + 6 digits when possible (R260401). */
const normalizeRef = (raw) => {
  const t = String(raw || '')
    .trim()
    .toUpperCase()
    .replace(/\s+/g, '');
  if (!t) return '';
  const digits = t.replace(/^R/, '').replace(/\D/g, '');
  if (digits.length >= 6) return `R${digits.slice(0, 6)}`;
  if (digits.length > 0) return `R${digits.padStart(6, '0')}`;
  return t.startsWith('R') ? t : `R${t}`;
};

const receiptRefOf = (row) => row?.receipt_ref || row?.receiptRef || '';

/** PDF viewer params: fit page in box, hide chrome, no inner scrollbar. */
const pdfEmbedSrc = (blobUrl) =>
  blobUrl ? `${blobUrl}#view=FitH&toolbar=0&navpanes=0&scrollbar=0&statusbar=0` : '';

const ROT_STORAGE_KEY = 'payment-print-photo-rotations';
const PRINT_REVERSE_KEY = 'payment-print-reverse';
const PRINT_COLOR_KEY = 'payment-print-color-mode';
const PRINT_PORTAL_PRESET = 'plain_a5';
/** ISO A5 landscape in PDF points (210 × 148 mm). */
const A5L_W = 595.28;
const A5L_H = 419.53;
const PRINT_DPI_SCALE = 2;

const blobFromUrl = async (url) => {
  const res = await fetch(url);
  if (!res.ok) throw new Error('Could not read file for print');
  return res.blob();
};

const canvasToJpegBlob = (canvas, quality = 0.92) =>
  new Promise((resolve, reject) => {
    canvas.toBlob((b) => (b ? resolve(b) : reject(new Error('Could not encode image'))), 'image/jpeg', quality);
  });

const applyCanvasGrayscale = (ctx, w, h) => {
  const imageData = ctx.getImageData(0, 0, w, h);
  const { data } = imageData;
  for (let i = 0; i < data.length; i += 4) {
    const g = 0.299 * data[i] + 0.587 * data[i + 1] + 0.114 * data[i + 2];
    data[i] = g;
    data[i + 1] = g;
    data[i + 2] = g;
  }
  ctx.putImageData(imageData, 0, 0);
};

const pageIsA5Landscape = (w, h, tol = 3) =>
  Math.abs(w - A5L_W) <= tol && Math.abs(h - A5L_H) <= tol;

/** Scale a source PDF page onto a blank A5 landscape page. */
const addPdfPageToA5Landscape = async (mergedPdf, srcDoc, pageIndex) => {
  const srcPage = srcDoc.getPage(pageIndex);
  const w = srcPage.getWidth();
  const h = srcPage.getHeight();
  if (pageIsA5Landscape(w, h)) {
    const [copied] = await mergedPdf.copyPages(srcDoc, [pageIndex]);
    mergedPdf.addPage(copied);
    return;
  }
  const scale = Math.min(A5L_W / w, A5L_H / h);
  const drawW = w * scale;
  const drawH = h * scale;
  const x = (A5L_W - drawW) / 2;
  const y = (A5L_H - drawH) / 2;
  const [embedded] = await mergedPdf.embedPages([srcPage]);
  const pdfPage = mergedPdf.addPage([A5L_W, A5L_H]);
  pdfPage.drawPage(embedded, { x, y, width: drawW, height: drawH });
};

/** Photo → exact A5 landscape page (matches on-screen preview). */
const addPhotoToMergedPdf = async (mergedPdf, page, rotation, grayscale) => {
  const blob = await blobFromUrl(page.url);
  if (page.isPdf) {
    const pdfBytes = await blob.arrayBuffer();
    const src = await PDFDocument.load(pdfBytes);
    const indices = src.getPageIndices();
    for (const idx of indices) {
      await addPdfPageToA5Landscape(mergedPdf, src, idx);
    }
    return;
  }

  const img = await createImageBitmap(blob);
  const deg = ((rotation % 360) + 360) % 360;
  const rad = (deg * Math.PI) / 180;
  const swapped = deg % 180 !== 0;
  const effW = swapped ? img.height : img.width;
  const effH = swapped ? img.width : img.height;
  const margin = 0.94;
  const fitScale = Math.min((A5L_W * margin) / effW, (A5L_H * margin) / effH);
  const pxScale = PRINT_DPI_SCALE;
  const canvasW = Math.round(A5L_W * pxScale);
  const canvasH = Math.round(A5L_H * pxScale);

  const canvas = document.createElement('canvas');
  canvas.width = canvasW;
  canvas.height = canvasH;
  const ctx = canvas.getContext('2d');
  ctx.fillStyle = '#fff';
  ctx.fillRect(0, 0, canvasW, canvasH);
  ctx.save();
  ctx.translate(canvasW / 2, canvasH / 2);
  ctx.rotate(rad);
  ctx.scale(pxScale * fitScale, pxScale * fitScale);
  ctx.drawImage(img, -img.width / 2, -img.height / 2);
  ctx.restore();
  if (grayscale) applyCanvasGrayscale(ctx, canvasW, canvasH);

  const refs = page.refs || '';
  if (refs) {
    ctx.save();
    ctx.fillStyle = 'rgba(255, 255, 255, 0.85)';
    ctx.font = `bold ${Math.round(11 * pxScale)}px sans-serif`;
    ctx.textAlign = 'right';
    ctx.textBaseline = 'top';
    const pad = 8 * pxScale;
    const textW = ctx.measureText(refs).width;
    ctx.fillRect(canvasW - pad - textW - 4 * pxScale, pad - 2, textW + 8 * pxScale, 14 * pxScale);
    ctx.fillStyle = '#000';
    ctx.fillText(refs, canvasW - pad, pad);
    ctx.restore();
  }

  const jpgBytes = await (await canvasToJpegBlob(canvas, 0.92)).arrayBuffer();
  const jpgImage = await mergedPdf.embedJpg(jpgBytes);
  const pdfPage = mergedPdf.addPage([A5L_W, A5L_H]);
  pdfPage.drawImage(jpgImage, { x: 0, y: 0, width: A5L_W, height: A5L_H });
};

const loadSavedRotations = () => {
  try {
    const raw = localStorage.getItem(ROT_STORAGE_KEY);
    const obj = raw ? JSON.parse(raw) : {};
    return obj && typeof obj === 'object' ? obj : {};
  } catch {
    return {};
  }
};

const persistRotation = (key, deg) => {
  const all = loadSavedRotations();
  all[key] = ((Number(deg) % 360) + 360) % 360;
  try {
    localStorage.setItem(ROT_STORAGE_KEY, JSON.stringify(all));
  } catch {
    /* ignore quota */
  }
};

/** Default rotation so portrait phone shots read upright on A5 landscape. */
const presetRotationForImage = (w, h) => {
  if (!w || !h) return 0;
  if (h > w * 1.05) return 90;
  if (w > h * 1.05) return 270;
  return 0;
};

/** Group flat preview pages into photo + invoice bundles (preview build order). */
const groupPrintPages = (pages) => {
  const groups = [];
  let current = null;
  for (const page of pages) {
    if (page.type === 'photo') {
      if (current) groups.push(current);
      current = { photo: page, invoices: [] };
    } else if (page.type === 'invoice') {
      if (!current) current = { photo: null, invoices: [] };
      current.invoices.push(page);
    }
  }
  if (current) groups.push(current);
  return groups;
};

const flattenPrintGroups = (groups) =>
  groups.flatMap((g) => [...(g.photo ? [g.photo] : []), ...g.invoices]);

/** Reverse ref/group order; within each ref keep photo then receipt(s). */
const orderPagesForPrint = (pages, reverse) => {
  const groups = groupPrintPages(pages);
  if (reverse) groups.reverse();
  return flattenPrintGroups(groups);
};

const sortPrintKeys = (a, b) => {
  const ra = receiptRefOf(a);
  const rb = receiptRefOf(b);
  if (ra && rb && ra !== rb) return ra.localeCompare(rb);
  if (ra && !rb) return -1;
  if (!ra && rb) return 1;
  const da = a.pay_date || '';
  const db = b.pay_date || '';
  if (da !== db) return da.localeCompare(db);
  return (a.transaction_id || 0) - (b.transaction_id || 0);
};

/** FNV-1a 32-bit (dual seed) — works on HTTP where crypto.subtle is unavailable. */
const fnv1aHex = (bytes) => {
  let h1 = 2166136261;
  let h2 = 2166136261 ^ 0x9e3779b9;
  for (let i = 0; i < bytes.length; i += 1) {
    h1 ^= bytes[i];
    h1 = Math.imul(h1, 16777619);
    h2 ^= bytes[i];
    h2 = Math.imul(h2, 2246822519);
  }
  return `${(h1 >>> 0).toString(16).padStart(8, '0')}${(h2 >>> 0).toString(16).padStart(8, '0')}`;
};

/** Stable key for grouping identical receipt photos (shared parent photo). */
const photoBlobKey = async (blob) => {
  const buf = await blob.arrayBuffer();
  const bytes = new Uint8Array(buf);
  const subtle =
    typeof window !== 'undefined' && window.crypto && window.crypto.subtle;
  if (subtle) {
    const hash = await window.crypto.subtle.digest('SHA-256', buf);
    return [...new Uint8Array(hash)].map((b) => b.toString(16).padStart(2, '0')).join('');
  }
  return fnv1aHex(bytes);
};

const isPdfBlob = (blob) =>
  blob && (blob.type === 'application/pdf' || (blob.type || '').includes('pdf'));

/** Parse axios blob error bodies (NAS/local API returns JSON inside blob responses). */
const blobErrorMessage = async (err, fallback = 'Request failed') => {
  const data = err?.response?.data;
  if (data instanceof Blob) {
    try {
      const text = await data.text();
      try {
        const json = JSON.parse(text);
        return json.reason || json.error || json.message || text || fallback;
      } catch {
        return text || fallback;
      }
    } catch {
      /* ignore */
    }
  }
  return err?.response?.data?.reason || err?.message || fallback;
};

const validatePhotoBlob = (blob) => {
  if (!blob || (typeof blob.size === 'number' && blob.size === 0)) {
    throw new Error('Empty photo response from server');
  }
  if (blob.type && blob.type.includes('json')) {
    throw new Error('Server returned JSON instead of a photo (check login / API URL)');
  }
  return blob;
};


/** Run async mapper with limited concurrency. */
const mapPool = async (items, concurrency, mapper) => {
  const results = new Array(items.length);
  let next = 0;
  const workers = Array.from({ length: Math.min(concurrency, Math.max(items.length, 0)) }, async () => {
    while (next < items.length) {
      const i = next;
      next += 1;
      results[i] = await mapper(items[i], i);
    }
  });
  await Promise.all(workers);
  return results;
};

/**
 * Group rows by identical parent photo (SHA-256). Photos download in parallel.
 */
const groupRowsForPrint = async (ordered, loadPhotoBlob, { concurrency = 8, onProgress } = {}) => {
  const withPhoto = ordered.filter((row) => row.has_receipt_photo);
  let done = 0;
  const total = withPhoto.length;
  const fetched = await mapPool(withPhoto, concurrency, async (row) => {
    let blob = null;
    let key = `solo-${row.transaction_id}`;
    let error = null;
    try {
      blob = validatePhotoBlob(await loadPhotoBlob(row.transaction_id));
      key = await photoBlobKey(blob);
    } catch (err) {
      blob = null;
      error = await blobErrorMessage(err, 'Could not download photo');
      key = `solo-${row.transaction_id}`;
    }
    done += 1;
    if (onProgress) onProgress(done, total, 'photos');
    return { tid: row.transaction_id, blob, key, error };
  });

  const byTid = new Map(fetched.map((f) => [f.tid, f]));
  const groups = [];
  const hashToGroup = new Map();
  for (const row of ordered) {
    const f = byTid.get(row.transaction_id);
    const key = f?.key || `solo-${row.transaction_id}`;
    const blob = f?.blob || null;
    const photoError = f?.error || null;
    if (!hashToGroup.has(key)) {
      const g = { key, rows: [], blob, photoError };
      hashToGroup.set(key, g);
      groups.push(g);
    }
    hashToGroup.get(key).rows.push(row);
    if (blob && !hashToGroup.get(key).blob) hashToGroup.get(key).blob = blob;
    if (photoError && !hashToGroup.get(key).photoError) {
      hashToGroup.get(key).photoError = photoError;
    }
  }
  return groups;
};

const revokeUrls = (urls) => {
  (urls || []).forEach((u) => {
    try {
      URL.revokeObjectURL(u);
    } catch {
      /* ignore */
    }
  });
};

/** Skeleton pages (photo → receipts) before PDFs finish loading. */
const buildSkeletonPages = (groups) => {
  const pages = [];
  for (const g of groups) {
    const refs = g.rows.map((r) => receiptRefOf(r) || '—').join(' · ');
    if (g.blob || g.rows.some((r) => r.has_receipt_photo)) {
      pages.push({
        type: 'photo',
        key: g.key,
        refs,
        invoiceIds: g.rows.map((r) => r.transaction_id),
        loading: !g.blob,
        url: null,
        isPdf: false,
      });
    }
    for (const row of g.rows) {
      pages.push({
        type: 'invoice',
        key: `inv-${row.transaction_id}`,
        ref: receiptRefOf(row) || '—',
        transactionId: row.transaction_id,
        studentName: row.student_name || '',
        loading: true,
        url: null,
      });
    }
  }
  return pages;
};

/**
 * Attach photo URLs + download invoice PDFs in parallel (progressive updates).
 */
const fillPreviewPages = async (groups, pages, { concurrency = 8, onPages, onProgress } = {}) => {
  const urls = [];

  for (const g of groups) {
    const photoPage = pages.find((p) => p.type === 'photo' && p.key === g.key);
    if (!photoPage) continue;
    if (g.blob) {
      const url = URL.createObjectURL(g.blob);
      urls.push(url);
      photoPage.url = url;
      photoPage.isPdf = isPdfBlob(g.blob);
      photoPage.loading = false;
    } else {
      photoPage.loading = false;
      photoPage.type = 'error';
      photoPage.message =
        g.photoError || `Photo missing for ${photoPage.refs} (not on NAS — run ./scripts/nas-sync-data.sh)`;
    }
  }
  if (onPages) onPages(pages.map((p) => ({ ...p })), urls);

  const invoicePages = pages.filter((p) => p.type === 'invoice');
  let done = 0;
  const total = invoicePages.length;
  await mapPool(invoicePages, concurrency, async (page) => {
    const tid = page.transactionId;
    const ref = page.ref;
    try {
      const res = await invoiceSendService.downloadPdf(tid);
      const url = URL.createObjectURL(res.data);
      urls.push(url);
      page.url = url;
      page.loading = false;
    } catch {
      page.type = 'error';
      page.key = `err-${tid}`;
      page.message = `Could not load PDF for #${tid} (${ref})`;
      page.loading = false;
    }
    done += 1;
    if (onProgress) onProgress(done, total, 'pdfs');
    if (onPages) onPages(pages.map((p) => ({ ...p })), urls);
  });

  return { pages, urls };
};

function PhotoPage({ page, rotation, onRotate, onAutoOrient, showControls }) {
  const imgRef = useRef(null);
  const autoDone = useRef(false);

  // Reset auto-orient when photo URL changes
  useEffect(() => {
    autoDone.current = false;
  }, [page.url, page.key]);

  const handleLoad = () => {
    const img = imgRef.current;
    if (!img || autoDone.current || page.isPdf) return;
    autoDone.current = true;
    const preset = presetRotationForImage(img.naturalWidth, img.naturalHeight);
    onAutoOrient(page.key, preset);
  };

  const deg = ((rotation % 360) + 360) % 360;
  const swapped = deg % 180 !== 0;

  return (
    <div className="a5l-sheet photo-sheet" data-photo-key={page.key}>
      <div className="ref-stamp">{page.refs}</div>
      <div className={`photo-stage${swapped ? ' swapped' : ''}`}>
        {page.loading || !page.url ? (
          <p className="page-loading">Loading photo…</p>
        ) : page.isPdf ? (
          <iframe title={`photo-${page.key}`} src={page.url} className="photo-pdf" />
        ) : (
          <div
            className="photo-rot-box"
            style={{
              transform: `rotate(${deg}deg)`,
              width: swapped ? '148mm' : '100%',
              height: swapped ? '210mm' : '100%',
            }}
          >
            <img
              ref={imgRef}
              src={page.url}
              alt={page.refs}
              className="photo-img"
              onLoad={handleLoad}
            />
          </div>
        )}
      </div>
      {showControls && !page.isPdf && page.url && !page.loading && (
        <div className="sheet-toolbar no-print">
          <button type="button" onClick={() => onRotate(page.key)}>
            Rotate 90°
          </button>
          <span className="rot-label">{deg}°</span>
        </div>
      )}
    </div>
  );
}

function InvoicePage({ page }) {
  return (
    <div className="a5l-sheet invoice-sheet">
      <div className="invoice-label no-print">
        {page.ref} · #{page.transactionId} · {page.studentName}
      </div>
      {page.loading || !page.url ? (
        <div className="page-loading">Loading receipt PDF…</div>
      ) : (
        <embed
          src={pdfEmbedSrc(page.url)}
          type="application/pdf"
          className="invoice-embed"
          title={`invoice-${page.transactionId}`}
        />
      )}
    </div>
  );
}

function PreviewModal({
  title,
  pages,
  loading,
  progress,
  rotations,
  printReverse,
  printColorMode,
  printing,
  printStatus,
  printError,
  onPrintReverseChange,
  onPrintColorModeChange,
  onRotate,
  onAutoOrient,
  onClose,
  onPrint,
}) {
  if (!pages) return null;
  const grayscalePreview = printColorMode === 'grayscale';
  const statusLine = printError
    ? printError
    : printing
      ? printStatus || 'Sending to printer…'
      : printStatus || (loading ? progress || 'Loading…' : '');
  return (
    <div className="pp-modal-backdrop" role="dialog" aria-modal="true">
      <div className="pp-modal">
        <div className="pp-modal-bar no-print">
          <div className="pp-modal-title-wrap">
            <strong>{title}</strong>
            {statusLine ? (
              <span className={`pp-modal-status${printError ? ' is-error' : ''}`}>{statusLine}</span>
            ) : null}
          </div>
          <div className="pp-modal-actions">
            <label className="pp-print-opt" title="Always A5 landscape (210×148 mm)">
              Print
              <select
                value={printColorMode}
                onChange={(e) => onPrintColorModeChange(e.target.value)}
              >
                <option value="grayscale">Grayscale</option>
                <option value="color">Color</option>
              </select>
            </label>
            <label className="pp-reverse-check" title="Highest ref first; photo then receipt within each ref">
              <input
                type="checkbox"
                checked={printReverse}
                onChange={(e) => onPrintReverseChange(e.target.checked)}
              />
              Reverse order
            </label>
            <button type="button" className="pp-btn primary" onClick={onPrint} disabled={loading || printing}>
              {printing ? 'Sending…' : 'Send to printer'}
            </button>
            <button type="button" className="pp-btn" onClick={onClose}>
              Close
            </button>
          </div>
        </div>
        <div
          className={`pp-modal-body${grayscalePreview ? ' pp-grayscale-preview' : ''}`}
          id="payment-print-preview-body"
        >
          {pages.map((page) => {
            if (page.type === 'photo') {
              return (
                <PhotoPage
                  key={page.key}
                  page={page}
                  rotation={rotations[page.key] || 0}
                  onRotate={onRotate}
                  onAutoOrient={onAutoOrient}
                  showControls
                />
              );
            }
            if (page.type === 'invoice') {
              return <InvoicePage key={page.key} page={page} />;
            }
            return (
              <div key={page.key} className="a5l-sheet error-sheet">
                <p>{page.message}</p>
              </div>
            );
          })}
        </div>
      </div>
    </div>
  );
}

export default function PaymentPrintPage() {
  const [bankFilter, setBankFilter] = useState('0');
  const [fromDate, setFromDate] = useState(defaultFromISO);
  const [toDate, setToDate] = useState(() => hkOffsetDateISO(1));
  const [monthFrom, setMonthFrom] = useState('26-03-04');
  const [refStart, setRefStart] = useState('R260401');
  const [refEnd, setRefEnd] = useState('');
  const [payments, setPayments] = useState([]);
  const [loading, setLoading] = useState(false);
  const [busy, setBusy] = useState(false);
  const [printing, setPrinting] = useState(false);
  const [printStatus, setPrintStatus] = useState('');
  const [printError, setPrintError] = useState('');
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [printSelected, setPrintSelected] = useState({});
  const [preview, setPreview] = useState(null); // { title, pages, urls, loading, progress }
  const [rotations, setRotations] = useState(() => loadSavedRotations());
  const [printReverse, setPrintReverse] = useState(
    () => localStorage.getItem(PRINT_REVERSE_KEY) === '1'
  );
  const [printColorMode, setPrintColorMode] = useState(() => {
    const saved = localStorage.getItem(PRINT_COLOR_KEY);
    return saved === 'color' ? 'color' : 'grayscale';
  });
  const objectUrlsRef = useRef([]);
  const previewGenRef = useRef(0);

  const clearPreview = useCallback(() => {
    previewGenRef.current += 1; // cancel in-flight load
    revokeUrls(objectUrlsRef.current);
    objectUrlsRef.current = [];
    setPreview(null);
    setBusy(false);
    setPrinting(false);
    setPrintStatus('');
    setPrintError('');
  }, []);

  useEffect(() => () => revokeUrls(objectUrlsRef.current), []);

  const load = useCallback(async () => {
    setLoading(true);
    setError('');
    try {
      const params = {
        from: fromDate,
        to: toDate,
        month_from: monthFrom.trim() || '26-03-04',
        pay_status: 2,
      };
      if (bankFilter !== 'all') params.bank = Number(bankFilter);
      const res = await paymentsService.list(params);
      setPayments(res.data?.payments || []);
    } catch (err) {
      setPayments([]);
      setError(err?.response?.data?.reason || err?.message || 'Failed to load payments');
    } finally {
      setLoading(false);
    }
  }, [bankFilter, fromDate, toDate, monthFrom]);

  useEffect(() => {
    load();
  }, [load]);

  const printableRows = useMemo(() => {
    const start = normalizeRef(refStart);
    const end = normalizeRef(refEnd);
    return payments
      .filter((p) => p.pay_status !== 0)
      .filter((p) => {
        const ref = normalizeRef(receiptRefOf(p));
        if (!ref) return false;
        // Default floor: always from R260401 unless user clears start
        if (start && ref.localeCompare(start) < 0) return false;
        if (end && ref.localeCompare(end) > 0) return false;
        return true;
      })
      .slice()
      .sort(sortPrintKeys);
  }, [payments, refStart, refEnd]);

  const loadPhotoBlob = useCallback(async (tid) => {
    const photoRes = await paymentsService.downloadReceiptPhoto(tid);
    return validatePhotoBlob(photoRes.data);
  }, []);

  const openPreview = useCallback(
    async (rows, title) => {
      if (!rows.length) {
        setError('Nothing to preview.');
        return;
      }
      const gen = ++previewGenRef.current;
      setBusy(true);
      setError('');
      setNotice('Preparing preview…');
      setRotations(loadSavedRotations());
      revokeUrls(objectUrlsRef.current);
      objectUrlsRef.current = [];
      setPreview({ title, pages: [], loading: true, progress: 'Loading photos…' });

      try {
        const seedIds = new Set(rows.map((r) => Number(r.transaction_id)));
        const isFullList = rows.length >= printableRows.length;
        // One photo pass only (full list or all printable to detect shared photos).
        const scope = (isFullList ? rows : printableRows).slice().sort(sortPrintKeys);

        const allGroups = await groupRowsForPrint(scope, loadPhotoBlob, {
          concurrency: 8,
          onProgress: (done, total) => {
            if (previewGenRef.current !== gen) return;
            setPreview((p) => (p ? { ...p, progress: `Photos ${done}/${total}` } : p));
          },
        });
        if (previewGenRef.current !== gen) return;

        let groups;
        let expanded;
        if (isFullList) {
          groups = allGroups;
          expanded = scope;
        } else {
          const expandedIds = new Set();
          const out = [];
          for (const g of allGroups) {
            const hit = g.rows.some((r) => seedIds.has(Number(r.transaction_id)));
            if (!hit) continue;
            for (const r of g.rows) {
              const id = Number(r.transaction_id);
              if (expandedIds.has(id)) continue;
              expandedIds.add(id);
              out.push(r);
            }
          }
          for (const r of rows) {
            const id = Number(r.transaction_id);
            if (!expandedIds.has(id)) {
              expandedIds.add(id);
              out.push(r);
            }
          }
          expanded = out.sort(sortPrintKeys);
          // Reuse blobs — filter groups, no second download
          groups = allGroups
            .map((g) => ({
              ...g,
              rows: g.rows.filter((r) => expandedIds.has(Number(r.transaction_id))),
            }))
            .filter((g) => g.rows.length > 0);
          // Hardcopy-only seeds not in a photo group
          for (const r of expanded) {
            if (groups.some((g) => g.rows.some((x) => Number(x.transaction_id) === Number(r.transaction_id)))) {
              continue;
            }
            groups.push({
              key: `solo-${r.transaction_id}`,
              rows: [r],
              blob: null,
            });
          }
        }

        const skeleton = buildSkeletonPages(groups);
        setPreview({ title, pages: skeleton, loading: true, progress: 'Loading PDFs…' });

        await fillPreviewPages(groups, skeleton, {
          concurrency: 8,
          onProgress: (done, total) => {
            if (previewGenRef.current !== gen) return;
            setPreview((p) => (p ? { ...p, progress: `PDFs ${done}/${total}` } : p));
          },
          onPages: (pages, urls) => {
            if (previewGenRef.current !== gen) return;
            objectUrlsRef.current = urls;
            setPreview((p) => (p ? { ...p, pages, loading: true } : p));
          },
        });

        if (previewGenRef.current !== gen) return;
        setPreview((p) => (p ? { ...p, loading: false, progress: '' } : p));
        setNotice(
          `Preview ready: ${expanded.length} receipt(s), ${groups.filter((g) => g.blob).length} photo(s).`
        );
      } catch (err) {
        if (previewGenRef.current !== gen) return;
        setError(err?.message || 'Failed to prepare preview');
        setPreview(null);
      } finally {
        if (previewGenRef.current === gen) setBusy(false);
      }
    },
    [loadPhotoBlob, printableRows]
  );

  const rotatePhoto = (key) => {
    setRotations((prev) => {
      const nextDeg = (((prev[key] || 0) + 90) % 360);
      persistRotation(key, nextDeg);
      return { ...prev, [key]: nextDeg };
    });
  };

  const autoOrientPhoto = (key, deg) => {
    setRotations((prev) => {
      if (prev[key] != null) return prev; // saved or already chosen
      const saved = loadSavedRotations()[key];
      if (saved != null) return { ...prev, [key]: saved };
      persistRotation(key, deg);
      return { ...prev, [key]: deg };
    });
  };

  const onPrintReverseChange = (checked) => {
    setPrintReverse(checked);
    try {
      localStorage.setItem(PRINT_REVERSE_KEY, checked ? '1' : '0');
    } catch {
      /* ignore */
    }
  };

  const onPrintColorModeChange = (mode) => {
    const next = mode === 'color' ? 'color' : 'grayscale';
    setPrintColorMode(next);
    try {
      localStorage.setItem(PRINT_COLOR_KEY, next);
    } catch {
      /* ignore */
    }
  };

  const sendToPrintPortal = async () => {
    if (!preview?.pages?.length) return;
    const printable = preview.pages.filter((p) => p.type === 'photo' || p.type === 'invoice');
    if (!printable.length) {
      setError('Nothing to print in this preview.');
      return;
    }

    const ordered = orderPagesForPrint(printable, printReverse);

    const grayscale = printColorMode === 'grayscale';
    const colorMode = grayscale ? 'monochrome' : 'color';

    setPrinting(true);
    setError('');
    setPrintError('');
    setPrintStatus(`Merging 0/${ordered.length}…`);

    try {
      const mergedPdf = await PDFDocument.create();

      for (let i = 0; i < ordered.length; i += 1) {
        const page = ordered[i];
        setPrintStatus(`Merging ${i + 1}/${ordered.length}…`);

        if (page.type === 'photo') {
          if (!page.url || page.loading) {
            throw new Error(`Photo not ready: ${page.refs || page.key}`);
          }
          await addPhotoToMergedPdf(
            mergedPdf,
            page,
            rotations[page.key] || 0,
            grayscale
          );
          continue;
        }

        if (page.type === 'invoice') {
          if (!page.url || page.loading) {
            throw new Error(`Receipt PDF not ready: ${page.ref || page.transactionId}`);
          }
          const invBlob = await blobFromUrl(page.url);
          const invBytes = await invBlob.arrayBuffer();
          const src = await PDFDocument.load(invBytes);
          for (const idx of src.getPageIndices()) {
            await addPdfPageToA5Landscape(mergedPdf, src, idx);
          }
        }
      }

      setPrintStatus('Sending merged PDF to print portal…');

      const mergedBytes = await mergedPdf.save();
      const mergedBlob = new Blob([mergedBytes], { type: 'application/pdf' });

      const form = new FormData();
      form.append('file', mergedBlob, `receipts-merged-${Date.now()}.pdf`);
      form.append('preset', PRINT_PORTAL_PRESET);
      form.append('color_mode', colorMode);
      form.append('copies', '1');

      const res = await printPortalService.print(form);
      if (!res.data?.ok) {
        throw new Error(res.data?.error || res.data?.message || 'Print failed');
      }

      const colorLabel = grayscale ? 'grayscale' : 'color';
      const doneMsg = `Sent ${ordered.length} A5 page(s) to Epson (${colorLabel}).`;
      setPrintStatus('Done — closing…');
      setNotice(doneMsg);
      setError('');
      setTimeout(() => clearPreview(), 600);
    } catch (err) {
      const msg = err?.response?.data?.reason || err?.message || 'Print portal failed';
      setPrintError(msg);
      setError(msg);
    } finally {
      setPrinting(false);
    }
  };

  const missingPhotoRows = useMemo(
    () => printableRows.filter((p) => !p.has_receipt_photo),
    [printableRows]
  );

  const selectedRows = useMemo(
    () => printableRows.filter((p) => printSelected[String(p.transaction_id)]),
    [printableRows, printSelected]
  );

  const allSelected =
    printableRows.length > 0 &&
    printableRows.every((r) => printSelected[String(r.transaction_id)]);

  const selectAll = () => {
    const next = {};
    printableRows.forEach((r) => {
      next[String(r.transaction_id)] = true;
    });
    setPrintSelected(next);
  };

  const unselectAll = () => setPrintSelected({});

  const toggleRow = (tid) => {
    const key = String(tid);
    setPrintSelected((p) => ({ ...p, [key]: !p[key] }));
  };

  return (
    <section className="card payment-print-workspace">
      <div className="workspace-head">
        <div>
          <h2>Print receipts + parent photos</h2>
          <p>
            Sorted by linked <code>ref_no</code> (from <strong>R260401</strong>). Order:{' '}
            <strong>one photo (all refs) → A5 receipts</strong>. Every page is{' '}
            <strong>A5 landscape</strong> — sent to <strong>print portal</strong> (Epson, no browser
            dialog). Choose <strong>Grayscale</strong> or <strong>Color</strong> before printing.
          </p>
        </div>
      </div>

      <div className="workspace-tools pp-filters">
        <label>
          Bank
          <select
            className="filter-select"
            value={bankFilter}
            onChange={(e) => setBankFilter(e.target.value)}
          >
            <option value="all">All</option>
            <option value="0">{BANK[0]}</option>
            <option value="1">{BANK[1]}</option>
          </select>
        </label>
        <label>
          From
          <input type="date" value={fromDate} onChange={(e) => setFromDate(e.target.value)} />
        </label>
        <label>
          To
          <input type="date" value={toDate} onChange={(e) => setToDate(e.target.value)} />
        </label>
        <label>
          Month ≥
          <input
            type="text"
            value={monthFrom}
            onChange={(e) => setMonthFrom(e.target.value)}
            style={{ width: 100 }}
          />
        </label>
        <label>
          Start ref
          <input
            type="text"
            value={refStart}
            onChange={(e) => setRefStart(e.target.value)}
            placeholder="R260401"
            style={{ width: 110 }}
            title="Inclusive start (default R260401)"
          />
        </label>
        <label>
          End ref
          <input
            type="text"
            value={refEnd}
            onChange={(e) => setRefEnd(e.target.value)}
            placeholder="(open)"
            style={{ width: 110 }}
            title="Inclusive end; leave blank for open end"
          />
        </label>
        <button type="button" onClick={load} disabled={loading || busy}>
          {loading ? 'Loading…' : 'Refresh'}
        </button>
      </div>

      {error && <p className="form-error">{error}</p>}
      {notice && <p className="form-notice">{notice}</p>}

      <p className="summary-line">
        {printableRows.length} receipt(s) in range
        {normalizeRef(refStart) ? ` ≥ ${normalizeRef(refStart)}` : ''}
        {normalizeRef(refEnd) ? ` ≤ ${normalizeRef(refEnd)}` : ''}
        {' · '}
        {selectedRows.length} selected
        {' · '}
        {missingPhotoRows.length} missing photo
      </p>

      <div className="pp-actions">
        <button
          type="button"
          className="pp-btn primary"
          disabled={busy || !selectedRows.length}
          onClick={() => {
            if (!selectedRows.length) {
              setError('Select at least one row first (click a row), or use Preview all.');
              return;
            }
            openPreview(selectedRows, `Preview selected · ${selectedRows.length}`);
          }}
        >
          Preview selected ({selectedRows.length})
        </button>
        <button
          type="button"
          className="pp-btn"
          disabled={busy || !printableRows.length}
          onClick={() =>
            openPreview(printableRows, `Preview all · ${printableRows.length}`)
          }
        >
          Preview all ({printableRows.length})
        </button>
        <button
          type="button"
          className="pp-btn"
          disabled={busy || !missingPhotoRows.length}
          onClick={() =>
            openPreview(
              missingPhotoRows,
              `Preview missing photos · ${missingPhotoRows.length}`
            )
          }
          title="Preview receipts in range with no parent photo (hardcopy slip)"
        >
          Preview missing photos ({missingPhotoRows.length})
        </button>
      </div>

      <div className="pp-table-wrap">
        <table className="pp-table">
          <thead>
            <tr>
              <th style={{ width: 36 }} title={allSelected ? 'Unselect all' : 'Select all'}>
                <input
                  type="checkbox"
                  checked={allSelected}
                  onChange={(e) => {
                    e.stopPropagation();
                    if (e.target.checked) selectAll();
                    else unselectAll();
                  }}
                  onClick={(e) => e.stopPropagation()}
                />
              </th>
              <th>R / ref</th>
              <th>Invoice #</th>
              <th>Student</th>
              <th>Pay date</th>
              <th>Photo</th>
              <th>Preview</th>
            </tr>
          </thead>
          <tbody>
            {printableRows.map((m) => {
              const tid = String(m.transaction_id);
              const selected = Boolean(printSelected[tid]);
              return (
                <tr
                  key={tid}
                  className={`${!receiptRefOf(m) ? 'row-warn ' : ''}${selected ? 'row-selected' : ''} row-clickable`}
                  onClick={() => toggleRow(tid)}
                >
                  <td onClick={(e) => e.stopPropagation()}>
                    <input
                      type="checkbox"
                      checked={selected}
                      onChange={() => toggleRow(tid)}
                    />
                  </td>
                  <td>{receiptRefOf(m) || '(not linked)'}</td>
                  <td>{m.transaction_id}</td>
                  <td>{m.student_name}</td>
                  <td>{m.pay_date || '—'}</td>
                  <td>{m.has_receipt_photo ? 'Yes' : 'Hardcopy'}</td>
                  <td onClick={(e) => e.stopPropagation()}>
                    <button
                      type="button"
                      className="pp-btn"
                      disabled={busy}
                      onClick={() =>
                        openPreview(
                          [m],
                          `Preview · ${receiptRefOf(m) || `#${m.transaction_id}`}`
                        )
                      }
                    >
                      Preview
                    </button>
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
        {!loading && printableRows.length === 0 && (
          <p className="empty-hint">No paid linked receipts in this ref / date range.</p>
        )}
      </div>

      {preview && (
        <PreviewModal
          title={preview.title}
          pages={preview.pages}
          loading={preview.loading}
          progress={preview.progress}
          rotations={rotations}
          printReverse={printReverse}
          printColorMode={printColorMode}
          printing={printing}
          printStatus={printStatus}
          printError={printError}
          onPrintReverseChange={onPrintReverseChange}
          onPrintColorModeChange={onPrintColorModeChange}
          onRotate={rotatePhoto}
          onAutoOrient={autoOrientPhoto}
          onClose={clearPreview}
          onPrint={sendToPrintPortal}
        />
      )}
    </section>
  );
}
