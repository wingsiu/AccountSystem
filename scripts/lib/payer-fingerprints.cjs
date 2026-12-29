#!/usr/bin/env node
/**
 * Payer / payee fingerprints learned from confirmed receipt photos.
 * Used to link bank-statement FPS names back to students / invoices.
 *
 * Stored as payer-fingerprints.json (backfill folder + backend/data).
 */
'use strict';

const ARK_RECEIVER_IDS = new Set([
  '104063219',
  '35500092190',
  '01235500092190',
  '012-355-0-009219-0',
  '0123550009219',
]);

const STOP = new Set(
  `
  THE AND FOR FROM WITH THIS THAT ARE WAS WERE YOU YOUR OUR HAS HAVE HAD
  BANK CHINA HONG KONG LIMITED LTD EDUCATION ARK ALPHA SIR EDU TRANSFER
  PAYMENT AMOUNT HKD FPS ID REF REFERENCE NUMBER DATE TIME SUCCESS SUCCESSFUL
  TRANSACTION TO OTHER LOCAL ACCOUNT CURRENT SAVINGS MESSAGE PAYEE DEFAULT
  INSTITUTION INSTITUTIONS PLEASE BE INFORMED THAT YOUR HAS BEEN TRANSFERRED
  BELOW FIND DETAILS TYPE INBOX THANK YOU GONE THROUGH APRIL MARCH MAY JUNE
  JULY AUGUST SEPTEMBER OCTOBER NOVEMBER DECEMBER LESSON MONTH INVOICE INV
  CONFIRMATION SCAN SCAM BOC HANG SENG HSBC RECEIPT PHOTO MATHS MATH
  ACCEPTED COMPLETED VALUE DEBIT CREDIT BALANCE AVAILABLE PLEASE INFORMED
  XXX XXXX FAST PAYMENT SYSTEM TRANSFERRED THROUGH
  ACCOUNT OF BANK FAT RSRANAE BEKA BEZ BREE WERA BURMA SEI ESR SWE SRF
  APR MAY JUN JUL AUG SEP OCT NOV DEC TUITION FEE FEES
  `.trim().split(/\s+/)
);

function nameTokensFromStudent(name) {
  if (!name) return [];
  const parts = String(name)
    .toUpperCase()
    .replace(/[^A-Z\s,]/g, ' ')
    .split(/[\s,]+/)
    .map((t) => t.trim())
    .filter((t) => t.length >= 3 && !STOP.has(t));
  return [...new Set(parts)];
}

function extractAccountMasks(text) {
  const out = new Set();
  const t = text || '';
  for (const m of t.matchAll(/\b(\d{3}-\d{3}\*{2,}-\d{3})\b/gi)) out.add(m[1].toUpperCase());
  for (const m of t.matchAll(/\b(\d{3}-\d{6}-\*{2,}|\d{3}-\*{3}-\d{3}|\d{3}\*{3}\d{3})\b/gi)) {
    out.add(m[1].toUpperCase());
  }
  for (const m of t.matchAll(/\b(012\*{3}\d{3})\b/gi)) out.add(m[1].toUpperCase());
  for (const m of t.matchAll(/\b(\d{3}-\d{3}\*{3}-\d{3})\b/gi)) out.add(m[1].toUpperCase());
  // Hang Seng style 348-458***-882
  for (const m of t.matchAll(/\b(\d{3}-\d{3}\*{3}-\d{3})\b/g)) out.add(m[1]);
  // BOC-ish 012***673 / 520-058XXX-XXX
  for (const m of t.matchAll(/\b(\d{3}-\d{3}X{2,}-\w+)\b/gi)) out.add(m[1].toUpperCase());
  for (const m of t.matchAll(/\b(\d{3}-\d-\*{3}\d{3})\b/g)) out.add(m[1]);
  return [...out].filter((x) => !ARK_RECEIVER_IDS.has(x.replace(/\D/g, '')) && !x.includes('355'));
}

