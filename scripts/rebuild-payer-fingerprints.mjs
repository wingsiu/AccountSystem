#!/usr/bin/env node
/**
 * Rebuild payer/payee fingerprints from ALL stored receipt photos.
 *
 * OCR each photo → learn payee names / account masks → write:
 *   - backend/data/payer-fingerprints.json  (used by deposit match API)
 *   - ~/Desktop/receipt-backfill-2026-04/payer-fingerprints.json (backfill UI)
 *
 * Usage:
 *   node scripts/rebuild-payer-fingerprints.mjs
 *   RECEIPT_PHOTOS_DIR=/path node scripts/rebuild-payer-fingerprints.mjs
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

const PHOTOS_DIR =
  process.env.RECEIPT_PHOTOS_DIR ||
  path.join(__dirname, '../backend/data/receipt-photos');
const OUT_BACKEND = path.join(__dirname, '../backend/data/payer-fingerprints.json');
const BACKFILL_DIR =
  process.env.RECEIPT_BACKFILL_DIR ||
  path.join(process.env.HOME || '', 'Desktop/receipt-backfill-2026-04');
const OUT_BACKFILL = path.join(BACKFILL_DIR, 'payer-fingerprints.json');

function loadEnv() {
  for (const p of [path.join(__dirname, '../backend/.env'), path.join(__dirname, '../.env')]) {
    if (!fs.existsSync(p)) continue;
    for (const line of fs.readFileSync(p, 'utf8').split('\n')) {
      const m = line.match(/^([A-Z0-9_]+)=(.*)$/);
      if (m && !process.env[m[1]]) {
        process.env[m[1]] = m[2].replace(/^["']|["']$/g, '');
      }
    }
  }
}

function ocrFile(filePath) {
  try {
    return (
      execFileSync('tesseract', [filePath, 'stdout', '-l', 'eng', '--psm', '6'], {
        encoding: 'utf8',
        maxBuffer: 10 * 1024 * 1024,
      }) || ''
    );
  } catch (e) {
    return e.stdout || '';
  }
}

async function loadStudentMap(conn, transactionIds) {
  if (!transactionIds.length) return new Map();
  const idList = transactionIds.map(Number).filter(Boolean);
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
  if (!fs.existsSync(PHOTOS_DIR)) {
    console.error('Photos folder missing:', PHOTOS_DIR);
    process.exit(1);
  }

  const photoFilesByTx = new Map();
  for (const name of fs.readdirSync(PHOTOS_DIR)) {
    const m = name.match(/#(\d+)\./);
    if (!m) continue;
    photoFilesByTx.set(Number(m[1]), path.join(PHOTOS_DIR, name));
  }
  console.log(`Receipt photos: ${photoFilesByTx.size} in ${PHOTOS_DIR}`);

  const conn = await mysql.createConnection({
    host: process.env.DB_HOST || '127.0.0.1',
    port: Number(process.env.DB_PORT || 3306),
    user: process.env.DB_USER || 'alpha',
    password: process.env.DB_PASSWORD || '',
    database: process.env.DB_NAME || 'ark',
  });
  const studentMap = await loadStudentMap(conn, [...photoFilesByTx.keys()]);
  await conn.end();
  console.log(`DB matched students for ${studentMap.size} invoices`);

  let store = fingerprints.emptyStore();
  let learned = 0;
  let skipped = 0;

  for (const [tid, photoPath] of [...photoFilesByTx.entries()].sort((a, b) => a[0] - b[0])) {
    const meta = studentMap.get(tid);
    if (!meta) {
      console.log(`  skip #${tid} (no student in DB)`);
      skipped += 1;
      continue;
    }
    const label = meta.student_name || meta.whatsapp_name || '';
    process.stdout.write(`  #${tid} ${label} … `);
    const text = ocrFile(photoPath);
    fingerprints.learnFromConfirmation(store, {
      studentId: meta.student_id,
      studentName: label,
      transactionId: tid,
      file: path.basename(photoPath),
      ocrText: text,
    });
    // Prefer whatsapp nicknames as extra payee tokens when present
    if (meta.whatsapp_name) {
      const row = store.by_student[String(meta.student_id)];
      for (const tok of fingerprints.nameTokensFromStudent(meta.whatsapp_name)) {
        if (!row.payee_tokens.includes(tok)) row.payee_tokens.push(tok);
      }
    }
    learned += 1;
    const peeks = store.by_transaction[String(tid)];
    const tip = [
      ...(peeks?.payee_names || []).slice(0, 2),
      ...(peeks?.account_masks || []).slice(0, 1),
    ].join('|');
    console.log(tip ? `ok (${tip})` : 'ok');
  }

  fingerprints.finalizeIndexes(store);

  const json = JSON.stringify(store, null, 2);
  fs.mkdirSync(path.dirname(OUT_BACKEND), { recursive: true });
  fs.writeFileSync(OUT_BACKEND, json);
  console.log(`Wrote ${OUT_BACKEND}`);

  if (fs.existsSync(BACKFILL_DIR) || process.env.RECEIPT_BACKFILL_DIR) {
    try {
      fs.mkdirSync(BACKFILL_DIR, { recursive: true });
      fs.writeFileSync(OUT_BACKFILL, json);
      console.log(`Wrote ${OUT_BACKFILL}`);
    } catch (e) {
      console.warn('Could not write backfill fingerprints:', e.message);
    }
  }

  console.log(
    `\nDone: ${learned} photos learned, ${skipped} skipped → ` +
      `${Object.keys(store.by_student).length} students, ` +
      `${Object.keys(store.by_transaction).length} txs, ` +
      `${Object.keys(store.token_to_students).length} tokens, ` +
      `${Object.keys(store.account_mask_to_students).length} account masks, ` +
      `${Object.values(store.by_student).reduce((n, s) => n + (s.payee_names || []).length, 0)} payee names`
  );
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
