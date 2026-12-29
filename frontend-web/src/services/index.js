import apiClient from './apiClient';

export const authService = {
  register: (data) => apiClient.post('/auth/register', data),
  login: (data) => apiClient.post('/auth/login', data),
};

export const userService = {
  getProfile: (id) => apiClient.get(`/users/${id}`),
  updateProfile: (id, data) => apiClient.put(`/users/${id}`, data),
};

export const fiscalYearService = {
  listFiscalYears: () => apiClient.get('/fiscal-years'),
};

export const accountService = {
  listAccounts: () => apiClient.get('/accounts'),
  createAccount: (data) => apiClient.post('/accounts', data),
  updateAccount: (id, data) => apiClient.put(`/accounts/${id}`, data),
  getAccount: (id) => apiClient.get(`/accounts/${id}`),
};

export const transactionService = {
  listTransactions: ({ accountId, fiscalYear } = {}) => apiClient.get('/transactions', {
    params: {
      account_id: accountId,
      fiscal_year: fiscalYear,
    },
  }),
  createTransaction: (data) => apiClient.post('/transactions', data),
  bulkCreateTransactions: async (rows) => {
    // Chunk to avoid proxy / body-size limits on large bank Excel imports
    const CHUNK = 80;
    if (!Array.isArray(rows) || rows.length <= CHUNK) {
      return apiClient.post('/transactions/bulk', rows);
    }
    const created = [];
    for (let i = 0; i < rows.length; i += CHUNK) {
      const slice = rows.slice(i, i + CHUNK);
      const res = await apiClient.post('/transactions/bulk', slice);
      const part = Array.isArray(res.data) ? res.data : [];
      created.push(...part);
    }
    return { data: created };
  },
  previewReceiptRefs: (items) => apiClient.post('/transactions/preview-receipt-refs', items),
  updateTransaction: (id, data) => apiClient.put(`/transactions/${id}`, data),
  deleteTransaction: (id) => apiClient.delete(`/transactions/${id}`),
};

export const incomeService = {
  listIncomeEntries: (params) => apiClient.get('/income-entries', { params }),
  getAllCandidates: (params) => apiClient.get('/income-entries/all-candidates', { params }),
  getCandidates: (entryId) => apiClient.get(`/income-entries/${entryId}/candidates`),
  matchDepositPreview: (items) => apiClient.post('/income-entries/match-deposit-preview', items),
  linkEntry: (entryId, transactionId, opts = {}) =>
    apiClient.post(`/income-entries/${entryId}/link`, {
      transaction_id: transactionId,
      teach_payee: opts.teachPayee !== false,
      payee_name: opts.payeeName || undefined,
    }),
  unlinkEntry: (entryId, transactionId) =>
    apiClient.delete(`/income-entries/${entryId}/link/${transactionId}`),
  updateEntry: (entryId, data) => apiClient.put(`/income-entries/${entryId}`, data),
  learnPayee: (data) => apiClient.post('/payer-fingerprints/learn', data),
};

export const studentsService = {
  listStudents: (params) => apiClient.get('/students', { params }),
  createStudent: (data) => apiClient.post('/students', data),
  updateStudent: (id, data) => apiClient.put(`/students/${id}`, data),
  batchUpdateStudents: (students) => apiClient.post('/students/batch', { students }),
  previewPhone: (id, source) => apiClient.post(`/students/${id}/preview-phone`, { source }),
  listSchools: (params) => apiClient.get('/students/schools', { params }),
};

export const classesService = {
  listClasses: (params) => apiClient.get('/classes', { params }),
  getClass: (id) => apiClient.get(`/classes/${id}`),
  createClass: (data) => apiClient.post('/classes', data, { timeout: 60000 }),
  updateClass: (id, data) => apiClient.put(`/classes/${id}`, data, { timeout: 60000 }),
  promoteClass: (id, data) => apiClient.post(`/classes/${id}/promote`, data, { timeout: 60000 }),
  listClassStudents: (classId) => apiClient.get(`/classes/${classId}/students`),
  listStudentCandidates: (classId, params) => apiClient.get(`/classes/${classId}/students/candidates`, { params }),
  addClassStudents: (classId, data) => apiClient.post(`/classes/${classId}/students`, data),
  updateClassStudentStatus: (classId, studentId, data) =>
    apiClient.put(`/classes/${classId}/students/${studentId}`, data),
  listClassLessons: (classId) => apiClient.get(`/classes/${classId}/lessons`),
  createClassLessons: (classId, data) => apiClient.post(`/classes/${classId}/lessons`, data),
  enrolStudentsInLessons: (classId, data) => apiClient.post(`/classes/${classId}/lessons/enrol-students`, data),
  listTeachers: () => apiClient.get('/classes/teachers'),
  listSubjects: () => apiClient.get('/classes/subjects'),
};

