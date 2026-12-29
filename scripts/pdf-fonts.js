'use strict';

const fs = require('fs');
const path = require('path');

const CJK_FONT_NAME = 'InvoiceCJK';

function cjkFontCandidates(scriptsDir) {
  const list = [];
  if (process.env.INVOICE_CJK_FONT) list.push(process.env.INVOICE_CJK_FONT);
  list.push(
    path.join(scriptsDir, 'fonts', 'NotoSansTC-Regular.otf'),
    path.join(scriptsDir, 'fonts', 'NotoSansCJKtc-Regular.otf'),
    path.join(scriptsDir, 'fonts', 'NotoSansHK-Regular.otf'),
  );
  const arkHome =
    process.env.ARK_HOME || path.join(process.env.HOME || '', 'Dropbox/Ark Education/ark');
  list.push(path.join(arkHome, 'ARIALUNI.TTF'));
  list.push('/System/Library/Fonts/Supplemental/Arial Unicode.ttf');
  list.push('/Library/Fonts/Arial Unicode.ttf');
  return list;
}

/** pdfkit cannot subset .ttc (Noto CJK collection) — verify font loads. */
function tryRegisterCjk(doc, fontPath) {
  if (!fontPath || !fs.existsSync(fontPath)) return null;
  if (/\.ttc$/i.test(fontPath)) return null;
  try {
    doc.registerFont(CJK_FONT_NAME, fontPath);
    doc.font(CJK_FONT_NAME);
    doc.font('Helvetica');
    return CJK_FONT_NAME;
  } catch (_) {
    return null;
  }
}

function registerInvoiceFonts(doc, scriptsDir) {
  let cjk = null;
  for (const fontPath of cjkFontCandidates(scriptsDir)) {
    cjk = tryRegisterCjk(doc, fontPath);
    if (cjk) break;
  }
  return {
    latin: 'Helvetica',
    latinBold: 'Helvetica-Bold',
    cjk: cjk || 'Helvetica',
  };
}

function hasCJK(str) {
  return /[\u3040-\u30ff\u3400-\u9fff\uf900-\ufaff]/.test(String(str || ''));
}

function pickFont(fonts, text, bold = false) {
  if (hasCJK(text) && fonts.cjk !== 'Helvetica') return fonts.cjk;
  return bold ? fonts.latinBold : fonts.latin;
}

/** First existing CJK font path that pdfkit can embed (for fluentreports). */
function resolveCjkFontPath(scriptsDir) {
  for (const p of cjkFontCandidates(scriptsDir)) {
    if (p && fs.existsSync(p) && !/\.ttc$/i.test(p)) return p;
  }
  return null;
}

module.exports = {
  registerInvoiceFonts,
  pickFont,
  hasCJK,
  resolveCjkFontPath,
  CJK_FONT_NAME,
};
