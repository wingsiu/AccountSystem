'use strict';

const fs = require('fs');
const path = require('path');
const os = require('os');

function resolveFluentReports(scriptDir) {
  const bundled = path.join(scriptDir, 'node_modules', 'fluentreports');
  const arkHome =
    process.env.ARK_HOME ||
    path.join(process.env.HOME || '', 'Dropbox/Ark Education/ark');
  const arkFluent = path.join(arkHome, 'node_modules', 'fluentreports');
  if (fs.existsSync(path.join(bundled, 'lib', 'fluentReports.js'))) return bundled;
  if (fs.existsSync(path.join(arkFluent, 'lib', 'fluentReports.js'))) return arkFluent;
  return null;
}

const addzero = (data) => {
  data = Math.round(data * 100) / 100;
  data = '$' + data;
  if (String(data).indexOf('.') < 0) data += '.0';
  return data;
};

const totalFormatter = (data, callback) => {
  for (const key in data) {
    if (key === 'sale.no') continue;
    if (!Object.prototype.hasOwnProperty.call(data, key)) continue;
    data[key] = Math.round(data[key] * 100) / 100;
    data[key] = '$' + data[key];
    if (String(data[key]).indexOf('.') < 0) data[key] += '.0';
  }
  callback(null, data);
};

function buildFluentReportsPdf(rows, issuedBy, fluentPath) {
  const ReportCtor = require(fluentPath).Report;

  const header = (rpt, data) => {
    if (!data.student_id) return;
    let label1, lbl_date, lbl_name, lbl_staff;
    rpt.fontSize(12);
    if (data.pay_status == 0) {
      label1 = 'Invoice Number : ' + data.transaction_id;
      lbl_date = 'Due Date : ' + data.due_date;
      lbl_name = 'To : ' + data.student_name;
      lbl_staff = 'Issued By : ' + issuedBy;
      rpt.box(20, 10, 90, 40, { fontBold: true });
      rpt.box(22, 12, 86, 36, { border: 1, wrap: 2 });
      rpt.print('Invoice', { x: 44 });
      rpt.print('學費發票', { font: 'ARIALUNI', x: 40, addY: -5 });
    } else {
      label1 = 'Receipt Number : ' + ((data.receipt_ref || '').toString().trim() || data.transaction_id);
      lbl_date = '';
      lbl_name = 'Received From : ' + data.student_name;
      lbl_staff = 'Received By : ' + issuedBy;
      rpt.box(465, 10, 110, 40, { fontBold: true });
      rpt.box(467, 12, 106, 36, { border: 1, wrap: 2 });
      rpt.print('Official Receipt', { x: 472 });
      rpt.print('正式收據', { font: 'ARIALUNI', x: 500, addY: -8 });
    }
    rpt.fontSize(9);
    rpt.print('Ark Education Limited', { fontBold: true, fontSize: 14, align: 'center', addY: -20 });
    rpt.print('G/F, No. 5 Junction Road, Kowloon City (Tel: 9223-4233)', { fontSize: 9, align: 'center' });
    rpt.print('九龍城聯合道5號地下(電話：9223-4233)', { font: 'ARIALUNI', fontSize: 9, align: 'center' });
    const dateStr = data.pay_date || data.invoice_date || '';
    rpt.band([
      { data: 'Date : ' + dateStr, width: 230 },
      { data: lbl_date, width: 210 },
      { data: label1, width: 120 },
    ]);
    rpt.band([
      { data: lbl_name, width: 230 },
      { data: 'Student Number : ' + data.student_id, width: 210 },
      { data: lbl_staff, width: 120 },
    ]);
    if (data.pay_status != 0) {
      const lbl_method = data.pay_type == 0 ? 'Payment Method : Cheque' : 'Payment Method : Cash';
      const lbl_cheque = data.pay_type == 0 ? 'Cheque Number : ' + (data.cheque || '') : '';
      rpt.band([
        { data: lbl_method, width: 230 },
        { data: lbl_cheque, width: 210 },
        { data: '', width: 120 },
      ]);
    }
    rpt.newline(0.2);
    rpt.bandLine();
    rpt.fontBold();
    rpt.band([
      { data: 'Subject', width: 80 },
      { data: 'Class', width: 80 },
      { data: 'Date', width: 100, align: 2 },
      { data: 'Time', width: 80, align: 2 },
      { data: 'Price', width: 80, align: 3 },
      { data: 'Discount', width: 60, align: 3 },
      { data: 'Net', width: 80, align: 3 },
    ]);
    rpt.fontNormal();
    rpt.bandLine();
  };

  const detail = (rpt, data) => {
    rpt.band([
      { data: '', width: 160 },
      { data: data.date, width: 100, align: 1 },
      { data: data.start_time + ' - ' + data.end_time, width: 80, align: 2 },
    ]);
  };

  const finalSummary = (rpt, data) => {
    if (data.minus != 0) {
      rpt.band([
        { data: '', width: 340 },
        { data: '', width: 80, align: 1 },
        { data: 'Original', width: 60, align: 3 },
        { data: addzero(data.final_price), width: 80, align: 3 },
      ]);
      let lbl_minus = 'Minus';
      let minus = data.minus;
      if (minus < 0) {
        lbl_minus = 'Plus';
        minus = -minus;
      }
      rpt.band([
        { data: data.remarks, width: 420 },
        { data: lbl_minus, width: 60, align: 3 },
        { data: addzero(minus), width: 80, align: 3 },
      ]);
    }
    rpt.bandLine(2);
    rpt.band([
      { data: '', width: 420 },
      { data: 'Total :', width: 60, align: 3 },
      { data: addzero(data.net), width: 80, align: 3 },
    ]);
    rpt.bandLine(1);
    rpt.print('Thank You for Choosing us!', { align: 'right' });
  };

  const nameheader = (report, data) => {
    report.band([
      { data: data.subject, width: 80 },
      { data: data.class_code, width: 80 },
    ]);
    report.print('', { addY: -11 });
  };

  const namefooter = (report, data) => {
    report.print([''], { x: 340, addY: -11 });
    report.band([
      { data: ' ', width: 340 },
      { data: report.totals.original_price, width: 80, align: 3 },
      { data: data.des, width: 60, align: 3 },
      { data: report.totals.price, width: 80, align: 3 },
    ]);
    report.bandLine(1);
  };

  const tmpDir = os.tmpdir();
  const rptName = path.join(tmpDir, `ark-invoice-${rows[0].transaction_id}-${process.pid}.pdf`);
  try {
    if (fs.existsSync(rptName)) fs.unlinkSync(rptName);
  } catch (_) {}

  const cwd = process.cwd();
  process.chdir(tmpDir);

  const resultReport = new ReportCtor(path.basename(rptName)).data(rows).totalFormatter(totalFormatter);

  const { resolveCjkFontPath } = require('./pdf-fonts.js');
  const arkHome =
    process.env.ARK_HOME ||
    path.join(process.env.HOME || '', 'Dropbox/Ark Education/ark');
  const fontFile =
    resolveCjkFontPath(__dirname) || path.join(arkHome, 'ARIALUNI.TTF');
  if (fs.existsSync(fontFile)) {
    resultReport.registerFont('ARIALUNI', { normal: fontFile, bold: fontFile, italic: fontFile });
  }

  resultReport
    .fontsize(9)
    .margins(20)
    .paper('A5')
    .landscape(true)
    .detail(detail)
    .groupBy('transaction_id')
    .sum('original_price')
    .sum('price')
    .header(header, { pageBreakBefore: true })
    .footer(finalSummary)
    .groupBy('class_code')
    .sum('price')
    .sum('original_price')
    .header(nameheader)
    .footer(namefooter);

  return new Promise((resolve, reject) => {
    resultReport.render((err) => {
      process.chdir(cwd);
      if (err) return reject(err);
      const outPath = path.join(tmpDir, path.basename(rptName));
      if (!fs.existsSync(outPath)) return reject(new Error('PDF not created'));
      const pdf = fs.readFileSync(outPath);
      fs.unlinkSync(outPath);
      resolve(pdf);
    });
  });
}

module.exports = { resolveFluentReports, buildFluentReportsPdf };