function extractInvIds(text) {
  const ids = [];
  for (const m of (text || '').matchAll(/\bInv\s*#?\s*(\d{4,6})\b/gi)) {
    ids.push(Number(m[1]));
  }
  return [...new Set(ids)];
}

/** English tokens that look like person-name fragments (noisy but useful). */
function extractOcrNameHints(text) {
  const hints = new Set();
  const t = text || '';
  for (const m of t.matchAll(/\b([A-Za-z]{3,})\b/g)) {
    const w = m[1].toUpperCase();
    if (STOP.has(w) || w.length > 14) continue;
    hints.add(w);
  }
  return [...hints];
}

/**
 * Payee / payer strings seen on receipts — what often also appears on bank FPS lines.
 * Prefer remark/message lines and Inv-adjacent names; also keep multi-token phrases.
 */
function extractPayeeHints(text) {
  const names = new Set();
  const tokens = new Set();
  const t = text || '';

  // "Priscilla Inv23065" / "Lynette" near Inv / message
  for (const m of t.matchAll(
    /\b([A-Za-z][A-Za-z' -]{1,40}?)\s*(?:Inv\s*#?\s*\d{4,6}|invoice)\b/gi
  )) {
    const raw = m[1].trim().replace(/\s+/g, ' ');
    if (raw.length >= 3) names.add(raw.toUpperCase());
  }
  for (const m of t.matchAll(
    /\b(?:Inv\s*#?\s*\d{4,6}|invoice)\s+([A-Za-z][A-Za-z' -]{1,40})/gi
  )) {
    const raw = m[1].trim().replace(/\s+/g, ' ');
    if (raw.length >= 3) names.add(raw.toUpperCase());
  }

  // FPS from / payer-ish labels (English banks)
  for (const m of t.matchAll(
    /\b(?:from|payer|payor|sender|by|name)\s*[:：]?\s*([A-Za-z][A-Za-z' ,.-]{2,50})/gi
  )) {
    const raw = m[1].trim().replace(/\s+/g, ' ').split(/\s{2,}/)[0];
    if (raw.length >= 3 && raw.length <= 48) names.add(raw.toUpperCase());
  }

  // Masked Latin surnames: LUI C**** Y*
  for (const m of t.matchAll(/\b([A-Z]{2,})\s+[A-Z]\*+[A-Z]?\s*[A-Z]?\**/g)) {
    names.add(m[1].toUpperCase());
    tokens.add(m[1].toUpperCase());
  }

  for (const n of names) {
    // Drop phrases that are mostly stop words / bank boilerplate
    const parts = n.split(/[\s,]+/).filter(Boolean);
    const useful = parts.filter((p) => p.length >= 3 && !STOP.has(p));
    if (useful.length === 0) {
      names.delete(n);
      continue;
    }
    for (const tok of nameTokensFromStudent(n)) tokens.add(tok);
  }

  // Keep general OCR tokens as weak payee tokens (filtered later by uniqueness)
  for (const h of extractOcrNameHints(t)) tokens.add(h);

  return { payee_names: [...names], payee_tokens: [...tokens] };
}

function emptyStore() {
  return {
    generated_at: null,
    by_student: {},
    by_transaction: {},
    token_to_students: {},
    account_mask_to_students: {},
    inv_hints: {},
  };
}

function ensureStudent(store, studentId, studentName) {
  const key = String(studentId);
  if (!store.by_student[key]) {
    store.by_student[key] = {
      student_id: studentId,
      student_name: studentName || '',
      name_tokens: nameTokensFromStudent(studentName),
      ocr_tokens: [],
      payee_tokens: [],
      payee_names: [],
      account_masks: [],
      transaction_ids: [],
      files: [],
    };
  } else if (studentName && !store.by_student[key].student_name) {
    store.by_student[key].student_name = studentName;
    store.by_student[key].name_tokens = nameTokensFromStudent(studentName);
  }
  return store.by_student[key];
}

function indexToken(store, token, studentId) {
  const t = String(token).toUpperCase();
  if (!t || STOP.has(t) || t.length < 3) return;
  if (!store.token_to_students[t]) store.token_to_students[t] = [];
  if (!store.token_to_students[t].includes(studentId)) {
    store.token_to_students[t].push(studentId);
  }
}

function learnFromConfirmation(store, { studentId, studentName, transactionId, file, ocrText }) {
  if (!studentId) return store;
  const row = ensureStudent(store, studentId, studentName);
  if (transactionId && !row.transaction_ids.includes(transactionId)) {
    row.transaction_ids.push(transactionId);
  }
  if (file && !row.files.includes(file)) row.files.push(file);

  for (const tok of row.name_tokens) indexToken(store, tok, studentId);

  const ocr = ocrText || '';
  const ocrHints = extractOcrNameHints(ocr);
  for (const h of ocrHints) {
    if (row.name_tokens.includes(h)) {
      if (!row.ocr_tokens.includes(h)) row.ocr_tokens.push(h);
      indexToken(store, h, studentId);
    }
  }

  const payee = extractPayeeHints(ocr);
  for (const n of payee.payee_names) {
    if (!row.payee_names.includes(n)) row.payee_names.push(n);
    for (const tok of nameTokensFromStudent(n)) {
      if (!row.payee_tokens.includes(tok)) row.payee_tokens.push(tok);
      indexToken(store, tok, studentId);
    }
  }
  for (const tok of payee.payee_tokens) {
    // Always record on student; index only name-overlap or short unique-ish tokens later via finalize
    if (!row.payee_tokens.includes(tok)) row.payee_tokens.push(tok);
    if (row.name_tokens.includes(tok) || row.ocr_tokens.includes(tok)) {
      indexToken(store, tok, studentId);
    }
  }

  for (const mask of extractAccountMasks(ocr)) {
    if (!row.account_masks.includes(mask)) row.account_masks.push(mask);
    if (!store.account_mask_to_students[mask]) store.account_mask_to_students[mask] = [];
    if (!store.account_mask_to_students[mask].includes(studentId)) {
      store.account_mask_to_students[mask].push(studentId);
    }
  }

  for (const inv of extractInvIds(ocr)) {
    store.inv_hints[String(inv)] = studentId;
  }

  if (transactionId) {
    store.by_transaction[String(transactionId)] = {
      transaction_id: transactionId,
      student_id: studentId,
      student_name: row.student_name,
      payee_names: [...row.payee_names],
      payee_tokens: [...new Set([...row.name_tokens, ...row.payee_tokens, ...row.ocr_tokens])],
      account_masks: [...row.account_masks],
      file: file || null,
      ocr_preview: ocr.slice(0, 500).replace(/\s+/g, ' ').trim(),
    };
  }

  store.generated_at = new Date().toISOString();
  return store;
}

/**
 * After learning all photos: index rare payee tokens (≤3 students) so bank FPS text can resolve.
 */
function finalizeIndexes(store) {
  const counts = new Map();
  for (const row of Object.values(store.by_student)) {
    for (const tok of row.payee_tokens || []) {
      const t = String(tok).toUpperCase();
      if (!t || STOP.has(t) || t.length < 3) continue;
      counts.set(t, (counts.get(t) || 0) + 1);
    }
  }
  for (const [sid, row] of Object.entries(store.by_student)) {
    const studentId = Number(sid) || row.student_id;
    for (const tok of row.payee_tokens || []) {
      const t = String(tok).toUpperCase();
      const n = counts.get(t) || 99;
      if (n <= 3) indexToken(store, t, studentId);
    }
    // Refresh by_transaction snapshots with finalized tokens
    for (const tid of row.transaction_ids || []) {
      const prev = store.by_transaction[String(tid)] || {};
      store.by_transaction[String(tid)] = {
        ...prev,
        transaction_id: tid,
        student_id: studentId,
        student_name: row.student_name,
        payee_names: [...(row.payee_names || [])],
        payee_tokens: [...new Set([...(row.name_tokens || []), ...(row.payee_tokens || []), ...(row.ocr_tokens || [])])],
        account_masks: [...(row.account_masks || [])],
      };
    }
  }
  store.generated_at = new Date().toISOString();
  return store;
}

/** Seed tokens for every candidate student (even without prior photo). */
function seedCandidates(store, candidates) {
  for (const c of candidates) {
    const row = ensureStudent(store, c.student_id, c.student_name);
    for (const tok of row.name_tokens) indexToken(store, tok, c.student_id);
    if (c.whatsapp_name) {
      for (const tok of nameTokensFromStudent(c.whatsapp_name)) {
        if (!row.name_tokens.includes(tok)) row.name_tokens.push(tok);
        indexToken(store, tok, c.student_id);
      }
    }
  }
  return store;
}

function hintStudentsFromOcr(store, ocrText) {
  const scores = new Map(); // studentId → weight
  const reasons = new Map();
  const bump = (sid, w, reason) => {
    if (!sid) return;
    scores.set(sid, (scores.get(sid) || 0) + w);
    const list = reasons.get(sid) || [];
    if (!list.includes(reason)) list.push(reason);
    reasons.set(sid, list);
  };

  for (const inv of extractInvIds(ocrText)) {
    if (store.inv_hints[String(inv)]) {
      bump(store.inv_hints[String(inv)], 40, `inv_hint:${inv}`);
    }
  }

  for (const mask of extractAccountMasks(ocrText)) {
    for (const sid of store.account_mask_to_students[mask] || []) {
      bump(sid, 80, `acct:${mask}`);
    }
  }

  const ocrHints = extractOcrNameHints(ocrText);
  for (const h of ocrHints) {
    const sids = store.token_to_students[h] || [];
    const w = sids.length === 1 ? 70 : sids.length <= 3 ? 35 : 0;
    if (!w) continue;
    for (const sid of sids) bump(sid, w, `name:${h}`);
  }

  return { scores, reasons };
}

/**
 * Score how well bank-statement FPS / description text matches a student fingerprint.
 * Used when linking deposits → invoices.
 */
function scoreBankHint(store, hintText, studentId) {
  if (!hintText || !studentId) return 0;
  const row = store.by_student[String(studentId)];
  if (!row) return 0;
  const a = String(hintText).toUpperCase();
  let score = 0;

  for (const n of row.payee_names || []) {
    if (n.length >= 4 && (a.includes(n) || n.includes(a.trim()))) score += 12;
  }

  const tokens = new Set([
    ...(row.name_tokens || []),
    ...(row.payee_tokens || []),
    ...(row.ocr_tokens || []),
  ]);
  const hintTokens = new Set(
    a
      .split(/[^A-Z0-9]+/)
      .filter((t) => t.length >= 3 && !STOP.has(t))
  );
  let overlap = 0;
  for (const t of hintTokens) {
    if (tokens.has(t)) {
      overlap += 1;
      // Unique token → stronger
      const sids = store.token_to_students[t] || [];
      score += sids.length === 1 ? 8 : sids.length <= 3 ? 4 : 2;
    }
  }
  if (overlap === 0 && row.student_name) {
    const sn = row.student_name.toUpperCase();
    if (a.includes(sn) || sn.split(/[\s,]+/).some((p) => p.length >= 4 && a.includes(p))) {
      score += 3;
    }
  }
  return score;
}

/** Match bank hint text → ranked student ids (for diagnostics). */
function hintStudentsFromBankText(store, hintText) {
  const scores = new Map();
  for (const sid of Object.keys(store.by_student)) {
    const s = scoreBankHint(store, hintText, Number(sid));
    if (s > 0) scores.set(Number(sid), s);
  }
  return [...scores.entries()].sort((a, b) => b[1] - a[1]);
}

module.exports = {
  ARK_RECEIVER_IDS,
  emptyStore,
  learnFromConfirmation,
  finalizeIndexes,
  seedCandidates,
  hintStudentsFromOcr,
  hintStudentsFromBankText,
  scoreBankHint,
  extractInvIds,
  extractAccountMasks,
  extractPayeeHints,
  nameTokensFromStudent,
};
