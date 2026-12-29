#!/usr/bin/env node
/**
 * Ark invoice PDF — A5 landscape, same layout as legacy ark (pdfkit).
 * Usage: node ark-invoice-pdf.js <transaction_id>
 * stdout: PDF bytes
 */
'use strict';

const fs = require('fs');
const path = require('path');
const mysql = require('mysql2/promise');

let PDFDocument;
try {
  PDFDocument = require(path.join(__dirname, 'node_modules', 'pdfkit'));
} catch (e) {
  try {
    PDFDocument = require('pdfkit');
  } catch (e2) {
    process.stderr.write('Missing pdfkit. Run: cd scripts && npm install\n');
    process.exit(2);
  }
}

const transactionId = process.argv[2];
const issuedBy = process.env.INVOICE_ISSUED_BY || 'Ark Education';

if (!transactionId || !/^\d+$/.test(transactionId)) {
  process.stderr.write('Usage: node ark-invoice-pdf.js <transaction_id>\n');
  process.exit(1);
}

const addzero = (n) => {
  let v = Math.round(Number(n) * 100) / 100;
  let s = '$' + v;
  if (s.indexOf('.') < 0) s += '.0';
  return s;
};

/** Company-bank linked Ryymmxx when present; else invoice/transaction id. */
const receiptNumberLabel = (d) => {
  const ref = (d.receipt_ref || '').toString().trim();
  if (ref) return ref;
  return String(d.transaction_id);
};

const COL = { subj: 20, cls: 100, date: 180, time: 280, price: 360, disc: 440, net: 500 };
const W = { subj: 80, cls: 80, date: 100, time: 80, price: 80, disc: 60, net: 80 };

const { registerInvoiceFonts, pickFont } = require('./pdf-fonts.js');

function drawLine(doc, y, thick = 1) {
  doc.lineWidth(thick).moveTo(20, y).lineTo(575, y).stroke();
}

