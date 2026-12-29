#!/usr/bin/env node
/**
 * Backfill payer fingerprints from already-linked bank Excel rows (tbl_accDetails).
 * Teaches acc_name / FPS text → student for every income link.
 *
 * Usage: node scripts/backfill-payee-fingerprints-from-links.mjs
 */
import fs from 'fs';
import path from 'path';
import { createRequire } from 'module';
import { fileURLToPath } from 'url';

const require = createRequire(import.meta.url);
const mysql = require('mysql2/promise');

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const API = process.env.API_BASE || 'http://127.0.0.1:8080/api/v1';

function loadEnv() {
  for (const p of [path.join(__dirname, '../backend/.env'), path.join(__dirname, '../.env')]) {
    if (!fs.existsSync(p)) continue;
    for (const line of fs.readFileSync(p, 'utf8').split('\n')) {
      const m = line.match(/^([A-Z0-9_]+)=(.*)$/);
      if (m && !process.env[m[1]]) process.env[m[1]] = m[2].replace(/^["']|["']$/g, '');
    }
  }
}

function extractPayee(accName, bankRef) {
  const fromAcc = String(accName || '').trim();
  if (fromAcc && !/^SERVICE INCOME$/i.test(fromAcc) && !/^MPF\s/i.test(fromAcc)) return fromAcc;
  const ref = String(bankRef || '');
  const fps = ref.match(/FPS\/([^\/]+)\//i);
  if (fps) return fps[1].trim();
  return fromAcc || '';
}

async function main() {
  loadEnv();
  const conn = await mysql.createConnection({
    host: process.env.DB_HOST || '127.0.0.1',
    port: Number(process.env.DB_PORT || 3306),
    user: process.env.DB_USER || 'alpha',
    password: process.env.DB_PASSWORD || '',
    database: process.env.DB_NAME || 'ark',
    dateStrings: true,
  });
  const [rows] = await conn.query(`
    SELECT it.transaction_id, a.acc_name, a.bank_ref, a.ref_no, a.date
    FROM income_transactions it
    JOIN tbl_accDetails a ON a.id = it.acc_detail_id
    WHERE a.acc_code = 4100
      AND a.date >= '2026-04-01'
    ORDER BY a.date, it.transaction_id
  `);
  await conn.end();
  console.log(`Linked income rows since 2026-04-01: ${rows.length}`);

  let ok = 0;
  let skip = 0;
  let fail = 0;
  for (const r of rows) {
    const payee = extractPayee(r.acc_name, r.bank_ref);
    if (!payee) {
      skip += 1;
      continue;
    }
    try {
      const res = await fetch(`${API}/payer-fingerprints/learn`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'X-User-Id': '1' },
        body: JSON.stringify({
          transaction_id: r.transaction_id,
          payee_name: payee,
          bank_ref: r.bank_ref || undefined,
        }),
      });
      if (!res.ok) {
        const t = await res.text();
        console.log(`  fail #${r.transaction_id} ${payee}: ${res.status} ${t}`);
        fail += 1;
      } else {
        ok += 1;
        console.log(`  ok #${r.transaction_id} ${r.date} → ${payee}`);
      }
    } catch (e) {
      console.log(`  err #${r.transaction_id}`, e.message);
      fail += 1;
    }
  }
  console.log(`\nDone: taught=${ok} skip=${skip} fail=${fail}`);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
