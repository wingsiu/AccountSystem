'use strict';

const fs = require('fs');
const path = require('path');

/** Match legacy ark pdfkit: margin 20, table lines to 575, band width 560. */
const M = 20;
const PAGE_W = 595.28;
const PAGE_H = 419.53;
const TABLE_W = 560;
const TABLE_RIGHT = 575;

/** Exact column grid from ark-invoice-pdf.js / fluentreports. */
const COL = { subj: 20, cls: 100, date: 180, time: 280, price: 360, disc: 440, net: 500 };
// Net column ends at TABLE_RIGHT (575); 500 + 75 = 575 (legacy W.net=80 overflows by 5pt).
const W = { subj: 80, cls: 80, date: 100, time: 80, price: 80, disc: 60, net: TABLE_RIGHT - COL.net };
const META_L = 20;
const META_M = 250;
const META_R = 460;
const META_W_L = 230;
const META_W_M = 210;
const META_W_R = 120;

const C = {
  ink: '#1a1a1a',
  muted: '#444444',
  line: '#cbd5e1',
  headerBg: '#d1fae5',
  headerBgAlt: '#ecfdf5',
  accent: '#0f766e',
  accentDark: '#0d5f58',
  metaBg: '#f8fafc',
  rowAlt: '#f1f5f9',
  totalBg: '#ccfbf1',
};

const SZ = {
  stampEn: 12,
  stampChi: 9,
  company: 14,
  address: 9,
  meta: 9,
  tableHead: 9,
  tableBody: 9,
  total: 10,
  footer: 9,
};

function addzero(n) {
  let v = Math.round(Number(n) * 100) / 100;
  let s = '$' + v;
  if (s.indexOf('.') < 0) s += '.0';
  return s;
}

function hasCJK(str) {
  return /[\u3040-\u30ff\u3400-\u9fff\uf900-\ufaff]/.test(String(str || ''));
}

function registerFonts(doc) {
  const { registerInvoiceFonts } = require('./pdf-fonts.js');
  const fonts = registerInvoiceFonts(doc, __dirname);
  return {
    latin: fonts.latin,
    latinBold: fonts.latinBold,
    uni: fonts.cjk,
  };
}

function pickFont(fonts, text, bold = false) {
  if (hasCJK(text)) return fonts.uni;
  return bold ? fonts.latinBold : fonts.latin;
}

function hline(doc, y, w = 1, color = C.line) {
  doc.save().strokeColor(color).lineWidth(w).moveTo(M, y).lineTo(TABLE_RIGHT, y).stroke().restore();
}

function txt(doc, str, x, y, opts = {}) {
  const {
    width = 100,
    align = 'left',
    font,
    size = SZ.tableBody,
    color = C.ink,
    lineBreak = false,
    ellipsis = false,
  } = opts;
  const f = font || 'Helvetica';
  doc.save().fillColor(color).font(f).fontSize(size);
  doc.text(String(str ?? ''), x, y, { width, align, lineBreak, ellipsis });
  doc.restore();
}

function money(doc, value, colX, colW, y, fonts, opts = {}) {
  const size = opts.size || SZ.tableBody;
  const font = opts.font || fonts.latin;
  const align = opts.align || 'right';
  txt(doc, addzero(value), colX, y, {
    width: colW,
    align,
    font,
    size,
    lineBreak: false,
  });
}

