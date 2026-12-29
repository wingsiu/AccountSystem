#!/usr/bin/env node
/**
 * Scan ~/Desktop/receipt-backfill-2026-04 (or RECEIPT_BACKFILL_DIR) with tesseract,
 * extract amount/date, match against ark payments, write manifest.json for review UI.
 *
 * Usage:
 *   node scripts/receipt-backfill-scan.mjs
 *   RECEIPT_BACKFILL_DIR=/path node scripts/receipt-backfill-scan.mjs
 *
 * Needs: tesseract on PATH, backend .env for DB (or API_BASE + auth later).
 */
import fs from 'fs';
import path from 'path';
import { execFileSync } from 'child_process';
import { createRequire } from 'module';
import { fileURLToPath } from 'url';

const require = createRequire(import.meta.url);
const mysql = require('mysql2/promise');
const fingerprints = require('./lib/payer-fingerprints.cjs');

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const BACKFILL_DIR =
  process.env.RECEIPT_BACKFILL_DIR ||
  path.join(process.env.HOME || '', 'Desktop/receipt-backfill-2026-04');
const MONTH_FROM = process.env.MONTH_FROM || '26-01-01';
const MANIFEST = path.join(BACKFILL_DIR, 'manifest.json');
const FINGERPRINTS = path.join(BACKFILL_DIR, 'payer-fingerprints.json');
const PHOTOS_DIR =
  process.env.RECEIPT_PHOTOS_DIR ||
  path.join(__dirname, '../backend/data/receipt-photos');

const IMAGE_RE = /\.(jpe?g|png|webp|gif|heic|pdf)$/i;
const PHOTO_DATE_RE = /PHOTO-(\d{4})-(\d{2})-(\d{2})/i;
const AMOUNT_RE =
  /(?:HKD|HK\$|\$)\s*([1-9]\d{0,2}(?:,\d{3})*(?:\.\d{2})?|\d+\.\d{2})\b/gi;
const AMOUNT_RE_LOOSE =
  /\b([1-9]\d{0,2}(?:,\d{3})*\.\d{2}|\d{3,5}\.\d{2})\b/g;

function parseAmounts(text) {
  const found = [];
  const push = (raw, weight) => {
    const n = Number(String(raw).replace(/,/g, ''));
    if (!Number.isFinite(n) || n < 50 || n > 50000) return;
    // Tuition band preference
    let w = weight;
    if (n >= 500 && n <= 8000) w += 5;
    if (n > 20000) w -= 20; // often OCR junk (e.g. #42,636)
    found.push({ n, w });
  };

  let m;
  const reHkd = new RegExp(AMOUNT_RE.source, 'gi');
  while ((m = reHkd.exec(text)) !== null) {
    push(m[1], 30); // strong: currency-marked
  }
  const reLoose = new RegExp(AMOUNT_RE_LOOSE.source, 'g');
  while ((m = reLoose.exec(text)) !== null) {
    // Skip if looks glued to a digit/hash before (e.g. #42,636)
    const start = m.index;
    const prev = start > 0 ? text[start - 1] : '';
    if (prev === '#' || /\d/.test(prev)) continue;
    push(m[1], 5);
  }

  const best = new Map(); // n → weight
  for (const { n, w } of found) {
    best.set(n, Math.max(best.get(n) || 0, w));
  }
  return [...best.entries()]
    .sort((a, b) => b[1] - a[1] || b[0] - a[0])
    .map(([a]) => a);
}