function buildPdf(rows) {
  return new Promise((resolve, reject) => {
    const doc = new PDFDocument({
      size: 'A5',
      layout: 'landscape',
      margins: { top: 20, bottom: 20, left: 20, right: 20 },
    });
    const chunks = [];
    doc.on('data', (c) => chunks.push(c));
    doc.on('end', () => resolve(Buffer.concat(chunks)));
    doc.on('error', reject);

    const fonts = registerInvoiceFonts(doc, __dirname);
    const d = rows[0];
    const isInvoice = d.pay_status == 0;
    let y = 30;

    if (isInvoice) {
      doc.rect(20, 10, 90, 40).stroke();
      doc.rect(22, 12, 86, 36).stroke();
      doc.fontSize(12).font('Helvetica-Bold').text('Invoice', 44, 22, { width: 50, align: 'center' });
      doc.fontSize(9).font(fonts.cjk).text('學費發票', 44, 34, { width: 50, align: 'center' });
    } else {
      // Wider stamp; tight EN/中 line gap (match old ark Official Receipt / 正式收據).
      doc.rect(465, 10, 110, 40).stroke();
      doc.rect(467, 12, 106, 36).stroke();
      doc.fontSize(9).font('Helvetica-Bold').text('Official Receipt', 467, 16, {
        width: 106,
        align: 'center',
        lineBreak: false,
      });
      doc.fontSize(9).font(fonts.cjk).text('正式收據', 467, 26, {
        width: 106,
        align: 'center',
        lineBreak: false,
      });
    }

    doc.fontSize(14).font('Helvetica-Bold');
    doc.text('Ark Education Limited', 0, 28, { width: 595, align: 'center' });
    doc.fontSize(9).font('Helvetica');
    doc.text('G/F, No. 5 Junction Road, Kowloon City (Tel: 9223-4233)', 0, 44, { width: 595, align: 'center' });
    doc.font(fonts.cjk).text('九龍城聯合道5號地下(電話：9223-4233)', 0, 54, { width: 595, align: 'center' });

    y = 72;
    const dateStr = d.pay_date || d.invoice_date || '';
    doc.fontSize(9).font('Helvetica');
    doc.text(`Date : ${dateStr}`, 20, y, { width: 230, continued: false });
    doc.text(isInvoice ? `Due Date : ${d.due_date || ''}` : '', 250, y, { width: 210 });
    doc.text(
      isInvoice ? `Invoice Number : ${d.transaction_id}` : `Receipt Number : ${receiptNumberLabel(d)}`,
      460,
      y,
      { width: 120 }
    );
    y += 12;
    doc.font('Helvetica');
    doc.text(isInvoice ? `To : ${d.student_name}` : `Received From : ${d.student_name}`, 20, y, { width: 230 });
    doc.text(`Student Number : ${d.student_id}`, 250, y, { width: 210 });
    doc.text(isInvoice ? `Issued By : ${issuedBy}` : `Received By : ${issuedBy}`, 460, y, { width: 120 });
    y += 12;

    if (!isInvoice) {
      const method = d.pay_type == 0 ? 'Payment Method : Cheque' : 'Payment Method : Cash';
      const cheque = d.pay_type == 0 ? `Cheque Number : ${d.cheque || ''}` : '';
      doc.text(method, 20, y, { width: 230 });
      doc.text(cheque, 250, y, { width: 210 });
      y += 12;
    }

    y += 4;
    drawLine(doc, y);
    y += 10;

    doc.font('Helvetica-Bold');
    doc.text('Subject', COL.subj, y, { width: W.subj });
    doc.text('Class', COL.cls, y, { width: W.cls });
    doc.text('Date', COL.date, y, { width: W.date, align: 'center' });
    doc.text('Time', COL.time, y, { width: W.time, align: 'center' });
    doc.text('Price', COL.price, y, { width: W.price, align: 'right' });
    doc.text('Discount', COL.disc, y, { width: W.disc, align: 'right' });
    doc.text('Net', COL.net, y, { width: W.net, align: 'right' });
    y += 12;
    drawLine(doc, y);
    y += 8;

    doc.font('Helvetica');
    const groups = [];
    let code = null;
    let bucket = [];
    for (const row of rows) {
      if (row.class_code !== code) {
        if (code) groups.push({ code, rows: bucket });
        code = row.class_code;
        bucket = [];
      }
      bucket.push(row);
    }
    if (code) groups.push({ code, rows: bucket });

    for (const g of groups) {
      if (y > 360) {
        doc.addPage({ size: 'A5', layout: 'landscape', margins: { top: 20, bottom: 20, left: 20, right: 20 } });
        y = 30;
      }
      const first = g.rows[0];
      doc.font(pickFont(fonts, first.subject)).text(first.subject || '', COL.subj, y, { width: W.subj });
      doc.font('Helvetica').text(g.code || '', COL.cls, y, { width: W.cls });
      y += 11;

      for (const lesson of g.rows) {
        if (y > 360) {
          doc.addPage({ size: 'A5', layout: 'landscape', margins: { top: 20, bottom: 20, left: 20, right: 20 } });
          y = 30;
        }
        doc.text(lesson.date || '', COL.date, y, { width: W.date, align: 'center' });
        doc.text(`${lesson.start_time || ''} - ${lesson.end_time || ''}`, COL.time, y, {
          width: W.time,
          align: 'center',
        });
        y += 11;
      }

      const sumO = g.rows.reduce((a, r) => a + Number(r.original_price || 0), 0);
      const sumP = g.rows.reduce((a, r) => a + Number(r.price || 0), 0);
      doc.text(addzero(sumO), COL.price, y, { width: W.price, align: 'right' });
      doc.font(pickFont(fonts, first.des)).text(first.des || '', COL.disc, y, { width: W.disc, align: 'right' });
      doc.text(addzero(sumP), COL.net, y, { width: W.net, align: 'right' });
      y += 11;
      drawLine(doc, y, 0.5);
      y += 6;
    }

    if (Number(d.minus) !== 0) {
      doc.text('Original', COL.disc, y, { width: W.disc, align: 'right' });
      doc.text(addzero(d.final_price), COL.net, y, { width: W.net, align: 'right' });
      y += 11;
      let lbl = 'Minus';
      let mv = Number(d.minus);
      if (mv < 0) {
        lbl = 'Plus';
        mv = -mv;
      }
      doc.font(pickFont(fonts, d.remarks)).text(d.remarks || '', 20, y, { width: 400 });
      doc.text(lbl, COL.disc, y, { width: W.disc, align: 'right' });
      doc.text(addzero(mv), COL.net, y, { width: W.net, align: 'right' });
      y += 11;
    }

    drawLine(doc, y, 2);
    y += 10;
    doc.text('Total :', COL.disc, y, { width: W.disc, align: 'right' });
    doc.text(addzero(d.net), COL.net, y, { width: W.net, align: 'right' });
    y += 10;
    drawLine(doc, y);
    doc.text('Thank You for Choosing us!', 20, y + 6, { width: 555, align: 'right' });

    doc.end();
  });
}