function buildEnhancedPdf(rows, issuedBy) {
  return new Promise((resolve, reject) => {
    let PDFDocument;
    try {
      PDFDocument = require(path.join(__dirname, 'node_modules', 'pdfkit'));
    } catch (_) {
      PDFDocument = require('pdfkit');
    }
    const doc = new PDFDocument({
      size: 'A5',
      layout: 'landscape',
      margin: 0,
    });
    const fonts = registerFonts(doc);
    const chunks = [];
    doc.on('data', (c) => chunks.push(c));
    doc.on('end', () => resolve(Buffer.concat(chunks)));
    doc.on('error', reject);

    const d = rows[0];
    const isInvoice = Number(d.pay_status) === 0;

    const drawStamp = () => {
      const stampW = isInvoice ? 90 : 110;
      const boxX = isInvoice ? M : TABLE_RIGHT - stampW;
      const boxY = 10;
      doc.save().fillColor(C.headerBgAlt).strokeColor(C.accent).lineWidth(1);
      doc.rect(boxX, boxY, stampW, 40).fillAndStroke();
      doc.rect(boxX + 2, boxY + 2, stampW - 4, 36).stroke();
      doc.restore();
      txt(doc, isInvoice ? 'Invoice' : 'Official Receipt', boxX + 2, boxY + 10, {
        width: stampW - 4,
        align: 'center',
        font: fonts.latinBold,
        size: isInvoice ? SZ.stampEn : 9,
        color: C.accent,
      });
      txt(doc, isInvoice ? '學費發票' : '正式收據', boxX + 2, boxY + 21, {
        width: stampW - 4,
        align: 'center',
        font: fonts.uni,
        size: SZ.stampChi,
      });
    };

    const drawCompany = () => {
      txt(doc, 'Ark Education Limited', 0, 28, {
        width: PAGE_W,
        align: 'center',
        font: fonts.latinBold,
        size: SZ.company,
        color: C.accentDark,
      });
      txt(doc, 'G/F, No. 5 Junction Road, Kowloon City (Tel: 9223-4233)', 0, 44, {
        width: PAGE_W,
        align: 'center',
        font: fonts.latin,
        size: SZ.address,
        color: C.muted,
      });
      txt(doc, '九龍城聯合道5號地下(電話：9223-4233)', 0, 54, {
        width: PAGE_W,
        align: 'center',
        font: fonts.uni,
        size: SZ.address,
        color: C.muted,
      });
    };

    const drawMeta = (startY) => {
      const metaH = isInvoice ? 38 : 50;
      doc.save().fillColor(C.metaBg).rect(M, startY, TABLE_W, metaH).fill().restore();
      let y = startY + 6;
      const dateStr = d.pay_date || d.invoice_date || '';
      txt(doc, `Date : ${dateStr}`, META_L, y, { width: META_W_L, font: fonts.latin, size: SZ.meta });
      txt(doc, isInvoice ? `Due Date : ${d.due_date || ''}` : '', META_M, y, {
        width: META_W_M,
        font: fonts.latin,
        size: SZ.meta,
      });
      txt(
        doc,
        isInvoice
          ? `Invoice Number : ${d.transaction_id}`
          : `Receipt Number : ${((d.receipt_ref || '').toString().trim() || d.transaction_id)}`,
        META_R,
        y,
        { width: META_W_R, font: fonts.latin, size: SZ.meta, ellipsis: true }
      );
      y += 12;
      const nameLine = isInvoice ? `To : ${d.student_name}` : `Received From : ${d.student_name}`;
      txt(doc, nameLine, META_L, y, {
        width: META_W_L,
        font: pickFont(fonts, d.student_name),
        size: SZ.meta,
        lineBreak: true,
      });
      txt(doc, `Student Number : ${d.student_id}`, META_M, y, {
        width: META_W_M,
        font: fonts.latin,
        size: SZ.meta,
      });
      txt(doc, isInvoice ? `Issued By : ${issuedBy}` : `Received By : ${issuedBy}`, META_R, y, {
        width: META_W_R,
        font: fonts.latin,
        size: SZ.meta,
        ellipsis: true,
      });
      y += 12;
      if (!isInvoice) {
        const method = Number(d.pay_type) === 0 ? 'Payment Method : Cheque' : 'Payment Method : Cash';
        const cheque = Number(d.pay_type) === 0 ? `Cheque Number : ${d.cheque || ''}` : '';
        txt(doc, method, META_L, y, { width: META_W_L, font: fonts.latin, size: SZ.meta });
        txt(doc, cheque, META_M, y, { width: META_W_M, font: fonts.latin, size: SZ.meta });
        y += 12;
      }
      return startY + metaH + 4;
    };

    const drawTableHead = (y) => {
      const headH = 14;
      doc.save().fillColor(C.headerBg).rect(M, y, TABLE_W, headH).fill().restore();
      const ty = y + 3;
      const hf = fonts.latinBold;
      const hs = SZ.tableHead;
      txt(doc, 'Subject', COL.subj, ty, { width: W.subj, font: hf, size: hs });
      txt(doc, 'Class', COL.cls, ty, { width: W.cls, font: hf, size: hs });
      txt(doc, 'Date', COL.date, ty, { width: W.date, align: 'center', font: hf, size: hs });
      txt(doc, 'Time', COL.time, ty, { width: W.time, align: 'center', font: hf, size: hs });
      txt(doc, 'Price', COL.price, ty, { width: W.price, align: 'right', font: hf, size: hs });
      txt(doc, 'Discount', COL.disc, ty, { width: W.disc, align: 'right', font: hf, size: hs });
      txt(doc, 'Net', COL.net, ty, { width: W.net, align: 'center', font: hf, size: hs });
      hline(doc, y + headH, 1, C.accent);
      return y + headH + 6;
    };

    drawStamp();
    drawCompany();
    let y = drawMeta(68);
    hline(doc, y, 0.5);
    y += 8;
    y = drawTableHead(y);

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

    const pageBottom = PAGE_H - 36;
    const rowH = 12;

    const newPage = () => {
      doc.addPage({ size: 'A5', layout: 'landscape', margin: 0 });
      y = drawTableHead(30);
    };

    let groupIdx = 0;
    for (const g of groups) {
      if (y > pageBottom) newPage();

      if (groupIdx % 2 === 1) {
        doc.save().fillColor(C.rowAlt).rect(M, y - 1, TABLE_W, rowH * (1 + g.rows.length) + 14).fill().restore();
      }
      groupIdx += 1;

      const first = g.rows[0];
      txt(doc, first.subject || '', COL.subj, y, {
        width: W.subj,
        font: pickFont(fonts, first.subject, true),
        size: SZ.tableBody,
      });
      txt(doc, g.code || '', COL.cls, y, { width: W.cls, font: fonts.latinBold, size: SZ.tableBody });
      y += rowH;

      for (const lesson of g.rows) {
        if (y > pageBottom) newPage();
        txt(doc, lesson.date || '', COL.date, y, {
          width: W.date,
          align: 'center',
          font: fonts.latin,
          size: SZ.tableBody,
        });
        const t = `${lesson.start_time || ''} - ${lesson.end_time || ''}`;
        txt(doc, t, COL.time, y, { width: W.time, align: 'center', font: fonts.latin, size: SZ.tableBody });
        y += rowH;
      }

      const sumO = g.rows.reduce((a, r) => a + Number(r.original_price || 0), 0);
      const sumP = g.rows.reduce((a, r) => a + Number(r.price || 0), 0);
      money(doc, sumO, COL.price, W.price, y, fonts);
      txt(doc, first.des || '', COL.disc, y, {
        width: W.disc,
        align: 'right',
        font: pickFont(fonts, first.des),
        size: SZ.tableBody,
      });
      money(doc, sumP, COL.net, W.net, y, fonts, { align: 'center' });
      y += rowH;
      hline(doc, y, 0.5);
      y += 4;
    }

    if (Number(d.minus) !== 0) {
      txt(doc, 'Original', COL.disc, y, { width: W.disc, align: 'right', font: fonts.latin, size: SZ.tableBody });
      money(doc, d.final_price, COL.net, W.net, y, fonts, { align: 'center' });
      y += rowH;
      let lbl = 'Minus';
      let mv = Number(d.minus);
      if (mv < 0) {
        lbl = 'Plus';
        mv = -mv;
      }
      txt(doc, d.remarks || '', M, y, {
        width: 340,
        font: pickFont(fonts, d.remarks),
        size: SZ.tableBody,
      });
      txt(doc, lbl, COL.disc, y, { width: W.disc, align: 'right', font: fonts.latin, size: SZ.tableBody });
      money(doc, mv, COL.net, W.net, y, fonts, { align: 'center' });
      y += rowH;
    }

    if (y > pageBottom - 30) newPage();
    doc.save().fillColor(C.totalBg).rect(M, y, TABLE_W, 22).fill().restore();
    hline(doc, y, 2, C.accent);
    y += 8;
    txt(doc, 'Total :', COL.disc, y, { width: W.disc, align: 'right', font: fonts.latinBold, size: SZ.total });
    money(doc, d.net, COL.net, W.net, y, fonts, {
      font: fonts.latinBold,
      size: SZ.total,
      align: 'center',
    });
    y += 12;
    hline(doc, y, 1);
    txt(doc, 'Thank You for Choosing us!', M, y + 4, {
      width: TABLE_W,
      align: 'right',
      font: fonts.latinBold,
      size: SZ.footer,
      color: C.accent,
    });

    doc.end();
  });
}

module.exports = { buildEnhancedPdf };