export const billingService = {
  getPreview: (date) => apiClient.get('/billing/preview', {
    params: date ? { date } : {},
  }),
  confirmBatch: (payload) => apiClient.post('/billing/confirm', payload),
};

export const paymentsService = {
  list: (params) => apiClient.get('/payments', { params }),
  defaultPayTypes: (studentIds) =>
    apiClient.get('/payments/default-pay-types', {
      params: { student_ids: studentIds.join(',') },
    }),
  batchUpdate: (payload) => apiClient.post('/payments/batch-update', payload),
  uploadReceiptPhoto: (transactionId, file, payDate) => {
    const form = new FormData();
    form.append('file', file);
    if (payDate) form.append('pay_date', payDate);
    return apiClient.post(`/payments/${transactionId}/receipt-photo`, form, {
      headers: { 'Content-Type': 'multipart/form-data' },
      timeout: 120000,
    });
  },
  downloadReceiptPhoto: (transactionId, config = {}) =>
    apiClient.get(`/payments/${transactionId}/receipt-photo`, {
      responseType: 'blob',
      timeout: 60000,
      ...config,
    }),
  deleteReceiptPhoto: (transactionId) =>
    apiClient.delete(`/payments/${transactionId}/receipt-photo`),
};

export const printPortalService = {
  print: (form) =>
    apiClient.post('/print-portal/print', form, {
      headers: { 'Content-Type': 'multipart/form-data' },
      timeout: 180000,
    }),
};
export const receiptBackfillService = {
  status: () => apiClient.get('/receipt-backfill/status'),
  manifest: () => apiClient.get('/receipt-backfill/manifest', { timeout: 60000 }),
  fetchImageBlob: (file) =>
    apiClient.get('/receipt-backfill/image', {
      params: { file },
      responseType: 'blob',
      timeout: 60000,
    }),
  confirm: (payload) => apiClient.post('/receipt-backfill/confirm', payload, { timeout: 120000 }),
};

export const invoiceSendService = {
  getSendQueue: (params) => apiClient.get('/invoices/send-queue', { params }),
  downloadPdf: (transactionId, config = {}) =>
    apiClient.get(`/invoices/${transactionId}/pdf`, {
      responseType: 'blob',
      timeout: 120000,
      ...config,
    }),
  markSent: (transactionId, sent = true) =>
    apiClient.post(`/invoices/${transactionId}/mark-sent`, { sent }),
  batchMarkSent: (transactionIds, sent = true) =>
    apiClient.post('/invoices/batch-mark-sent', { transaction_ids: transactionIds, sent }),
  applyEarlyBird: (transactionIds, opts = {}) =>
    apiClient.post('/invoices/apply-early-bird', {
      transaction_ids: transactionIds,
      amount: opts.amount ?? 100,
      remarks: opts.remarks ?? 'Early bird discount',
      summer_only: opts.summerOnly !== false,
    }),
  // Phase 4 (on hold):
  // getWhatsAppStatus: () => apiClient.get('/invoices/whatsapp-status'),
  // sendWhatsApp: (transactionId, attachPdf = true) =>
  //   apiClient.post(`/invoices/${transactionId}/send-whatsapp`, { attach_pdf: attachPdf }),
  // batchSendWhatsApp: (transactionIds, attachPdf = true) =>
  //   apiClient.post('/invoices/batch-send-whatsapp', {
  //     transaction_ids: transactionIds,
  //     attach_pdf: attachPdf,
  //   }),
};

export const reportService = {
  getTrialBalance: (fiscalYearId) => apiClient.get('/reports/trial-balance', {
    params: { fiscal_year: fiscalYearId }
  }),
  getIncomeStatement: (fiscalYearId) => apiClient.get('/reports/income-statement', {
    params: { fiscal_year: fiscalYearId }
  }),
  getFinancialPosition: (fiscalYearId) => apiClient.get('/reports/financial-position', {
    params: { fiscal_year: fiscalYearId }
  }),
  getPPESchedule: (fiscalYearId) => apiClient.get('/reports/ppe-schedule', {
    params: { fiscal_year: fiscalYearId }
  }),
};