async function main() {
  const conn = await mysql.createConnection({
    host: process.env.DB_HOST || '127.0.0.1',
    port: Number(process.env.DB_PORT || 3306),
    user: process.env.DB_USER || 'alpha',
    password: process.env.DB_PASSWORD || '',
    database: process.env.DB_NAME || 'ark',
  });

  const sql = `
    SELECT vt.*, DATE_FORMAT(t.created_at, '%Y-%m-%d') AS invoice_date,
      (
        SELECT a.ref_no FROM income_transactions it
        JOIN tbl_accDetails a ON a.id = it.acc_detail_id
        WHERE it.transaction_id = vt.transaction_id
          AND a.ref_no IS NOT NULL AND TRIM(a.ref_no) <> ''
        ORDER BY a.ref_no ASC
        LIMIT 1
      ) AS receipt_ref
    FROM view_transactions vt
    JOIN transactions t ON t.id = vt.transaction_id
    WHERE vt.transaction_id = ?
    ORDER BY vt.class_code, vt.lesson_date
  `;
  const [rows] = await conn.query(sql, [transactionId]);
  await conn.end();

  if (!rows.length) {
    process.stderr.write(`No rows for transaction ${transactionId}\n`);
    process.exit(3);
  }

  if (rows[0].pay_status == 0 && !rows[0].pay_date && rows[0].invoice_date) {
    rows.forEach((r) => {
      if (!r.pay_date) r.pay_date = r.invoice_date;
    });
  }

  const useEnhanced = process.env.INVOICE_PDF_ENHANCED === 'true';

  if (useEnhanced) {
    try {
      const { buildEnhancedPdf } = require('./invoice-pdf-enhanced.js');
      const pdf = await buildEnhancedPdf(rows, issuedBy);
      process.stdout.write(pdf);
      return;
    } catch (e) {
      process.stderr.write(`enhanced pdf: ${e.message}\n`);
    }
  }

  const fluentMod = './ark-invoice-pdf-fluent.js';
  try {
    const { resolveFluentReports, buildFluentReportsPdf } = require(fluentMod);
    const fluentPath = resolveFluentReports(__dirname);
    if (fluentPath) {
      const pdf = await buildFluentReportsPdf(rows, issuedBy, fluentPath);
      process.stdout.write(pdf);
      return;
    }
  } catch (e) {
    process.stderr.write(`fluentreports: ${e.message}\n`);
  }

  const pdf = await buildPdf(rows);
  process.stdout.write(pdf);
}

main().catch((err) => {
  process.stderr.write(String(err.stack || err) + '\n');
  process.exit(4);
});