function loadEnv() {
  const candidates = [
    path.join(__dirname, '../backend/.env'),
    path.join(__dirname, '../.env'),
  ];
  for (const p of candidates) {
    if (!fs.existsSync(p)) continue;
    const text = fs.readFileSync(p, 'utf8');
    for (const line of text.split('\n')) {
      const m = line.match(/^([A-Z0-9_]+)=(.*)$/);
      if (!m) continue;
      if (!process.env[m[1]]) process.env[m[1]] = m[2].replace(/^["']|["']$/g, '');
    }
  }
}

function listImages(dir) {
  return fs
    .readdirSync(dir)
    .filter((n) => IMAGE_RE.test(n) && !n.startsWith('.'))
    .map((n) => path.join(dir, n))
    .sort();
}

function ocrFile(filePath) {
  try {
    const out = execFileSync(
      'tesseract',
      [filePath, 'stdout', '-l', 'eng', '--psm', '6'],
      { encoding: 'utf8', maxBuffer: 10 * 1024 * 1024 }
    );
    return out || '';
  } catch (e) {
    return e.stdout || '';
  }
}

function parseDateFromName(filePath) {
  const base = path.basename(filePath);
  const m = base.match(PHOTO_DATE_RE);
  if (!m) return null;
  return `${m[1]}-${m[2]}-${m[3]}`;
}

const MONTH_NAME = {
  jan: 1, january: 1,
  feb: 2, february: 2,
  mar: 3, march: 3,
  apr: 4, april: 4,
  may: 5,
  jun: 6, june: 6,
  jul: 7, july: 7,
  aug: 8, august: 8,
  sep: 9, sept: 9, september: 9,
  oct: 10, october: 10,
  nov: 11, november: 11,
  dec: 12, december: 12,
};

function normalizeYmd(y, m, d) {
  const yi = Number(y);
  const mi = Number(m);
  const di = Number(d);
  if (!yi || mi < 1 || mi > 12 || di < 1 || di > 31) return null;
  // Backfill window — ignore nonsense years
  if (yi < 2025 || yi > 2027) return null;
  return `${yi}-${String(mi).padStart(2, '0')}-${String(di).padStart(2, '0')}`;
}

/** Collect candidate pay dates from OCR (not WhatsApp file name). */
function collectDatesFromText(text) {
  const found = [];
  const push = (ymd, index, weight = 0) => {
    if (!ymd) return;
    found.push({ ymd, index: index ?? 0, weight });
  };

  let m;
  const isoRe = /\b(20\d{2})[-/.](\d{1,2})[-/.](\d{1,2})\b/g;
  while ((m = isoRe.exec(text)) !== null) {
    push(normalizeYmd(m[1], m[2], m[3]), m.index);
  }

  // HK / bank: DD/MM/YYYY (or DD-MM-YYYY)
  const dmyRe = /\b(\d{1,2})[/.-](\d{1,2})[/.-](20\d{2})\b/g;
  while ((m = dmyRe.exec(text)) !== null) {
    let d = Number(m[1]);
    let mo = Number(m[2]);
    // If first part > 12 it must be day; if second > 12 swap assumption
    if (mo > 12 && d <= 12) {
      const t = d;
      d = mo;
      mo = t;
    }
    push(normalizeYmd(m[3], mo, d), m.index);
  }

  // 30 May 2026 / 30-May-2026
  const monRe =
    /\b(\d{1,2})\s*[- ]\s*(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\s*[- ]\s*(20\d{2})\b/gi;
  while ((m = monRe.exec(text)) !== null) {
    const mo = MONTH_NAME[m[2].toLowerCase()];
    push(normalizeYmd(m[3], mo, m[1]), m.index);
  }

  // May 30, 2026
  const monUsRe =
    /\b(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\s+(\d{1,2}),?\s+(20\d{2})\b/gi;
  while ((m = monUsRe.exec(text)) !== null) {
    const mo = MONTH_NAME[m[1].toLowerCase()];
    push(normalizeYmd(m[3], mo, m[2]), m.index);
  }

  return found;
}

function parseDateFromText(text) {
  if (!text) return null;
  const found = collectDatesFromText(text);
  if (!found.length) return null;

  const lower = text.toLowerCase();
  const boostNear = (idx) => {
    const window = lower.slice(Math.max(0, idx - 40), idx + 40);
    let w = 0;
    if (
      /pay\s*date|payment\s*date|transfer\s*date|txn\s*date|transaction|value\s*date|銀行|轉帳|交易|日期|付款/.test(
        window
      )
    ) {
      w += 50;
    }
    if (/time|時間|成功|completed|accepted/.test(window)) w += 15;
    return w;
  };

  for (const f of found) f.weight += boostNear(f.index);

  found.sort((a, b) => b.weight - a.weight || a.index - b.index);
  return found[0].ymd;
}

/** Pay date from screenshot OCR; filename PHOTO- date only as last resort. */
function resolvePayDate(filePath, ocrText) {
  const fromOcr = parseDateFromText(ocrText);
  const fromName = parseDateFromName(filePath);
  return {
    date: fromOcr || fromName || null,
    date_source: fromOcr ? 'ocr' : fromName ? 'filename' : null,
    file_date: fromName,
  };
}

function listLinkedInvoiceIds({ photosDir, prevDone }) {
  const linked = new Set();
  // Already confirmed in this backfill run
  for (const d of prevDone.values()) {
    if (d.confirmed_transaction_id) linked.add(Number(d.confirmed_transaction_id));
    for (const id of d.confirmed_transaction_ids || []) linked.add(Number(id));
  }
  // Already have a stored receipt photo: yyyy-mm-dd#invoiceNo.ext
  if (photosDir && fs.existsSync(photosDir)) {
    for (const name of fs.readdirSync(photosDir)) {
      const m = name.match(/#(\d+)\./);
      if (m) linked.add(Number(m[1]));
    }
  }
  return linked;
}

async function loadCandidates(conn, linkedIds = new Set()) {
  const [rows] = await conn.query(
    `
    SELECT
      t.id AS transaction_id,
      t.student_id,
      us.student_name,
      us.whatsapp_name,
      COALESCE(vtt.net, t.net) AS net,
      COALESCE(vtt.final_price, t.final_price) AS final_price,
      COALESCE(t.minus, vtt.minus, 0) AS minus,
      COALESCE(t.pay_status, 0) AS pay_status,
      DATE_FORMAT(t.pay_date, '%Y-%m-%d') AS pay_date,
      DATE_FORMAT(t.bank_date, '%Y-%m-%d') AS bank_date,
      t.bank,
      vtt.month AS month,
      vtt.class AS class,
      (
        SELECT COUNT(*)
        FROM transaction_lesson tl
        JOIN lesson_students ls ON ls.id = tl.lesson_stu_id
        JOIN lessons l ON l.id = ls.lesson_id
        WHERE tl.transaction_id = t.id
          AND MONTH(l.date) IN (7, 8)
      ) AS jul_aug_lesson_count,
      (
        SELECT COUNT(DISTINCT MONTH(l.date))
        FROM transaction_lesson tl
        JOIN lesson_students ls ON ls.id = tl.lesson_stu_id
        JOIN lessons l ON l.id = ls.lesson_id
        WHERE tl.transaction_id = t.id
          AND MONTH(l.date) IN (7, 8)
      ) AS jul_aug_months,
      (
        SELECT COUNT(*)
        FROM transactions tp
        WHERE tp.student_id = t.student_id
          AND COALESCE(tp.bank, 0) = 1
          AND COALESCE(tp.pay_status, 0) IN (1, 2)
          AND tp.id <> t.id
      ) AS prior_personal_bank_paid
    FROM transactions t
    JOIN user_students us ON us.id = t.student_id
    LEFT JOIN view_transaction_total vtt ON vtt.transaction_id = t.id
    WHERE t.student_id IS NOT NULL
      AND vtt.month IS NOT NULL
      AND vtt.month >= ?
    ORDER BY t.pay_status ASC, vtt.month ASC, t.id ASC
    LIMIT 5000
    `,
    [MONTH_FROM]
  );
  return rows.map((r) => {
    const finalPrice = Math.ceil(Number(r.final_price) || 0);
    const minus = Number(r.minus) || 0;
    const net = Math.ceil(Number(r.net) || 0);
    const julAug = Number(r.jul_aug_lesson_count) || 0;
    const months = Number(r.jul_aug_months) || 0;
    const summerEligible = julAug > 5 && months === 2;
    const earlyBirdAlready = Math.abs(minus - 100) < 0.01;
    const earlyBirdPay = earlyBirdAlready ? net : Math.max(0, finalPrice - 100);
    const bank = r.bank == null ? null : Number(r.bank);
    const payStatus = Number(r.pay_status) || 0;
    const priorPersonal = Number(r.prior_personal_bank_paid) || 0;
    return {
      transaction_id: r.transaction_id,
      student_id: r.student_id,
      student_name: r.student_name,
      whatsapp_name: r.whatsapp_name,
      net,
      final_price: finalPrice,
      minus,
      early_bird_pay: earlyBirdPay,
      early_bird_already: earlyBirdAlready,
      summer_eligible: summerEligible,
      jul_aug_lesson_count: julAug,
      pay_status: payStatus,
      pay_date: r.pay_date,
      bank_date: r.bank_date,
      bank,
      month: r.month,
      class: r.class,
      prior_personal_bank_paid: priorPersonal,
      // Likely paid to personal account — company FPS photos are less likely.
      personal_bank_unlikely:
        priorPersonal > 0 || (bank === 1 && (payStatus === 1 || payStatus === 2)),
    };
  })
    .filter((c) => !linkedIds.has(Number(c.transaction_id)));
}

function scoreCandidate(c, amount, dateStr, ocrText, store) {
  let score = 0;
  const reasons = [];
  let needsEarlyBird = false;

  const invIds = fingerprints.extractInvIds(ocrText || '');
  if (invIds.includes(c.transaction_id)) {
    score += 200;
    reasons.push('inv#');
  }

  const hints = fingerprints.hintStudentsFromOcr(store, ocrText || '');
  const hintWeight = hints.scores.get(c.student_id) || 0;
  if (hintWeight > 0) {
    score += Math.min(100, hintWeight);
    reasons.push(...(hints.reasons.get(c.student_id) || ['payer_hint']));
  }

  const distNet = amount == null ? Infinity : Math.abs(c.net - amount);
  const distEb = amount == null ? Infinity : Math.abs(c.early_bird_pay - amount);
  const fullMatch = amount != null && (distNet < 0.51 || distNet <= 1);
  const earlyMatch = amount != null && (distEb < 0.51 || distEb <= 1);

  if (earlyMatch && (!fullMatch || distEb + 0.01 < distNet)) {
    score += distEb < 0.51 ? 100 : 80;
    reasons.push('early_bird_amount');
    needsEarlyBird = !c.early_bird_already;
    if (c.summer_eligible) {
      score += 20;
      reasons.push('summer');
    } else {
      score -= 10;
      reasons.push('early_bird_non_summer');
    }
  } else if (fullMatch) {
    score += distNet < 0.51 ? 100 : 80;
    reasons.push(distNet < 0.51 ? 'amount' : 'amount~');
    if (c.early_bird_already) reasons.push('early_bird_applied');
  } else if (score < 70) {
    // No amount and weak identity → discard
    return { score: 0, reasons: [], needs_early_bird: false };
  } else {
    reasons.push('identity_only');
  }

  if (dateStr) {
    const d = c.pay_date || c.bank_date;
    if (d === dateStr) {
      score += 40;
      reasons.push('date');
    } else if (d) {
      const diff = Math.abs(new Date(d) - new Date(dateStr)) / 86400000;
      if (diff <= 3) {
        score += 25;
        reasons.push('date±3');
      } else if (diff <= 14) {
        score += 10;
        reasons.push('date±14');
      }
    }
  }
  if (c.pay_status === 0) {
    score += 15;
    reasons.push('unpaid');
  }

  // Company-bank receipt photos: down-rank personal-bank payers.
  if (c.personal_bank_unlikely) {
    const prior = Number(c.prior_personal_bank_paid) || 0;
    const thisPersonal = c.bank === 1 && (c.pay_status === 1 || c.pay_status === 2);
    const penalty = thisPersonal ? 55 : prior >= 3 ? 45 : 35;
    score -= penalty;
    reasons.push(thisPersonal ? 'personal_bank_paid' : 'personal_bank_hist');
  }

  return { score, reasons, needs_early_bird: needsEarlyBird };
}

function matchCandidates(candidates, amounts, dateStr, ocrText, store) {
  const amount = amounts[0] ?? null;
  const scored = [];
  for (const c of candidates) {
    const { score, reasons, needs_early_bird } = scoreCandidate(
      c,
      amount,
      dateStr,
      ocrText,
      store
    );
    // Need amount match OR strong identity (name/acct/inv)
    const hasAmount = reasons.some((r) =>
      ['amount', 'amount~', 'early_bird_amount'].includes(r)
    );
    const hasId = reasons.some(
      (r) => r === 'inv#' || r.startsWith('name:') || r.startsWith('acct:') || r === 'identity_only'
    );
    if (score >= 80 && (hasAmount || hasId)) {
      scored.push({
        ...c,
        score,
        reasons,
        matched_amount: amount,
        needs_early_bird,
      });
    }
  }
  scored.sort((a, b) => b.score - a.score || a.transaction_id - b.transaction_id);
  return scored.slice(0, 8);
}

async function loadStudentMap(conn, transactionIds) {
  if (!transactionIds.length) return new Map();
  const idList = transactionIds.map(Number).filter(Boolean);
  if (!idList.length) return new Map();
  const [rows] = await conn.query(
    `SELECT t.id, t.student_id, us.student_name, us.whatsapp_name
     FROM transactions t
     JOIN user_students us ON us.id = t.student_id
     WHERE t.id IN (${idList.join(',')})`
  );
  const map = new Map();
  for (const r of rows) map.set(r.id, r);
  return map;
}

async function main() {
  loadEnv();
  if (!fs.existsSync(BACKFILL_DIR)) {
    console.error('Folder missing:', BACKFILL_DIR);
    process.exit(1);
  }
  const files = listImages(BACKFILL_DIR);
  console.log(`Scanning ${files.length} files in ${BACKFILL_DIR}`);
  console.log(`month >= ${MONTH_FROM}`);
  console.log(`Photos dir: ${PHOTOS_DIR}`);

  // Ground truth: invoices that currently have a stored receipt photo
  const photoLinkedIds = new Set();
  const photoFilesByTx = new Map(); // tid → path
  if (fs.existsSync(PHOTOS_DIR)) {
    for (const name of fs.readdirSync(PHOTOS_DIR)) {
      const m = name.match(/#(\d+)\./);
      if (!m) continue;
      const tid = Number(m[1]);
      photoLinkedIds.add(tid);
      photoFilesByTx.set(tid, path.join(PHOTOS_DIR, name));
    }
  }
  console.log(`Stored receipt photos: ${photoLinkedIds.size}`);

  // Manifest "done" only kept if that invoice still has a photo (drops wrong old confirms)
  const prevDone = new Map();
  const prevByFile = new Map();
  if (fs.existsSync(MANIFEST)) {
    try {
      const prev = JSON.parse(fs.readFileSync(MANIFEST, 'utf8'));
      for (const it of prev.items || []) {
        prevByFile.set(it.file, it);
        if (!(it.done || it.status === 'done')) continue;
        const ids = [
          it.confirmed_transaction_id,
          ...(it.confirmed_transaction_ids || []),
        ]
          .map(Number)
          .filter(Boolean);
        const stillLinked = ids.filter((id) => photoLinkedIds.has(id));
        if (stillLinked.length === 0) {
          console.log(
            `  Drop stale confirm ${it.file} → #${ids.join(',')} (photo removed/changed)`
          );
          continue;
        }
        prevDone.set(it.file, {
          done: true,
          status: 'done',
          confirmed_transaction_id: stillLinked[0],
          confirmed_transaction_ids: stillLinked,
          ocr_preview: it.ocr_preview || '',
          amount: it.amount,
          date: it.date,
        });
      }
      console.log(`Preserving ${prevDone.size} confirms that still have photos`);
    } catch {
      /* ignore */
    }
  }

  // Linked = photos on disk only (not stale manifest)
  const linkedIds = new Set(photoLinkedIds);
  console.log(`Excluding ${linkedIds.size} already-linked invoice(s)`);

  const conn = await mysql.createConnection({
    host: process.env.DB_HOST || '127.0.0.1',
    port: Number(process.env.DB_PORT || 3306),
    user: process.env.DB_USER || 'alpha',
    password: process.env.DB_PASSWORD || '',
    database: process.env.DB_NAME || 'ark',
  });
  const candidates = await loadCandidates(conn, linkedIds);
  console.log(`Loaded ${candidates.length} invoice candidates (unlinked only)`);

  // Fresh fingerprints from current photos on disk (not old wrong confirms)
  let store = fingerprints.emptyStore();
  fingerprints.seedCandidates(store, candidates);
  const studentMap = await loadStudentMap(conn, [...photoLinkedIds]);
  await conn.end();

  console.log('Rebuilding fingerprints from current receipt photos…');
  let learned = 0;
  for (const [tid, photoPath] of photoFilesByTx) {
    const meta = studentMap.get(tid);
    if (!meta) continue;
    process.stdout.write(`  #${tid} ${meta.student_name} … `);
    const text = ocrFile(photoPath);
    fingerprints.learnFromConfirmation(store, {
      studentId: meta.student_id,
      studentName: meta.student_name || meta.whatsapp_name,
      transactionId: tid,
      file: path.basename(photoPath),
      ocrText: text,
    });
    // Keep OCR on matching backfill done row if present
    for (const [, d] of prevDone) {
      if (Number(d.confirmed_transaction_id) === tid || (d.confirmed_transaction_ids || []).includes(tid)) {
        d.ocr_preview = text.slice(0, 600).replace(/\s+/g, ' ').trim();
      }
    }
    learned += 1;
    console.log('ok');
  }

  fingerprints.finalizeIndexes(store);

  // Wipe + rewrite fingerprints file (+ backend copy for deposit match)
  const fpJson = JSON.stringify(store, null, 2);
  fs.writeFileSync(FINGERPRINTS, fpJson);
  const backendFp = path.join(__dirname, '../backend/data/payer-fingerprints.json');
  try {
    fs.mkdirSync(path.dirname(backendFp), { recursive: true });
    fs.writeFileSync(backendFp, fpJson);
  } catch {
    /* ignore */
  }
  console.log(
    `Fingerprints rebuilt: ${learned} photos → ${Object.keys(store.by_student).length} students, ` +
      `${Object.keys(store.token_to_students).length} tokens, ` +
      `${Object.keys(store.account_mask_to_students).length} account masks, ` +
      `${Object.keys(store.by_transaction).length} txs`
  );

  const items = [];
  let i = 0;
  for (const filePath of files) {
    i += 1;
    const file = path.basename(filePath);
    process.stdout.write(`[${i}/${files.length}] ${file} … `);
    const preserved = prevDone.get(file);
    let text;
    if (preserved && (preserved.ocr_preview || '').length >= 20) {
      text = preserved.ocr_preview;
    } else {
      text = ocrFile(filePath);
    }
    const amounts = parseAmounts(text);
    const { date: dateStr, date_source: dateSource, file_date: fileDate } =
      resolvePayDate(filePath, text);
    const matches = matchCandidates(candidates, amounts, dateStr, text, store);
    let status =
      matches.length === 0
        ? 'no_match'
        : matches.length === 1 && matches[0].score >= 115
          ? 'auto'
          : 'review';

    items.push({
      id: file,
      file,
      path: filePath,
      date: dateStr,
      date_source: dateSource,
      file_date: fileDate,
      amounts,
      amount: amounts[0] ?? null,
      ocr_preview: text.slice(0, 400).replace(/\s+/g, ' ').trim(),
      matches,
      status: preserved ? 'done' : status,
      confirmed_transaction_id: preserved?.confirmed_transaction_id ?? null,
      confirmed_transaction_ids: preserved?.confirmed_transaction_ids ?? null,
      done: Boolean(preserved),
      needs_early_bird: Boolean(matches[0]?.needs_early_bird),
    });
    const tip = (matches[0]?.reasons || [])
      .filter((r) => r.startsWith('name:') || r.startsWith('acct:') || r === 'inv#')
      .join('|');
    const eb = matches[0]?.needs_early_bird ? ' EB' : '';
    const ds = dateSource === 'ocr' ? '' : dateSource === 'filename' ? ' (file)' : '';
    console.log(
      `amt=${amounts[0] ?? '-'} date=${dateStr || '-'}${ds} matches=${matches.length}${eb}${tip ? ' ' + tip : ''} → ${preserved ? 'done' : status}`
    );
  }

  const manifest = {
    generated_at: new Date().toISOString(),
    folder: BACKFILL_DIR,
    month_from: MONTH_FROM,
    early_bird_amount: 100,
    fingerprints: FINGERPRINTS,
    total: items.length,
    items,
  };
  fs.writeFileSync(MANIFEST, JSON.stringify(manifest, null, 2));
  console.log(`\nWrote ${MANIFEST}`);
  const counts = items.reduce((a, x) => {
    a[x.status] = (a[x.status] || 0) + 1;
    return a;
  }, {});
  console.log('Summary:', counts);
  const improved = items.filter(
    (x) =>
      !x.done &&
      x.status !== 'no_match' &&
      (x.matches || []).some((m) =>
        (m.reasons || []).some(
          (r) => r.startsWith('name:') || r.startsWith('acct:') || r === 'inv#'
        )
      )
  );
  console.log(`Identity-assisted matches among pending: ${improved.length}`);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
